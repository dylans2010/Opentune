import Foundation

/// Inbound protocol handling for the iOS engine: receipts, watch inventory,
/// commit reports, storage reports and controls. Every handler is idempotent
/// and validates the envelope before touching persisted state.
extension WLREReplicationEngine {
    static let pendingInventoryDigestKey = "wlre.pendingInventoryDigest"

    /// Handles one validated-protocol envelope from the watch. Returns true when
    /// a follow-up reconciliation pass can make progress.
    func handleIncomingEnvelope(_ envelope: WLRETransportEnvelope) async -> Bool {
        let now = Date()
        // Watch-originated envelopes target the iPhone's own device ID, not
        // the watch device ID used for the replication partition.
        let context = WLREValidationContext(now: now, localDeviceID: localDeviceID, accountID: accountID)
        do {
            try envelope.validate(context)
        } catch {
            let (category, code) = WLREFailureClassifier.classify(error)
            store.appendEvent(category: "envelope", name: WLREEventName.recoveryInconsistencyDetected, operationID: envelope.operationID.uuidString, text: "rejectedEnvelope:\(code)")
            store.recordRecovery(kind: "invalidEnvelope", detail: code, outcome: "rejected_\(category.rawValue)", accountID: accountID, deviceID: deviceID, resolved: true, now: now)
            return false
        }
        guard let kind = envelope.kind else { return false }
        switch kind {
        case .libraryReceipt:
            return handleAssetReceiptEnvelope(envelope, now: now)
        case .libraryInventoryDigest:
            return await handleInventoryDigest(envelope, now: now)
        case .libraryInventoryPage:
            return await handleInventoryPage(envelope, now: now)
        case .libraryReconciliation:
            return await handleCommitReport(envelope, now: now)
        case .libraryCompletion:
            return await handleCompletionReceipt(envelope, now: now)
        case .libraryStorageReport:
            return handleStorageReport(envelope, now: now)
        case .libraryManifestPageRequest:
            return handlePageRequest(envelope, now: now)
        case .libraryControl:
            return await handleControlReport(envelope, now: now)
        case .libraryFailure:
            return handleFailureReport(envelope, now: now)
        case .libraryManifest, .libraryManifestPage, .libraryAudioAsset, .libraryInventoryRequest:
            // The iPhone is the sender for these kinds. A watch-originated copy
            // is stale or misrouted and is ignored without touching state.
            store.appendEvent(category: "envelope", name: WLREEventName.recoveryInconsistencyDetected, operationID: envelope.operationID.uuidString, text: "unexpectedInboundKind:\(kind.rawValue)")
            return false
        }
    }

    /// Called by the transport client when WatchConnectivity reports that a
    /// file or user-info transfer finished (or failed) for one operation.
    func handleTransportFinished(operationID: UUID, errorDescription: String?) {
        let now = Date()
        guard var job = store.fetchTransportJob(operationID: operationID) else { return }
        if let errorDescription {
            let underlying = NSError(domain: "WLRE.transport", code: 1, userInfo: [NSLocalizedDescriptionKey: errorDescription])
            let classified = WLREFailureClassifier.classify(underlying)
            let category: WLREFailureCategory = classified.category == .interrupted ? .fileTransport : classified.category
            job.state = .failed
            job.submittedAt = nil
            job.attemptCount += 1
            job.nextRetryDate = WLRERetryPolicy.nextRetryDate(category: category, attempts: job.attemptCount, now: now, randomUnit: .random(in: 0...1))
            job.lastErrorDomain = "WLRE"
            job.lastErrorCode = category.rawValue
            job.updatedAt = now
            try? store.saveTransportJob(job)
            store.recordTransportAttempt(operationID: operationID, outcome: "finishedWithError", errorCode: category.rawValue, at: now)
            store.releaseReservations(operationID: operationID)
            if job.kind == .libraryAudioAsset, let assetID = job.assetID,
               var entry = store.fetchLedger(accountID: accountID, deviceID: deviceID, assetID: assetID),
               !entry.isAvailableOfflineOnWatch {
                entry.transportState = .failed
                entry.attemptCount += 1
                entry.lastErrorDomain = "WLRE"
                entry.lastErrorCode = category.rawValue
                entry.nextRetryDate = job.nextRetryDate
                entry.updatedAt = now
                try? store.saveLedger(entry)
                window.recordFailure()
            }
            metrics.recordFailure()
            store.appendEvent(category: "transport", name: WLREEventName.transportFileFailed, assetID: job.assetID, operationID: operationID.uuidString, text: category.rawValue)
            return
        }
        guard job.state == .submitted else { return }
        store.recordTransportAttempt(operationID: operationID, outcome: "finished", at: now)
        store.appendEvent(category: "transport", name: WLREEventName.transportFileCompleted, assetID: job.assetID, operationID: operationID.uuidString)
        if job.kind == .libraryManifest || job.kind == .libraryManifestPage {
            // System delivery is not proof of commit. Keep the job open until
            // the watch reports the manifest committed; the outstanding-job
            // reconciliation retries it with backoff if the message was lost.
            return
        }
        job.state = .completed
        job.completedAt = now
        job.updatedAt = now
        job.nextRetryDate = nil
        try? store.saveTransportJob(job)
        if job.kind == .libraryAudioAsset, let assetID = job.assetID, let version = job.assetVersion,
           var entry = store.fetchLedger(accountID: accountID, deviceID: deviceID, assetID: assetID),
           entry.assetVersion == version, !entry.isAvailableOfflineOnWatch {
            // Delivery finished. The asset is still not offline-ready until
            // the watch confirms verification and installation.
            entry.transportState = .completed
            if entry.verificationState == .none { entry.verificationState = .pending }
            entry.updatedAt = now
            try? store.saveLedger(entry)
        }
    }

