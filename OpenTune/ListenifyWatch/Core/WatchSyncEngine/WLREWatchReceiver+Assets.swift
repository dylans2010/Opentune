import AVFoundation
import Foundation

/// Crash-recovery intent written before a verified file is moved into
/// permanent storage. If the process dies between the move and the SQLite
/// commit, launch recovery recreates the storage record from this sidecar.
struct WLREInstallIntent: Codable, Sendable, Equatable {
    var assetID: String
    var assetVersion: String
    var sha256: String
    var byteCount: Int64
    var fileName: String
    var format: String
    var operationID: UUID?
    var manifestID: UUID?
    var createdAt: Date
}

/// Asset-side half of the watch receiver: synchronous staging intake, durable
/// verification jobs, atomic installation, verification of installed assets,
/// removal, pruning, the offline index and crash recovery.
extension WLREWatchReceiver {
    // MARK: - Staged incoming files

    /// Called on the main actor immediately after the WCSession delegate moved
    /// the temporary file into durable staging and wrote its sidecar.
    func handleStagedIncomingFile(url: URL, journal: WLREIncomingJournalEntry?) {
        guard refreshIdentity(), let store, let scope = accountScope else {
            WLREIncomingStager.shared.removeStagedFile(named: url.lastPathComponent)
            return
        }
        let now = Date()
        guard let journal else {
            recordRecovery(kind: "stagedFileWithoutJournal", detail: url.lastPathComponent, outcome: "removed", now: now)
            WLREIncomingStager.shared.removeStagedFile(named: url.lastPathComponent)
            return
        }
        guard journal.accountID == scope, journal.targetDeviceID == ownDeviceID else {
            recordRecovery(kind: "stagedFileScopeMismatch", detail: journal.payloadKind, outcome: "removed", now: now)
            removeStaged(url: url, journal: journal)
            return
        }
        guard let kind = journal.stageKind else {
            recordRecovery(kind: "stagedFileUnknownKind", detail: journal.payloadKind, outcome: "removed", now: now)
            removeStaged(url: url, journal: journal)
            return
        }
        switch kind {
        case .libraryAudioAsset:
            guard let assetID = journal.assetID, WLREIdentifierValidator.isSafeIdentifier(assetID),
                  let assetVersion = journal.assetVersion, WLREIdentifierValidator.isSafeIdentifier(assetVersion) else {
                rejectStagedAudio(journal: journal, url: url, category: .invalidIncomingMetadata, code: "invalidAssetMetadata", now: now)
                return
            }
            if let sha = journal.sha256, !WLREDigest.isValidSHA256Hex(sha) {
                rejectStagedAudio(journal: journal, url: url, category: .invalidIncomingMetadata, code: "invalidDigest", now: now)
                return
            }
            if let bytes = journal.expectedByteCount, bytes < 0 {
                rejectStagedAudio(journal: journal, url: url, category: .invalidIncomingMetadata, code: "invalidByteCount", now: now)
                return
            }
            let operationID = journal.operationID
            // Duplicate delivery of the same operation (for example after a
            // sender crash-recovery resubmission) is harmless.
            if let duplicate = store.verificationJobs(accountID: scope, deviceID: ownDeviceID).first(where: { $0.operationID == operationID }) {
                removeStaged(url: url, journal: journal)
                _ = duplicate
                return
            }
            let job = WLREVerificationJob(
                accountID: scope,
                deviceID: ownDeviceID,
                assetID: assetID,
                assetVersion: assetVersion,
                stagedFilePath: url.path,
                operationID: operationID,
                manifestID: journal.manifestID,
                expectedByteCount: journal.expectedByteCount,
                expectedSHA256: journal.sha256,
                state: .pending,
                createdAt: now,
                updatedAt: now
            )
            do {
                try store.saveVerificationJob(job)
            } catch {
                recordRecovery(kind: "verificationJobPersistFailed", detail: assetID, outcome: "rejected", now: now)
                rejectStagedAudio(journal: journal, url: url, category: .databaseTransaction, code: "verificationJobPersistFailed", now: now)
                return
            }
            store.appendEvent(
                category: "asset",
                name: WLREEventName.watchFileStaged,
                assetID: assetID,
                operationID: operationID.uuidString,
                number: journal.expectedByteCount.map(Double.init)
            )
            sendReceipt(
                stage: .durablyReceived,
                job: job,
                actualByteCount: journal.expectedByteCount ?? fileSize(url),
                verifiedSHA256: nil,
                failureCategory: nil,
                failureMessage: nil,
                now: now
            )
            processVerificationJobsIfNeeded()
        case .libraryManifestPage:
            let data = (try? Data(contentsOf: url)) ?? Data()
            removeStaged(url: url, journal: journal)
            guard !data.isEmpty, data.count <= WLREConstants.maximumMessageBytes else {
                recordRecovery(kind: "stagedManifestPageInvalidSize", detail: "\(data.count)", outcome: "requestAgain", now: now)
                Task { @MainActor in
                    await self.requestManifestPages(manifestID: journal.manifestID, pageIndices: journal.pageIndex.map { [$0] } ?? [], now: Date(), markRequest: true)
                }
                return
            }
            Task { @MainActor in
                await self.handleManifestPageData(data, manifestID: journal.manifestID, expectedDigest: journal.sha256, pageIndexHint: journal.pageIndex, now: Date())
            }
        default:
            recordRecovery(kind: "stagedFileUnexpectedKind", detail: kind.rawValue, outcome: "removed", now: now)
            removeStaged(url: url, journal: journal)
        }
    }