    /// The iPhone never consumes audio or manifest files from the watch. If one
    /// arrives it is removed safely and recorded; the staged journal goes too.
    func handleStagedIncomingFile(at url: URL, journal: WLREIncomingJournalEntry?) {
        let now = Date()
        store.recordRecovery(
            kind: "unexpectedIncomingFile",
            detail: "kind=\(journal?.payloadKind ?? "unknown")",
            outcome: "removed",
            accountID: accountID,
            deviceID: deviceID,
            resolved: true,
            now: now
        )
        WLREIncomingStager.shared.removeStagedFile(named: url.lastPathComponent)
        if let entry = journal {
            WLREIncomingStager.shared.removeJournal(operationID: entry.operationID)
        }
    }

    // MARK: - Asset receipts

    private func handleAssetReceiptEnvelope(_ envelope: WLRETransportEnvelope, now: Date) -> Bool {
        guard let payload = envelope.payload, let receipt = try? WLRECodec.decode(WLREReceipt.self, from: payload) else {
            store.recordRecovery(kind: "malformedReceipt", detail: "decode", outcome: "rejected", accountID: accountID, deviceID: deviceID, resolved: true, now: now)
            return false
        }
        guard receipt.accountID == accountID, receipt.deviceID == deviceID else {
            store.recordRecovery(kind: "receiptScopeMismatch", detail: "receipt", outcome: "rejected", accountID: accountID, deviceID: deviceID, resolved: true, now: now)
            return false
        }
        return processAssetReceipt(receipt, now: now)
    }

    private func processAssetReceipt(_ receipt: WLREReceipt, now: Date) -> Bool {
        let inserted = (try? store.insertReceipt(receipt, receivedAt: now)) ?? false
        if !inserted {
            metrics.duplicateReceipts += 1
            return false
        }
        metrics.receiptsProcessed += 1
        let job = store.fetchTransportJob(operationID: receipt.operationID)
        let assetID = receipt.assetID ?? job?.assetID
        let version = receipt.assetVersion ?? job?.assetVersion
        var updatedEntry: WLREAssetLedgerEntry?

        if let assetID, var existing = store.fetchLedger(accountID: accountID, deviceID: deviceID, assetID: assetID) {
            if version == nil || version == existing.assetVersion {
                if existing.isAvailableOfflineOnWatch && receipt.stage != .rejected {
                    // Delayed receipt for an earlier stage: never regress.
                    closeJob(job, now: now)
                    store.releaseReservations(operationID: receipt.operationID)
                    return false
                }
                switch receipt.stage {
                case .durablyReceived:
                    existing.transportState = .completed
                    existing.receivedByteCount = receipt.actualByteCount ?? existing.receivedByteCount ?? job?.expectedByteCount ?? existing.expectedByteCount
                    existing.updatedAt = now
                case .verificationPending:
                    existing.transportState = .completed
                    existing.verificationState = .pending
                    existing.receivedByteCount = receipt.actualByteCount ?? existing.receivedByteCount
                    existing.updatedAt = now
                case .verified:
                    existing.transportState = .completed
                    existing.verificationState = .verified
                    if let sha = receipt.verifiedSHA256 { existing.verifiedSHA256 = sha }
                    existing.receivedByteCount = receipt.actualByteCount ?? existing.receivedByteCount
                    existing.updatedAt = now
                case .installed:
                    existing.transportState = .completed
                    existing.verificationState = .verified
                    existing.installationState = .installed
                    if let sha = receipt.verifiedSHA256 { existing.verifiedSHA256 = sha }
                    existing.receivedByteCount = receipt.actualByteCount ?? existing.receivedByteCount
                    existing.updatedAt = now
                case .availableOffline:
                    existing.reachedOffline(
                        sha256: receipt.verifiedSHA256,
                        byteCount: receipt.actualByteCount ?? existing.receivedByteCount,
                        at: now
                    )
                    window.recordSuccess()
                case .rejected:
                    applyRejection(&existing, receipt: receipt, now: now)
                }
                try? store.saveLedger(existing)
                updatedEntry = existing
            }
        }

        if var job, job.state != .completed {
            if receipt.stage == .rejected {
                let category = receipt.failureCategory ?? .interrupted
                let permanent = !category.isTransient || updatedEntry?.eligibility.isEligible == false
                job.attemptCount = max(job.attemptCount, 1)
                job.submittedAt = nil
                job.updatedAt = now
                job.lastErrorDomain = "WLRE"
                job.lastErrorCode = category == .insufficientWatchStorage ? "storageBlocked" : category.rawValue
                if permanent {
                    job.state = .completed
                    job.completedAt = now
                    job.nextRetryDate = nil
                } else {
                    job.state = .failed
                    job.nextRetryDate = updatedEntry?.nextRetryDate
                        ?? WLRERetryPolicy.nextRetryDate(category: category, attempts: job.attemptCount, now: now, randomUnit: .random(in: 0...1))
                }
                try? store.saveTransportJob(job)
                window.recordFailure()
                store.appendEvent(category: "receipt", name: WLREEventName.iosReceiptReconciled, assetID: assetID, operationID: receipt.operationID.uuidString, text: "rejected:\(category.rawValue)")
            } else {
                job.state = .completed
                job.completedAt = now
                job.updatedAt = now
                job.nextRetryDate = nil
                job.lastErrorDomain = nil
                job.lastErrorCode = nil
                try? store.saveTransportJob(job)
                if receipt.stage == .availableOffline {
                    store.appendEvent(category: "receipt", name: WLREEventName.iosReceiptReconciled, assetID: assetID, operationID: receipt.operationID.uuidString, text: "availableOffline")
                }
            }
        }
        store.releaseReservations(operationID: receipt.operationID)
        return true
    }

    private func closeJob(_ job: WLRETransportJob?, now: Date) {
        guard var job, job.state != .completed else { return }
        job.state = .completed
        job.completedAt = job.completedAt ?? now
        job.updatedAt = now
        job.nextRetryDate = nil
        try? store.saveTransportJob(job)
    }