    private func fileSize(_ url: URL) -> Int64 {
        Int64((try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
    }

    private func removeStaged(url: URL, journal: WLREIncomingJournalEntry) {
        try? FileManager.default.removeItem(at: url)
        WLREIncomingStager.shared.removeJournal(operationID: journal.operationID)
    }

    private func rejectStagedAudio(
        journal: WLREIncomingJournalEntry,
        url: URL,
        category: WLREFailureCategory,
        code: String,
        now: Date
    ) {
        removeStaged(url: url, journal: journal)
        guard let scope = accountScope else { return }
        let receipt = WLREReceipt(
            operationID: journal.operationID,
            manifestID: journal.manifestID,
            assetID: journal.assetID,
            assetVersion: journal.assetVersion,
            deviceID: ownDeviceID,
            accountID: scope,
            stage: .rejected,
            failureCategory: category,
            failureMessage: code,
            committedRevision: committedRevision,
            createdAt: now
        )
        if let payload = try? WLRECodec.encode(receipt) {
            sendEnvelope(kind: .libraryReceipt, payload: payload, manifestID: journal.manifestID, assetID: journal.assetID, assetVersion: journal.assetVersion, operationID: journal.operationID)
        }
        store?.appendEvent(category: "asset", name: WLREEventName.watchAssetRejected, assetID: journal.assetID, operationID: journal.operationID.uuidString, text: code)
    }

    private func sendReceipt(
        stage: WLREReceiptStage,
        job: WLREVerificationJob,
        actualByteCount: Int64?,
        verifiedSHA256: String?,
        failureCategory: WLREFailureCategory?,
        failureMessage: String?,
        now: Date
    ) {
        guard let scope = accountScope else { return }
        let receipt = WLREReceipt(
            operationID: job.operationID ?? job.jobID,
            manifestID: job.manifestID,
            assetID: job.assetID,
            assetVersion: job.assetVersion,
            deviceID: ownDeviceID,
            accountID: scope,
            stage: stage,
            actualByteCount: actualByteCount,
            verifiedSHA256: verifiedSHA256,
            failureCategory: failureCategory,
            failureMessage: failureMessage,
            committedRevision: committedRevision,
            createdAt: now
        )
        store?.appendEvent(category: "receipt", name: WLREEventName.watchReceiptPersisted, assetID: job.assetID, operationID: job.operationID?.uuidString, text: stage.rawValue)
        if let payload = try? WLRECodec.encode(receipt) {
            sendEnvelope(kind: .libraryReceipt, payload: payload, manifestID: job.manifestID, assetID: job.assetID, assetVersion: job.assetVersion, operationID: job.operationID)
        }
    }

    // MARK: - Verification queue

    func processVerificationJobsIfNeeded() {
        guard !verificationRunning else { return }
        verificationRunning = true
        Task { @MainActor in
            await self.runVerificationQueue()
            self.verificationRunning = false
            // A file that arrived while the previous pass was finishing may
            // have seen `verificationRunning == true` and skipped its wake-up.
            // Re-check once so no staged asset is left waiting for another event.
            if let store = self.store, let scope = self.accountScope,
               store.verificationJobs(accountID: scope, deviceID: self.ownDeviceID).contains(where: { $0.state == .pending }) {
                self.processVerificationJobsIfNeeded()
            }
            WSEWatchBackgroundCoordinator.shared.sessionContentStateChanged()
        }
    }

    private func runVerificationQueue() async {
        // Batches arrive together: keep draining until every pending job has
        // been verified or rejected, including jobs added while this pass ran.
        while true {
            guard refreshIdentity(), let store, let scope = accountScope else { return }
            let now = Date()
            let jobs = store.verificationJobs(accountID: scope, deviceID: ownDeviceID)
                .filter { $0.state == .pending && ($0.nextAttemptAt == nil || $0.nextAttemptAt! <= now) }
            if jobs.isEmpty { return }
            for job in jobs {
                if Task.isCancelled { return }
                await processVerificationJob(job)
            }
        }
    }

    private func processVerificationJob(_ original: WLREVerificationJob) async {
        guard let store, let layout else { return }
        var job = original
        job.state = .verifying
        job.attempts += 1
        job.updatedAt = Date()
        try? store.saveVerificationJob(job)

        let stagedURL = URL(fileURLWithPath: job.stagedFilePath)
        guard FileManager.default.fileExists(atPath: stagedURL.path) else {
            finishRejected(&job, category: .filePreparation, code: "stagedFileMissing", now: Date())
            return
        }
        let expectedBytes = job.expectedByteCount
        let expectedSHA = job.expectedSHA256
        let ext = stagedURL.pathExtension.lowercased()
        do {
            guard WLREOfflinePlaybackValidator.supportedExtensions.contains(ext) else {
                throw NSError(domain: "WLRE", code: 20, userInfo: [NSLocalizedDescriptionKey: "unsupportedFormat"])
            }
            // Incremental SHA-256 off the main actor. Audio is never loaded
            // into memory as one Data value.
            let verified: (sha: String, bytes: Int64) = try await Task.detached(priority: .utility) {
                let size = Int64((try stagedURL.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
                guard size > 0 else {
                    throw NSError(domain: "WLRE", code: 21, userInfo: [NSLocalizedDescriptionKey: "emptyFile"])
                }
                if let expectedBytes, expectedBytes >= 0, size != expectedBytes {
                    throw NSError(domain: "WLRE", code: 22, userInfo: [NSLocalizedDescriptionKey: "byteCountMismatch"])
                }
                let sha = try WLREDigest.sha256Hex(ofFileAt: stagedURL)
                if let expectedSHA, !expectedSHA.isEmpty, sha != expectedSHA {
                    throw NSError(domain: "WLRE", code: 23, userInfo: [NSLocalizedDescriptionKey: "checksumMismatch"])
                }
                return (sha, size)
            }.value

            // Basic playability validation with AVFoundation before install.
            guard await Self.isPlayableAudio(at: stagedURL) else {
                throw NSError(domain: "WLRE", code: 20, userInfo: [NSLocalizedDescriptionKey: "unsupportedFormat"])
            }

            let format = ext.isEmpty ? "m4a" : ext
            let fileName = WLREFilesystemLayout.audioFileName(sha256: verified.sha, format: format)
            let destination = layout.audio.appendingPathComponent(fileName)
            let manager = FileManager.default

            // 1. Recovery intent (journal) before touching permanent storage.
            let intentURL = layout.recovery.appendingPathComponent("\(job.jobID.uuidString).install.json")
            let intent = WLREInstallIntent(
                assetID: job.assetID,
                assetVersion: job.assetVersion,
                sha256: verified.sha,
                byteCount: verified.bytes,
                fileName: fileName,
                format: format,
                operationID: job.operationID,
                manifestID: job.manifestID,
                createdAt: Date()
            )
            do {
                let data = try WLRECodec.encode(intent)
                try data.write(to: intentURL, options: .atomic)
            } catch {
                throw NSError(domain: "WLRE", code: 24, userInfo: [NSLocalizedDescriptionKey: "intentWriteFailed"])
            }

            // 2. Content-addressed install. Identical verified bytes under a
            // different asset id reuse the same physical file.
            // Reuse an existing content-addressed file only when its digest
            // still matches. A corrupt file with the right length must be
            // replaced, not adopted.
            let expectedSHA = verified.sha
            let expectedBytes = verified.bytes
            let destinationValid = await Task.detached(priority: .utility) {
                let manager = FileManager.default
                guard manager.fileExists(atPath: destination.path),
                      Int64((try? destination.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0) == expectedBytes,
                      let digest = try? WLREDigest.sha256Hex(ofFileAt: destination) else { return false }
                return digest == expectedSHA
            }.value
            if !destinationValid {
                try? manager.removeItem(at: destination)
                do {
                    try manager.moveItem(at: stagedURL, to: destination)
                } catch {
                    try manager.copyItem(at: stagedURL, to: destination)
                    try? manager.removeItem(at: stagedURL)
                }
                var values = URLResourceValues()
                values.isExcludedFromBackup = true
                var mutable = destination
                try? mutable.setResourceValues(values)
            } else {
                try? manager.removeItem(at: stagedURL)
            }
            WLREIncomingStager.shared.removeJournal(operationID: job.operationID ?? job.jobID)

            // 3. Local database commit: storage record + inventory entry.
            let installedAt = Date()
            let record = WLREAssetStorageRecord(
                accountID: job.accountID,
                deviceID: ownDeviceID,
                assetID: job.assetID,
                assetVersion: job.assetVersion,
                fileName: fileName,
                byteCount: verified.bytes,
                sha256: verified.sha,
                installedAt: installedAt,
                verifiedAt: installedAt
            )
            do {
                try store.saveAssetStorageRecord(record)
                try store.upsertInventoryEntry(
                    accountID: job.accountID,
                    deviceID: ownDeviceID,
                    entry: WLREInventoryEntry(assetID: job.assetID, assetVersion: job.assetVersion, sha256: verified.sha, byteCount: verified.bytes),
                    now: installedAt
                )
            } catch {
                // The intent sidecar stays; launch recovery recreates the
                // record because the verified permanent file already exists.
                job.state = .failed
                job.failureCategory = .databaseTransaction
                job.failureMessage = "storageRecordFailed"
                job.nextAttemptAt = Date().addingTimeInterval(15)
                job.updatedAt = Date()
                try? store.saveVerificationJob(job)
                recordRecovery(kind: "storageRecordCommitFailed", detail: "asset=\(job.assetID)", outcome: "journalRetainedForRecovery", now: Date())
                return
            }
            try? manager.removeItem(at: intentURL)

            // 4. Job complete, receipt persisted and sent, index updated.
            job.state = .verified
            job.updatedAt = Date()
            try? store.saveVerificationJob(job)
            store.deleteVerificationJob(jobID: job.jobID)
            store.appendEvent(category: "asset", name: WLREEventName.watchAssetVerified, assetID: job.assetID, operationID: job.operationID?.uuidString, number: Double(verified.bytes))
            store.appendEvent(category: "asset", name: WLREEventName.watchAssetInstalled, assetID: job.assetID, operationID: job.operationID?.uuidString)
            sendReceipt(stage: .availableOffline, job: job, actualByteCount: verified.bytes, verifiedSHA256: verified.sha, failureCategory: nil, failureMessage: nil, now: Date())
            rebuildOfflineIndex()
            onLibraryChanged?()
            store.pruneEvents(now: Date())
            scheduleInventoryDigest()
            scheduleCompletionCheck()
        } catch {
            let nsError = error as NSError
            let code = nsError.userInfo[NSLocalizedDescriptionKey] as? String ?? "verificationFailed"
            let category: WLREFailureCategory
            if code == "checksumMismatch" || code == "byteCountMismatch" {
                category = .checksumMismatch
            } else if code == "unsupportedFormat" || code == "emptyFile" {
                category = .unsupportedAudioFormat
            } else {
                category = .filePreparation
            }
            finishRejected(&job, category: category, code: code, now: Date())
        }
    }

    private func finishRejected(_ job: inout WLREVerificationJob, category: WLREFailureCategory, code: String, now: Date) {
        let stagedURL = URL(fileURLWithPath: job.stagedFilePath)
        let manager = FileManager.default
        if let layout, category == .checksumMismatch, manager.fileExists(atPath: stagedURL.path) {
            // Keep the corrupted bytes in quarantine for diagnostics; never
            // expose them as audio.
            let quarantine = layout.quarantine.appendingPathComponent("\(job.assetID)-\(UUID().uuidString.prefix(8)).bin")
            try? manager.removeItem(at: quarantine)
            try? manager.moveItem(at: stagedURL, to: quarantine)
        } else {
            try? manager.removeItem(at: stagedURL)
        }
        WLREIncomingStager.shared.removeJournal(operationID: job.operationID ?? job.jobID)
        sendReceipt(stage: .rejected, job: job, actualByteCount: nil, verifiedSHA256: nil, failureCategory: category, failureMessage: code, now: now)
        job.state = .failed
        job.failureCategory = category
        job.failureMessage = code
        job.nextAttemptAt = nil
        job.updatedAt = now
        store?.appendEvent(category: "asset", name: WLREEventName.watchAssetRejected, assetID: job.assetID, operationID: job.operationID?.uuidString, text: code)
        if let store { store.deleteVerificationJob(jobID: job.jobID) }
    }

    /// AVFoundation playability check. A container the system cannot play is
    /// rejected with an explicit unsupported-format receipt.
    private static func isPlayableAudio(at url: URL) async -> Bool {
        let asset = AVURLAsset(url: url)
        do {
            return try await asset.load(.isPlayable)
        } catch {
            return false
        }
    }

    // MARK: - Installed asset verification, removal, pruning

    /// Re-hashes every installed file. Invalid files are removed from the
    /// record and inventory (and from disk when not leased) so the sender
    /// resends only those assets.
    func verifyInstalledAssets(now: Date) async {
        guard refreshIdentity(), let store, let scope = accountScope, let layout else { return }
        let records = store.assetStorageRecords(accountID: scope, deviceID: ownDeviceID)
        for record in records {
            let url = layout.audio.appendingPathComponent(record.fileName)
            let expectedSHA = record.sha256
            let expectedBytes = record.byteCount
            let result: WLREOfflinePlaybackValidator.ValidationResult = await Task.detached(priority: .utility) {
                let manager = FileManager.default
                guard manager.fileExists(atPath: url.path) else { return .missingFile }
                let size = Int64((try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
                guard size > 0 else { return .missingFile }
                if size != expectedBytes { return .sizeMismatch(expected: expectedBytes, actual: size) }
                guard let digest = try? WLREDigest.sha256Hex(ofFileAt: url) else { return .missingFile }
                return digest == expectedSHA ? .valid : .digestMismatch
            }.value
            guard result != .valid else { continue }
            let leased = leases.isLeased(assetID: record.assetID)
            store.deleteAssetStorageRecord(accountID: scope, deviceID: ownDeviceID, assetID: record.assetID, assetVersion: record.assetVersion)
            store.deleteInventoryEntry(accountID: scope, deviceID: ownDeviceID, assetID: record.assetID, assetVersion: record.assetVersion)
            let remaining = store.assetStorageRecordsReferencing(fileName: record.fileName, accountID: scope, deviceID: ownDeviceID)
            if remaining.isEmpty && !leased {
                try? FileManager.default.removeItem(at: url)
            }
            store.recordRecovery(
                kind: "installedAssetInvalid",
                detail: "asset=\(record.assetID)",
                outcome: leased ? "deferredByPlaybackLease" : "removedForResend",
                accountID: scope,
                deviceID: ownDeviceID,
                resolved: !leased,
                now: now
            )
            let report = WLREFailureReport(
                category: .checksumMismatch,
                code: "installedAssetInvalid",
                assetID: record.assetID,
                manifestID: committedManifestID,
                occurredAt: now
            )
            if let payload = try? WLRECodec.encode(report) {
                sendEnvelope(kind: .libraryFailure, payload: payload, manifestID: committedManifestID, assetID: record.assetID)
            }
        }
    }

    /// Removes every downloaded asset for this watch except files protected by
    /// an active playback lease. Library metadata and the committed manifest
    /// stay intact.
    func removeAllDownloadedAssets(now: Date) -> (removed: Int, remaining: Int, deferred: Int) {
        guard refreshIdentity(), let store, let scope = accountScope, let layout else { return (0, 0, 0) }
        var removed = 0
        var deferred = 0
        for record in store.assetStorageRecords(accountID: scope, deviceID: ownDeviceID) {
            if leases.isLeased(assetID: record.assetID) {
                deferred += 1
                continue
            }
            store.deleteAssetStorageRecord(accountID: scope, deviceID: ownDeviceID, assetID: record.assetID, assetVersion: record.assetVersion)
            store.deleteInventoryEntry(accountID: scope, deviceID: ownDeviceID, assetID: record.assetID, assetVersion: record.assetVersion)
            let remaining = store.assetStorageRecordsReferencing(fileName: record.fileName, accountID: scope, deviceID: ownDeviceID)
            if remaining.isEmpty {
                try? FileManager.default.removeItem(at: layout.audio.appendingPathComponent(record.fileName))
            }
            removed += 1
        }
        // Remove queued/staged work so nothing already in flight installs after
        // the user asked for removal.
        for job in store.verificationJobs(accountID: scope, deviceID: ownDeviceID) {
            try? FileManager.default.removeItem(atPath: job.stagedFilePath)
            WLREIncomingStager.shared.removeJournal(operationID: job.operationID ?? job.jobID)
            store.deleteVerificationJob(jobID: job.jobID)
        }
        let referenced = Set(store.assetStorageRecords(accountID: scope, deviceID: ownDeviceID).map(\.fileName))
        if let files = try? FileManager.default.contentsOfDirectory(at: layout.audio, includingPropertiesForKeys: nil) {
            for file in files where !referenced.contains(file.lastPathComponent) {
                try? FileManager.default.removeItem(at: file)
            }
        }
        let remainingCount = store.assetStorageRecords(accountID: scope, deviceID: ownDeviceID).count
        return (removed, remainingCount, deferred)
    }

    /// Deletes installed assets that are not part of the committed revision:
    /// removed tracks, replaced versions and content no longer referenced.
    func pruneUnreferencedAssets(now: Date) async {
        guard refreshIdentity(), let store, let scope = accountScope, let layout else { return }
        let desired = store.desiredAssets(accountID: scope, deviceID: ownDeviceID, revision: committedRevision)
        let keep = Set(desired.map { "\($0.assetID)|\($0.assetVersion)" })
        for record in store.assetStorageRecords(accountID: scope, deviceID: ownDeviceID) where !keep.contains("\(record.assetID)|\(record.assetVersion)") {
            guard !leases.isLeased(assetID: record.assetID) else { continue }
            store.deleteAssetStorageRecord(accountID: scope, deviceID: ownDeviceID, assetID: record.assetID, assetVersion: record.assetVersion)
            store.deleteInventoryEntry(accountID: scope, deviceID: ownDeviceID, assetID: record.assetID, assetVersion: record.assetVersion)
            let remaining = store.assetStorageRecordsReferencing(fileName: record.fileName, accountID: scope, deviceID: ownDeviceID)
            if remaining.isEmpty {
                try? FileManager.default.removeItem(at: layout.audio.appendingPathComponent(record.fileName))
            }
            store.appendEvent(category: "storage", name: WLREEventName.recoveryInconsistencyResolved, assetID: record.assetID, text: "prunedUnreferenced")
        }
    }

    // MARK: - Offline index

    /// Rebuilds the in-memory offline availability index from persisted
    /// storage records and the committed desired assets.
    func rebuildOfflineIndex() {
        guard refreshIdentity(), let store, let scope = accountScope, let layout else { return }
        let desired = store.desiredAssets(accountID: scope, deviceID: ownDeviceID, revision: committedRevision)
        var tracksByAsset: [String: [String]] = [:]
        for asset in desired {
            if !(tracksByAsset[asset.assetID]?.contains(asset.trackID) ?? false) {
                tracksByAsset[asset.assetID, default: []].append(asset.trackID)
            }
        }
        var installed: [WLREInstalledAsset] = []
        for record in store.assetStorageRecords(accountID: scope, deviceID: ownDeviceID) {
            let url = layout.audio.appendingPathComponent(record.fileName)
            guard FileManager.default.fileExists(atPath: url.path) else { continue }
            installed.append(WLREInstalledAsset(
                assetID: record.assetID,
                assetVersion: record.assetVersion,
                sha256: record.sha256,
                byteCount: record.byteCount,
                fileURL: url,
                trackIDs: tracksByAsset[record.assetID] ?? [],
                isVerified: record.verifiedAt != nil
            ))
        }
        offlineIndex.replace(with: installed)
        installedAssetCount = installed.count
    }

    // MARK: - Independent library projection

    /// Library tracks and playlists committed from the latest manifest. Used
    /// by the watch UI and playback resolver when the legacy library snapshot
    /// is missing tracks that the replication manifest carries.
    func replicatedLibrary() -> WLREWatchLibraryProjection {
        guard refreshIdentity(), let store, let scope = accountScope else {
            return WLREWatchLibraryProjection(tracks: [], playlists: [], playlistSongOrder: [:], favoriteTrackIDs: [])
        }
        let entities = store.libraryEntities(accountID: scope, deviceID: ownDeviceID, revision: committedRevision)
        guard !entities.isEmpty else {
            return WLREWatchLibraryProjection(tracks: [], playlists: [], playlistSongOrder: [:], favoriteTrackIDs: [])
        }
        var favorites = Set<String>()
        var playlistEntities: [(id: String, name: String, createdAt: Date?)] = []
        var entriesByPlaylist: [String: [(position: Int, trackID: String)]] = [:]
        var trackEntities: [WLRELibraryEntityRecord] = []
        for entity in entities {
            switch entity.entityType {
            case .favorite:
                if let trackID = entity.trackID { favorites.insert(trackID) }
            case .playlist:
                playlistEntities.append((entity.entityID, entity.title ?? "Playlist", entity.addedAt))
            case .playlistEntry:
                guard let playlistID = entity.parentID, let trackID = entity.trackID else { continue }
                entriesByPlaylist[playlistID, default: []].append((entity.position ?? Int.max, trackID))
            case .track:
                trackEntities.append(entity)
            default:
                break
            }
        }
        var orderByPlaylist: [String: [String]] = [:]
        var membership: [String: [String]] = [:]
        for (playlistID, entries) in entriesByPlaylist {
            let ordered = entries.sorted { lhs, rhs in
                lhs.position == rhs.position ? lhs.trackID < rhs.trackID : lhs.position < rhs.position
            }
            var seenTracks = Set<String>()
            var ids: [String] = []
            for entry in ordered where seenTracks.insert(entry.trackID).inserted {
                ids.append(entry.trackID)
                if !(membership[entry.trackID]?.contains(playlistID) ?? false) {
                    membership[entry.trackID, default: []].append(playlistID)
                }
            }
            orderByPlaylist[playlistID] = ids
        }
        var artworkByTrack: [String: String] = [:]
        for entity in trackEntities {
            let trackID = entity.trackID ?? entity.entityID
            if let artwork = entity.artworkURL, !artwork.isEmpty { artworkByTrack[trackID] = artwork }
        }
        var tracks: [LCWLibraryTrack] = []
        tracks.reserveCapacity(trackEntities.count)
        for entity in trackEntities {
            let trackID = entity.trackID ?? entity.entityID
            guard !trackID.isEmpty else { continue }
            let snapshot = LCWTrackSnapshot(
                id: trackID,
                title: entity.title ?? "Unknown Title",
                artist: entity.artist ?? "Unknown Artist",
                album: entity.album ?? "",
                duration: Double(entity.durationMs ?? 0) / 1000,
                artworkID: entity.artworkURL,
                providerID: entity.providerID ?? "listenify",
                isExplicit: entity.isExplicit ?? false,
                isLocal: entity.isLocal ?? false,
                isAvailableOffline: verifiedLocalFileURL(forTrack: trackID) != nil
            )
            tracks.append(LCWLibraryTrack(
                track: snapshot,
                playlists: membership[trackID] ?? [],
                favorite: favorites.contains(trackID),
                addedAt: entity.addedAt,
                playCount: entity.playCount ?? 0,
                lastPlayedAt: entity.lastPlayedAt
            ))
        }
        let playlists: [LCWPlaylistSummary] = playlistEntities.map { playlist in
            let trackIDs = orderByPlaylist[playlist.id] ?? []
            let artwork = trackIDs.lazy.compactMap { artworkByTrack[$0] }.first
            return LCWPlaylistSummary(
                id: playlist.id,
                name: playlist.name,
                trackCount: trackIDs.count,
                artworkID: artwork,
                updatedAt: playlist.createdAt
            )
        }
        return WLREWatchLibraryProjection(
            tracks: tracks,
            playlists: playlists,
            playlistSongOrder: orderByPlaylist,
            favoriteTrackIDs: Array(favorites)
        )
    }

    /// Metadata for one replicated track, read from the watch's independent
    /// library database. Returns nil when the committed manifest has no such
    /// track.
    func trackSnapshot(forTrack trackID: String) -> LCWTrackSnapshot? {
        guard refreshIdentity(), let store, let scope = accountScope, !trackID.isEmpty else { return nil }
        let entities = store.libraryEntities(accountID: scope, deviceID: ownDeviceID, revision: committedRevision)
        guard let entity = entities.first(where: { $0.entityType == .track && ($0.trackID == trackID || $0.entityID == trackID) }) else {
            return nil
        }
        return LCWTrackSnapshot(
            id: trackID,
            title: entity.title ?? "Unknown Title",
            artist: entity.artist ?? "Unknown Artist",
            album: entity.album ?? "",
            duration: Double(entity.durationMs ?? 0) / 1000,
            artworkID: entity.artworkURL,
            providerID: entity.providerID ?? "listenify",
            isExplicit: entity.isExplicit ?? false,
            isLocal: entity.isLocal ?? false,
            isAvailableOffline: verifiedLocalFileURL(forTrack: trackID) != nil
        )
    }

    // MARK: - Launch recovery

    /// Deterministic, idempotent recovery after a crash, restart or long
    /// suspension. Runs once per configured identity and on reconnect.
    func recoverOnLaunch(now: Date) async {
        guard refreshIdentity(), let store, let scope = accountScope, let layout else { return }

        // 1. Install intents: reconcile filesystem and database after a crash
        // between moving a verified file and committing its storage record.
        if let intents = try? FileManager.default.contentsOfDirectory(at: layout.recovery, includingPropertiesForKeys: nil) {
            for url in intents where url.lastPathComponent.hasSuffix(".install.json") {
                guard let data = try? Data(contentsOf: url), let intent = try? WLRECodec.decode(WLREInstallIntent.self, from: data) else {
                    try? FileManager.default.removeItem(at: url)
                    continue
                }
                let existing = store.assetStorageRecord(accountID: scope, deviceID: ownDeviceID, assetID: intent.assetID, assetVersion: intent.assetVersion)
                if existing != nil {
                    try? FileManager.default.removeItem(at: url)
                    continue
                }
                let fileURL = layout.audio.appendingPathComponent(intent.fileName)
                if FileManager.default.fileExists(atPath: fileURL.path), fileSize(fileURL) == intent.byteCount {
                    let record = WLREAssetStorageRecord(
                        accountID: scope,
                        deviceID: ownDeviceID,
                        assetID: intent.assetID,
                        assetVersion: intent.assetVersion,
                        fileName: intent.fileName,
                        byteCount: intent.byteCount,
                        sha256: intent.sha256,
                        installedAt: intent.createdAt,
                        verifiedAt: now
                    )
                    do {
                        try store.saveAssetStorageRecord(record)
                        try store.upsertInventoryEntry(
                            accountID: scope,
                            deviceID: ownDeviceID,
                            entry: WLREInventoryEntry(assetID: intent.assetID, assetVersion: intent.assetVersion, sha256: intent.sha256, byteCount: intent.byteCount),
                            now: now
                        )
                        store.recordRecovery(kind: "interruptedInstallRecovered", detail: "asset=\(intent.assetID)", outcome: "storageRecordRecreated", accountID: scope, deviceID: ownDeviceID, resolved: true, now: now)
                        store.appendEvent(category: "asset", name: WLREEventName.watchAssetInstalled, assetID: intent.assetID, text: "recoveredFromIntent")
                    } catch {
                        continue
                    }
                }
                try? FileManager.default.removeItem(at: url)
            }
        }

        // 2. Staged files: recreate verification jobs for sidecars whose job is
        // missing (crash between staging and the database commit).
        let staged = WLREIncomingStager.shared.pendingJournalEntries()
        let existingJobs = store.verificationJobs(accountID: scope, deviceID: ownDeviceID)
        let jobOperationIDs = Set(existingJobs.compactMap(\.operationID))
        let jobPaths = Set(existingJobs.map(\.stagedFilePath))
        for entry in staged.valid {
            let stagedURL = layout.staging.appendingPathComponent(entry.stagedFileName)
            // The staging directory may differ from the layout directory if
            // the file was staged under the shared incoming directory.
            let fileURL = FileManager.default.fileExists(atPath: stagedURL.path)
                ? stagedURL
                : (WLREIncomingStager.shared.currentDirectory()?.appendingPathComponent(entry.stagedFileName) ?? stagedURL)
            guard FileManager.default.fileExists(atPath: fileURL.path) else { continue }
            if jobOperationIDs.contains(entry.operationID) || jobPaths.contains(fileURL.path) { continue }
            guard entry.accountID == scope, entry.targetDeviceID == ownDeviceID, let kind = entry.stageKind else { continue }
            switch kind {
            case .libraryAudioAsset:
                guard let assetID = entry.assetID, let assetVersion = entry.assetVersion,
                      WLREIdentifierValidator.isSafeIdentifier(assetID), WLREIdentifierValidator.isSafeIdentifier(assetVersion) else {
                    continue
                }
                let job = WLREVerificationJob(
                    accountID: scope,
                    deviceID: ownDeviceID,
                    assetID: assetID,
                    assetVersion: assetVersion,
                    stagedFilePath: fileURL.path,
                    operationID: entry.operationID,
                    manifestID: entry.manifestID,
                    expectedByteCount: entry.expectedByteCount,
                    expectedSHA256: entry.sha256,
                    state: .pending,
                    createdAt: now,
                    updatedAt: now
                )
                do {
                    try store.saveVerificationJob(job)
                    sendReceipt(stage: .durablyReceived, job: job, actualByteCount: entry.expectedByteCount ?? fileSize(fileURL), verifiedSHA256: nil, failureCategory: nil, failureMessage: nil, now: now)
                    store.recordRecovery(kind: "orphanedStagedAssetRecovered", detail: "asset=\(assetID)", outcome: "verificationJobRecreated", accountID: scope, deviceID: ownDeviceID, resolved: true, now: now)
                } catch {
                    store.recordRecovery(kind: "orphanedStagedAssetPersistFailed", detail: "asset=\(assetID)", outcome: "retryLater", accountID: scope, deviceID: ownDeviceID, resolved: false, now: now)
                }
            case .libraryManifestPage:
                if let data = try? Data(contentsOf: fileURL), !data.isEmpty {
                    await handleManifestPageData(data, manifestID: entry.manifestID, expectedDigest: entry.sha256, pageIndexHint: entry.pageIndex, now: now)
                }
                removeStaged(url: fileURL, journal: entry)
            default:
                break
            }
        }
        for orphan in staged.orphanSidecars {
            try? FileManager.default.removeItem(at: orphan)
        }
        // Files without any sidecar are untrusted (the crash happened before
        // the sidecar existed). Remove them once they are clearly abandoned.
        for url in WLREIncomingStager.shared.filesWithoutJournal() {
            let modified = (try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? now
            if now.timeIntervalSince(modified) > 30 * 60 {
                try? FileManager.default.removeItem(at: url)
                store.recordRecovery(kind: "stagedFileWithoutJournalRemoved", detail: url.lastPathComponent, outcome: "removed", accountID: scope, deviceID: ownDeviceID, resolved: true, now: now)
            }
        }

        // 3. Manifest page journals (crash between page write and DB commit).
        if let pageFiles = try? FileManager.default.contentsOfDirectory(at: layout.journals, includingPropertiesForKeys: nil) {
            for url in pageFiles where url.lastPathComponent.hasSuffix(".json") && url.lastPathComponent.hasPrefix("page-") {
                guard let data = try? Data(contentsOf: url) else {
                    try? FileManager.default.removeItem(at: url)
                    continue
                }
                let manifestID = Self.parseManifestID(fromPageJournalName: url.lastPathComponent)
                await handleManifestPageData(data, manifestID: manifestID, expectedDigest: nil, pageIndexHint: nil, now: now)
                try? FileManager.default.removeItem(at: url)
            }
        }

        // 4. Quarantine retention: keep rejected bytes briefly for diagnostics.
        if let quarantineFiles = try? FileManager.default.contentsOfDirectory(at: layout.quarantine, includingPropertiesForKeys: [.contentModificationDateKey]) {
            for url in quarantineFiles {
                let modified = (try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? now
                if now.timeIntervalSince(modified) > 24 * 60 * 60 {
                    try? FileManager.default.removeItem(at: url)
                }
            }
        }

        // 5. Inventory table must match verified storage records.
        let entries = currentInventoryEntries()
        let digest = WLREReconciliationEngine.inventoryDigest(entries)
        let meta = store.inventoryMeta(accountID: scope, deviceID: ownDeviceID)
        if meta?.digest != digest || meta?.entryCount != entries.count || meta?.libraryRevision != committedRevision {
            try? store.replaceInventory(
                accountID: scope,
                deviceID: ownDeviceID,
                entries: entries,
                manifestID: committedManifestID,
                libraryRevision: committedRevision,
                digest: digest,
                now: now
            )
        }

        rebuildOfflineIndex()
        await tryCommitManifestIfReady(now: now)
        processVerificationJobsIfNeeded()
        await sendInventory(now: now, pageIndices: nil)
        await sendStorageReport(now: now)
        await sendCompletionReceiptIfReady(now: now)
    }

    private static func parseManifestID(fromPageJournalName name: String) -> UUID? {
        // "page-<UUID>-<index>.json"
        let trimmed = name.replacingOccurrences(of: "page-", with: "").replacingOccurrences(of: ".json", with: "")
        let parts = trimmed.split(separator: "-")
        guard parts.count >= 6 else { return nil }
        let uuidPart = parts.prefix(5).joined(separator: "-")
        return UUID(uuidString: uuidPart)
    }
}

/// Playable library projection built from the committed manifest entities.
struct WLREWatchLibraryProjection: Sendable {
    var tracks: [LCWLibraryTrack]
    var playlists: [LCWPlaylistSummary]
    var playlistSongOrder: [String: [String]]
    var favoriteTrackIDs: [String]
}