    private func applyRejection(_ entry: inout WLREAssetLedgerEntry, receipt: WLREReceipt, now: Date) {
        let category = receipt.failureCategory ?? .interrupted
        entry.attemptCount += 1
        entry.lastErrorDomain = "WLRE"
        entry.lastErrorCode = category == .insufficientWatchStorage ? "storageBlocked" : category.rawValue
        entry.transportState = .failed
        entry.receivedByteCount = nil
        entry.verifiedSHA256 = nil
        entry.verifiedAt = nil
        switch category {
        case .checksumMismatch:
            // The source must be re-verified: the prepared digest may be stale
            // or the transfer was corrupted. Never trust the old hash.
            entry.preparationState = .pending
            entry.expectedSHA256 = nil
            entry.expectedByteCount = nil
            entry.verificationState = .failed
            entry.installationState = .none
            entry.nextRetryDate = nil
        case .filePreparation:
            entry.preparationState = .pending
            entry.verificationState = .none
            entry.installationState = .none
            entry.nextRetryDate = nil
        case .unsupportedAudioFormat:
            entry.eligibility = .unsupportedFormat
            entry.preparationState = .unavailable
            entry.verificationState = .failed
            entry.installationState = .rejected
            entry.nextRetryDate = nil
        case .permanentContentRestriction:
            entry.eligibility = .protectedContent
            entry.preparationState = .unavailable
            entry.verificationState = .none
            entry.installationState = .rejected
            entry.nextRetryDate = nil
        case .insufficientWatchStorage:
            entry.preparationState = .prepared
            entry.verificationState = .none
            entry.installationState = .none
            entry.nextRetryDate = WLRERetryPolicy.nextRetryDate(category: category, attempts: entry.attemptCount, now: now, randomUnit: .random(in: 0...1))
        default:
            entry.preparationState = entry.preparationState == .none ? .prepared : entry.preparationState
            entry.verificationState = .none
            entry.installationState = .none
            entry.verifiedSHA256 = nil
            entry.verifiedAt = nil
            entry.nextRetryDate = category.isTransient
                ? WLRERetryPolicy.nextRetryDate(category: category, attempts: entry.attemptCount, now: now, randomUnit: .random(in: 0...1))
                : nil
        }
        entry.updatedAt = now
    }

    // MARK: - Inventory

    static func inventoryPageCount(entryCount: Int) -> Int {
        guard entryCount > 0 else { return 0 }
        return (entryCount + WLREConstants.inventoryPageRecords - 1) / WLREConstants.inventoryPageRecords
    }

    private func pendingPageKey(pageCount: Int, index: Int) -> String {
        Keys.pendingInventoryPrefix + "\(pageCount).\(index)"
    }

    private func storePendingInventoryPage(_ page: WLREInventoryPage) {
        guard let text = try? WLRECodec.encodeString(page) else { return }
        store.setValue(text, forKey: pendingPageKey(pageCount: page.pageCount, index: page.pageIndex))
    }

    private func loadPendingInventoryPage(pageCount: Int, index: Int) -> WLREInventoryPage? {
        guard let text = store.value(forKey: pendingPageKey(pageCount: pageCount, index: index)),
              let data = text.data(using: .utf8),
              let page = try? WLRECodec.decode(WLREInventoryPage.self, from: data) else { return nil }
        guard page.accountID == accountID, page.deviceID == deviceID,
              page.pageCount == pageCount, page.pageIndex == index,
              page.digest == WLREReconciliationEngine.inventoryDigest(page.entries) else { return nil }
        return page
    }

    private func clearPendingInventoryPages(pageCount: Int) {
        guard pageCount > 0 else { return }
        for index in 0..<pageCount {
            store.setValue(nil, forKey: pendingPageKey(pageCount: pageCount, index: index))
        }
    }

    private func storedExpectedInventoryDigest() -> WLREInventoryDigest? {
        guard let text = store.value(forKey: WLREReplicationEngine.pendingInventoryDigestKey),
              let data = text.data(using: .utf8) else { return nil }
        return try? WLRECodec.decode(WLREInventoryDigest.self, from: data)
    }

    private func storeExpectedInventoryDigest(_ digest: WLREInventoryDigest) {
        if let text = try? WLRECodec.encodeString(digest) {
            store.setValue(text, forKey: WLREReplicationEngine.pendingInventoryDigestKey)
        }
    }

    /// Assembles pending pages and commits the inventory only when its canonical
    /// digest equals the expected digest. Returns true when committed.
    @discardableResult
    private func applyInventoryIfComplete(_ digest: WLREInventoryDigest, now: Date) -> Bool {
        let pageCount = Self.inventoryPageCount(entryCount: digest.entryCount)
        var entries: [WLREInventoryEntry] = []
        for index in 0..<pageCount {
            guard let page = loadPendingInventoryPage(pageCount: pageCount, index: index) else { return false }
            entries.append(contentsOf: page.entries)
        }
        if entries.count != digest.entryCount {
            clearPendingInventoryPages(pageCount: pageCount)
            store.recordRecovery(kind: "inventoryCountMismatch", detail: "expected=\(digest.entryCount)_actual=\(entries.count)", outcome: "discardAndRerequest", accountID: accountID, deviceID: deviceID, resolved: false, now: now)
            return false
        }
        let recomputed = WLREReconciliationEngine.inventoryDigest(entries)
        guard recomputed == digest.digest else {
            clearPendingInventoryPages(pageCount: pageCount)
            store.recordRecovery(kind: "inventoryDigestMismatch", detail: "entries=\(entries.count)", outcome: "discardAndRerequest", accountID: accountID, deviceID: deviceID, resolved: false, now: now)
            return false
        }
        do {
            try store.replaceInventory(
                accountID: accountID,
                deviceID: deviceID,
                entries: entries,
                manifestID: digest.manifestID,
                libraryRevision: digest.libraryRevision,
                digest: digest.digest,
                now: now
            )
        } catch {
            return false
        }
        clearPendingInventoryPages(pageCount: pageCount)
        store.setValue(nil, forKey: WLREReplicationEngine.pendingInventoryDigestKey)
        store.appendEvent(category: "inventory", name: WLREEventName.inventoryReconciled, number: Double(entries.count), text: "digestVerified")
        return true
    }

    private func handleInventoryDigest(_ envelope: WLRETransportEnvelope, now: Date) async -> Bool {
        guard let payload = envelope.payload, let digest = try? WLRECodec.decode(WLREInventoryDigest.self, from: payload) else { return false }
        guard digest.accountID == accountID, digest.deviceID == deviceID, digest.entryCount >= 0 else { return false }
        let meta = store.inventoryMeta(accountID: accountID, deviceID: deviceID)
        if let meta, meta.digest == digest.digest, meta.entryCount == digest.entryCount,
           meta.libraryRevision == digest.libraryRevision, meta.manifestID == digest.manifestID {
            return false
        }
        storeExpectedInventoryDigest(digest)
        if applyInventoryIfComplete(digest, now: now) {
            return true
        }
        let pageCount = Self.inventoryPageCount(entryCount: digest.entryCount)
        let missing = (0..<pageCount).filter { loadPendingInventoryPage(pageCount: pageCount, index: $0) == nil }
        return await sendInventoryRequest(
            inventoryDigest: digest.digest,
            pageIndices: missing.isEmpty ? nil : missing,
            now: now
        )
    }

    private func handleInventoryPage(_ envelope: WLRETransportEnvelope, now: Date) async -> Bool {
        guard let payload = envelope.payload, let page = try? WLRECodec.decode(WLREInventoryPage.self, from: payload) else {
            store.recordRecovery(kind: "malformedInventoryPage", detail: "decode", outcome: "rejected", accountID: accountID, deviceID: deviceID, resolved: true, now: now)
            return false
        }
        guard page.accountID == accountID, page.deviceID == deviceID,
              page.pageCount > 0, page.pageIndex >= 0, page.pageIndex < page.pageCount,
              page.digest == WLREReconciliationEngine.inventoryDigest(page.entries) else {
            store.recordRecovery(kind: "invalidInventoryPage", detail: "page=\(page.pageIndex)", outcome: "rejected", accountID: accountID, deviceID: deviceID, resolved: true, now: now)
            return false
        }
        storePendingInventoryPage(page)
        store.appendEvent(category: "inventory", name: WLREEventName.inventoryReported, number: Double(page.entries.count), text: "page=\(page.pageIndex)/\(page.pageCount)")
        if let expected = storedExpectedInventoryDigest(),
           Self.inventoryPageCount(entryCount: expected.entryCount) == page.pageCount {
            if applyInventoryIfComplete(expected, now: now) {
                return true
            }
            let pageCount = page.pageCount
            let missing = (0..<pageCount).filter { loadPendingInventoryPage(pageCount: pageCount, index: $0) == nil }
            if missing.isEmpty {
                // Assembled pages did not match the digest; applyInventoryIfComplete
                // discarded them and recorded the inconsistency. Ask again for all.
                return await sendInventoryRequest(inventoryDigest: expected.digest, pageIndices: nil, now: now)
            }
        }
        return false
    }

    @discardableResult
    private func sendInventoryRequest(inventoryDigest: String?, pageIndices: [Int]?, now: Date) async -> Bool {
        let request = WLREInventoryRequest(inventoryDigest: inventoryDigest, pageIndices: pageIndices, requestedAt: now)
        guard let payload = try? WLRECodec.encode(request) else { return false }
        let job = WLRETransportJob(
            replicationSessionID: replicationSessionID,
            accountID: accountID,
            targetDeviceID: deviceID,
            kind: .libraryInventoryRequest,
            payloadData: payload,
            expectedByteCount: Int64(payload.count)
        )
        try? store.saveTransportJob(job)
        store.appendEvent(category: "inventory", name: WLREEventName.transportJobPersisted, operationID: job.operationID.uuidString, text: "inventoryRequest")
        return true
    }

    // MARK: - Commit / completion / storage

    private func handleCommitReport(_ envelope: WLRETransportEnvelope, now: Date) async -> Bool {
        guard let payload = envelope.payload, let report = try? WLRECodec.decode(WLREWatchCommitReport.self, from: payload) else { return false }
        guard report.libraryRevision >= 0, WLREDigest.isValidSHA256Hex(report.inventoryDigest) else { return false }
        guard let root = store.fetchManifestRoot(manifestID: report.manifestID),
              root.accountID == accountID, root.targetDeviceID == deviceID else {
            // Stale manifest revision: ignore without changing state.
            store.appendEvent(category: "manifest", name: WLREEventName.manifestCommitted, correlationID: report.manifestID.uuidString, text: "ignoredStaleRevision")
            return false
        }
        if let storage = report.storage {
            updateWatchStorage(storage, now: now)
        }
        if store.manifestCompletedAt(manifestID: root.manifestID) == nil {
            for reference in root.pageIndex {
                try? store.recordManifestPageReceipt(
                    manifestID: root.manifestID,
                    pageIndex: reference.pageIndex,
                    deviceID: deviceID,
                    stage: "committed",
                    digest: reference.digest
                )
            }
            try? store.markManifestCompleted(manifestID: root.manifestID, at: now)
            for var job in store.fetchTransportJobs(accountID: accountID, deviceID: deviceID)
                where job.manifestID == root.manifestID
                && (job.kind == .libraryManifest || job.kind == .libraryManifestPage)
                && job.state != .completed {
                job.state = .completed
                job.completedAt = now
                job.nextRetryDate = nil
                job.updatedAt = now
                try? store.saveTransportJob(job)
            }
            store.appendEvent(
                category: "manifest",
                name: WLREEventName.manifestCommitted,
                correlationID: root.manifestID.uuidString,
                number: Double(report.entityCount)
            )
        }
        if let text = try? WLRECodec.encodeString(report) {
            store.setValue(text, forKey: Keys.watchCommitReport)
        }
        let meta = store.inventoryMeta(accountID: accountID, deviceID: deviceID)
        if meta?.digest != report.inventoryDigest || meta?.manifestID != root.manifestID || meta?.libraryRevision != root.libraryRevision {
            let expected = WLREInventoryDigest(
                accountID: accountID,
                deviceID: deviceID,
                manifestID: root.manifestID,
                libraryRevision: root.libraryRevision,
                entryCount: report.inventoryEntryCount,
                digest: report.inventoryDigest,
                generatedAt: now
            )
            storeExpectedInventoryDigest(expected)
            if !applyInventoryIfComplete(expected, now: now) {
                let pageCount = Self.inventoryPageCount(entryCount: report.inventoryEntryCount)
                let missing = (0..<pageCount).filter { loadPendingInventoryPage(pageCount: pageCount, index: $0) == nil }
                _ = await sendInventoryRequest(inventoryDigest: report.inventoryDigest, pageIndices: missing.isEmpty ? nil : missing, now: now)
            }
        }
        return true
    }

    private func handleCompletionReceipt(_ envelope: WLRETransportEnvelope, now: Date) async -> Bool {
        guard let payload = envelope.payload, let receipt = try? WLRECodec.decode(WLREWatchCompletionReceipt.self, from: payload) else { return false }
        guard WLREDigest.isValidSHA256Hex(receipt.inventoryDigest) else { return false }
        guard let root = store.fetchManifestRoot(manifestID: receipt.manifestID),
              root.accountID == accountID, root.targetDeviceID == deviceID,
              receipt.libraryRevision == root.libraryRevision else {
            return false
        }
        if let text = try? WLRECodec.encodeString(receipt) {
            store.setValue(text, forKey: Keys.watchCompletionReceipt)
        }
        store.appendEvent(
            category: "completion",
            name: WLREEventName.libraryCompletionConfirmed,
            correlationID: root.manifestID.uuidString,
            number: Double(receipt.verifiedCount),
            text: "watchReceipt:\(receipt.status.rawValue)"
        )
        let meta = store.inventoryMeta(accountID: accountID, deviceID: deviceID)
        if meta?.digest != receipt.inventoryDigest {
            let expected = WLREInventoryDigest(
                accountID: accountID,
                deviceID: deviceID,
                manifestID: root.manifestID,
                libraryRevision: root.libraryRevision,
                entryCount: receipt.verifiedCount,
                digest: receipt.inventoryDigest,
                generatedAt: now
            )
            storeExpectedInventoryDigest(expected)
            if !applyInventoryIfComplete(expected, now: now) {
                let pageCount = Self.inventoryPageCount(entryCount: receipt.verifiedCount)
                let missing = (0..<pageCount).filter { loadPendingInventoryPage(pageCount: pageCount, index: $0) == nil }
                _ = await sendInventoryRequest(inventoryDigest: receipt.inventoryDigest, pageIndices: missing.isEmpty ? nil : missing, now: now)
            }
        }
        return true
    }

    private func handleStorageReport(_ envelope: WLRETransportEnvelope, now: Date) -> Bool {
        guard let payload = envelope.payload, let report = try? WLRECodec.decode(WLREStorageReport.self, from: payload) else { return false }
        updateWatchStorage(report, now: now)
        return true
    }

    private func updateWatchStorage(_ report: WLREStorageReport, now: Date) {
        if let existing = watchStorage, report.measuredAt < existing.measuredAt {
            // Out-of-order old reading: keep the newer one.
            return
        }
        watchStorage = report
        if let text = try? WLRECodec.encodeString(report) {
            store.setValue(text, forKey: Keys.watchStorageReport)
        }
        store.appendEvent(
            category: "storage",
            name: WLREEventName.storageReported,
            number: report.usableBytesForNewAudio().map(Double.init),
            text: report.state.title
        )
        if machine.state == .blockedByStorage {
            _ = machine.apply(.storageAvailable)
        }
        // Capacity changes clear the storage-blocked backoff so the pump can
        // fill newly available space without waiting for the long timer.
        var jobs = store.fetchTransportJobs(accountID: accountID, deviceID: deviceID)
        let ledger = store.fetchLedger(accountID: accountID, deviceID: deviceID)
        var changedAssets: [String: Date] = [:]
        for var entry in ledger where entry.eligibility.isEligible && !entry.isAvailableOfflineOnWatch && entry.lastErrorCode == "storageBlocked" {
            let decision = WLREStorageReservationPlanner.decide(
                reserving: entry.expectedByteCount ?? 0,
                watchReport: report,
                senderReservedBytes: 0
            )
            if case .allow = decision {
                entry.nextRetryDate = nil
                if entry.transportState == .failed { entry.transportState = .queued }
                entry.lastErrorCode = nil
                entry.lastErrorDomain = nil
                entry.updatedAt = now
                try? store.saveLedger(entry)
                changedAssets[entry.assetID] = now
            }
        }
        if !changedAssets.isEmpty {
            for index in jobs.indices {
                let job = jobs[index]
                guard job.kind == .libraryAudioAsset, let assetID = job.assetID, changedAssets[assetID] != nil, job.state == .failed else { continue }
                var updated = job
                updated.state = .queued
                updated.nextRetryDate = nil
                updated.lastErrorCode = nil
                updated.lastErrorDomain = nil
                updated.updatedAt = now
                try? store.saveTransportJob(updated)
                jobs[index] = updated
            }
        }
    }

    // MARK: - Page requests, control reports, failures

    private func handlePageRequest(_ envelope: WLRETransportEnvelope, now: Date) -> Bool {
        guard let payload = envelope.payload,
              let request = try? WLRECodec.decode(WLREPageRequestBody.self, from: payload),
              let root = store.latestManifestRoot(accountID: accountID, deviceID: deviceID),
              request.manifestID == root.manifestID else { return false }
        var resendNeeded = false
        for index in request.pageIndices where index >= 0 && index < root.pageIndex.count {
            let key = jobDedupKey(kind: .libraryManifestPage, manifestID: root.manifestID, pageIndex: index, assetID: nil, assetVersion: nil)
            if let job = store.fetchTransportJob(dedupKey: key) {
                if job.state != .submitted {
                    store.deleteTransportJob(operationID: job.operationID)
                    resendNeeded = true
                }
            } else {
                resendNeeded = true
            }
            store.appendEvent(category: "manifest", name: WLREEventName.recoveryInconsistencyDetected, correlationID: root.manifestID.uuidString, number: Double(index), text: "watchRequestedPage")
        }
        return resendNeeded
    }

    private func handleControlReport(_ envelope: WLRETransportEnvelope, now: Date) async -> Bool {
        guard let payload = envelope.payload, let report = try? WLRECodec.decode(WLREWatchControlReport.self, from: payload) else { return false }
        switch report.action {
        case .removeDownloadedMusic:
            let root = store.latestManifestRoot(accountID: accountID, deviceID: deviceID)
            let nowCopy = now
            let ledger = store.fetchLedger(accountID: accountID, deviceID: deviceID)
            for var entry in ledger where entry.installationState != .none || entry.verificationState != .none || entry.transportState != .none || entry.receivedByteCount != nil || entry.verifiedSHA256 != nil {
                entry.transportState = .none
                entry.verificationState = .none
                entry.installationState = .none
                entry.receivedByteCount = nil
                entry.verifiedSHA256 = nil
                entry.verifiedAt = nil
                entry.lastErrorDomain = nil
                entry.lastErrorCode = nil
                entry.nextRetryDate = nil
                entry.updatedAt = nowCopy
                try? store.saveLedger(entry)
            }
            try? store.replaceInventory(
                accountID: accountID,
                deviceID: deviceID,
                entries: [],
                manifestID: root?.manifestID,
                libraryRevision: store.intValue(forKey: Keys.revision) ?? 0,
                digest: WLREReconciliationEngine.inventoryDigest([]),
                now: nowCopy
            )
            for job in store.fetchTransportJobs(accountID: accountID, deviceID: deviceID)
                where job.kind == .libraryAudioAsset && job.state != .submitted {
                store.releaseReservations(operationID: job.operationID)
                store.deleteTransportJob(operationID: job.operationID)
            }
            store.appendEvent(
                category: "control",
                name: WLREEventName.controlApplied,
                number: Double(report.removedAssetCount),
                text: "removeDownloadedMusicConfirmed:remaining=\(report.remainingInstalledAssetCount)"
            )
            // Stay suppressed; removal is not permission to re-download.
            return false
        case .verifyDownloadedLibrary, .refreshInventory:
            let meta = store.inventoryMeta(accountID: accountID, deviceID: deviceID)
            if meta?.digest != report.inventoryDigest {
                let expected = WLREInventoryDigest(
                    accountID: accountID,
                    deviceID: deviceID,
                    manifestID: meta?.manifestID,
                    libraryRevision: meta?.libraryRevision ?? 0,
                    entryCount: report.remainingInstalledAssetCount,
                    digest: report.inventoryDigest,
                    generatedAt: now
                )
                storeExpectedInventoryDigest(expected)
                _ = await sendInventoryRequest(inventoryDigest: report.inventoryDigest, pageIndices: nil, now: now)
            }
            return true
        default:
            return true
        }
    }

    private func handleFailureReport(_ envelope: WLRETransportEnvelope, now: Date) -> Bool {
        guard let payload = envelope.payload, let report = try? WLRECodec.decode(WLREFailureReport.self, from: payload) else { return false }
        store.appendEvent(
            category: "failure",
            name: WLREEventName.recoveryInconsistencyDetected,
            assetID: report.assetID,
            number: report.pageIndex.map(Double.init),
            text: "watchFailure:\(report.category.rawValue):\(report.code)"
        )
        if let assetID = report.assetID,
           var entry = store.fetchLedger(accountID: accountID, deviceID: deviceID, assetID: assetID),
           !entry.isAvailableOfflineOnWatch,
           entry.lastErrorCode == nil {
            entry.lastErrorDomain = "WLRE"
            entry.lastErrorCode = report.code
            entry.updatedAt = now
            try? store.saveLedger(entry)
        }
        return false
    }
}
