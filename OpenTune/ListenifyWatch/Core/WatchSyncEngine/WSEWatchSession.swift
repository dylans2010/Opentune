import Foundation
import Observation
import os
import WatchConnectivity
@preconcurrency import WatchKit

/// Carries a non-Sendable payload (WatchConnectivity dictionaries) across a
/// main-queue hop. The box itself is immutable after creation.
struct WSEUncheckedSendableBox<Value>: @unchecked Sendable {
    let value: Value
}

enum WSEWatchActivationState: String, Equatable, Sendable {
    case unknown
    case unsupported
    case notActivated
    case inactive
    case activated
}

struct WSEWatchConnectionFacts: Sendable, Equatable {
    var activation: WSEWatchActivationState
    var isReachable: Bool
    var isCompanionInstalled: Bool
}

enum WSEWatchSessionError: LocalizedError, Equatable {
    case unsupported
    case notActivated
    case unreachable
    case timeout
    case sendFailed(String)

    var errorDescription: String? {
        switch self {
        case .unsupported: return "WatchConnectivity is not available on this device."
        case .notActivated: return "The connection to your iPhone is not active yet."
        case .unreachable: return "Your iPhone is not reachable right now."
        case .timeout: return "Your iPhone did not answer in time."
        case .sendFailed(let message): return message
        }
    }
}

private final class WSEWatchReplyBox: @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: CheckedContinuation<Void, Error>?

    init(_ continuation: CheckedContinuation<Void, Error>) {
        self.continuation = continuation
    }

    func finish(throwing error: Error? = nil) {
        lock.lock()
        let pending = continuation
        continuation = nil
        lock.unlock()
        guard let pending else { return }
        if let error {
            pending.resume(throwing: error)
        } else {
            pending.resume()
        }
    }
}

/// Fixed directory used from the nonisolated file callback. The incoming file
/// MUST be moved before the delegate returns; the system removes it after.
private final class WSEWatchIncomingBox: @unchecked Sendable {
    static let shared = WSEWatchIncomingBox()
    private let lock = NSLock()
    private var directory: URL?
    private let logger = Logger(subsystem: "com.opentune.ios.watch", category: "wse.incoming")

    func setDirectory(_ url: URL) {
        lock.lock()
        directory = url
        lock.unlock()
    }

    private func currentDirectory() -> URL {
        lock.lock()
        let value = directory
        lock.unlock()
        if let value { return value }
        let fallback = WSEWatchStore.defaultDirectory().appendingPathComponent("incoming", isDirectory: true)
        try? FileManager.default.createDirectory(at: fallback, withIntermediateDirectories: true)
        return fallback
    }

    /// Moves the file and writes a sidecar record. Runs synchronously on the
    /// WCSession callback queue.
    func accept(_ file: WCSessionFile) -> WSEIncomingFileRecord? {
        let directory = currentDirectory()
        let manager = FileManager.default
        do {
            try manager.createDirectory(at: directory, withIntermediateDirectories: true)
        } catch {
            logger.error("cannot create incoming directory")
            return nil
        }
        let metadata = file.metadata ?? [:]
        let rawTransferID = metadata[WSEConstants.transferIDKey] as? String
        let safeID = (rawTransferID ?? UUID().uuidString).filter { $0.isLetter || $0.isNumber || $0 == "-" || $0 == "_" }
        let base = (safeID.isEmpty ? UUID().uuidString : safeID) + "-" + String(UUID().uuidString.prefix(8))
        let fileExt = file.fileURL.pathExtension.lowercased()
        let ext = Self.preferredExtension(metadata: metadata, fallback: fileExt.isEmpty ? "bin" : fileExt)
        let target = directory.appendingPathComponent(base + "." + ext)
        do {
            try? manager.removeItem(at: target)
            do {
                try manager.moveItem(at: file.fileURL, to: target)
            } catch {
                try manager.copyItem(at: file.fileURL, to: target)
            }
        } catch {
            logger.error("could not move incoming file: \(error.localizedDescription, privacy: .public)")
            return nil
        }
        return makeRecord(target: target, metadata: metadata, rawTransferID: rawTransferID, base: base, ext: ext)
    }

    /// File delivered by the DEBUG simulator-only link (no WCSessionFile
    /// exists on the simulator). Writes the bytes into the same incoming
    /// folder and builds the same sidecar record, so the import pipeline is
    /// identical.
    func acceptSimulated(data: Data, metadata: [String: Any]) -> WSEIncomingFileRecord? {
        let directory = currentDirectory()
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        } catch {
            logger.error("cannot create incoming directory")
            return nil
        }
        let rawTransferID = metadata[WSEConstants.transferIDKey] as? String
        let safeID = (rawTransferID ?? UUID().uuidString).filter { $0.isLetter || $0.isNumber || $0 == "-" || $0 == "_" }
        let base = (safeID.isEmpty ? UUID().uuidString : safeID) + "-" + String(UUID().uuidString.prefix(8))
        // The simulator link has no WCSessionFile, so recover the extension
        // from the sender's metadata (or the file's own magic bytes).
        let declared = Self.preferredExtension(metadata: metadata, fallback: "")
        let ext = declared.isEmpty ? (Self.sniffExtension(data) ?? "bin") : declared
        let target = directory.appendingPathComponent(base + "." + ext)
        do {
            try data.write(to: target, options: .atomic)
        } catch {
            logger.error("could not store incoming file: \(error.localizedDescription, privacy: .public)")
            return nil
        }
        return makeRecord(target: target, metadata: metadata, rawTransferID: rawTransferID, base: base, ext: ext)
    }

    /// Chooses a safe file extension, preferring the sender's original file
    /// name/extension when the transport gives us a generic temporary URL.
    static func preferredExtension(metadata: [String: Any], fallback: String) -> String {
        let allowed: Set<String> = ["m4a", "mp3", "aac", "wav", "aif", "aiff", "flac", "caf", "jpg", "jpeg", "png", "heic", "bin"]
        func clean(_ raw: String) -> String? {
            let ext = raw.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "."))
            return allowed.contains(ext) ? ext : nil
        }
        if let direct = metadata["wse.fileExtension"] as? String, let ext = clean(direct), ext != "bin" {
            return ext
        }
        if let name = metadata["wse.fileName"] as? String {
            let ext = URL(fileURLWithPath: name).pathExtension
            if let valid = clean(ext), valid != "bin" { return valid }
        }
        if let fb = clean(fallback) { return fb }
        return "bin"
    }

    /// Detects common media containers from their magic bytes.
    static func sniffExtension(_ data: Data) -> String? {
        let bytes = [UInt8](data.prefix(16))
        guard bytes.count >= 12 else { return nil }
        if bytes[4] == 0x66, bytes[5] == 0x74, bytes[6] == 0x79, bytes[7] == 0x70 { return "m4a" }
        if bytes[0] == 0x49, bytes[1] == 0x44, bytes[2] == 0x33 { return "mp3" }
        if bytes[0] == 0xFF, (bytes[1] & 0xE0) == 0xE0 { return "mp3" }
        if bytes[0] == 0x52, bytes[1] == 0x49, bytes[2] == 0x46, bytes[3] == 0x46 { return "wav" }
        if bytes[0] == 0x66, bytes[1] == 0x4C, bytes[2] == 0x61, bytes[3] == 0x43 { return "flac" }
        if bytes[0] == 0x46, bytes[1] == 0x4F, bytes[2] == 0x52, bytes[3] == 0x4D { return "aiff" }
        if bytes[0] == 0x63, bytes[1] == 0x61, bytes[2] == 0x66, bytes[3] == 0x66 { return "caf" }
        if bytes[0] == 0xFF, bytes[1] == 0xD8, bytes[2] == 0xFF { return "jpg" }
        if bytes[0] == 0x89, bytes[1] == 0x50, bytes[2] == 0x4E, bytes[3] == 0x47 { return "png" }
        return nil
    }

    private func makeRecord(target: URL, metadata: [String: Any], rawTransferID: String?, base: String, ext: String) -> WSEIncomingFileRecord? {
        let directory = currentDirectory()
        let size = Int64((try? target.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
        let manifestData: Data? = {
            if let data = metadata["wse.manifest"] as? Data { return data }
            if let data = metadata["wse.manifest"] as? NSData { return data as Data }
            return nil
        }()
        let record = WSEIncomingFileRecord(
            filePath: target.path,
            kind: metadata[WSEConstants.fileKindKey] as? String,
            transferID: rawTransferID,
            snapshotID: metadata[WSEConstants.snapshotIDKey] as? String,
            segmentIndex: Self.intValue(metadata[WSEConstants.segmentIndexKey]),
            segmentCount: Self.intValue(metadata[WSEConstants.segmentCountKey]),
            checksum: metadata["wse.checksum"] as? String,
            manifestData: manifestData,
            itemID: metadata["wse.itemID"] as? String,
            sizeBytes: Self.int64Value(metadata["wse.size"]) ?? size
        )
        if let data = try? WSECodec.encode(record) {
            try? data.write(to: directory.appendingPathComponent(base + "." + ext + ".meta.json"), options: .atomic)
        }
        return record
    }

    /// Reads sidecar files left behind by an earlier run so interrupted work
    /// can continue.
    func pendingRecords() -> [WSEIncomingFileRecord] {
        let directory = currentDirectory()
        guard let contents = try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil) else { return [] }
        var records: [WSEIncomingFileRecord] = []
        for url in contents where url.lastPathComponent.hasSuffix(".meta.json") {
            guard let data = try? Data(contentsOf: url),
                  let record = try? WSECodec.decode(WSEIncomingFileRecord.self, from: data) else { continue }
            if FileManager.default.fileExists(atPath: record.filePath) {
                records.append(record)
            } else {
                try? FileManager.default.removeItem(at: url)
            }
        }
        return records.sorted { $0.receivedAt < $1.receivedAt }
    }

    func remove(record: WSEIncomingFileRecord) {
        let manager = FileManager.default
        try? manager.removeItem(atPath: record.filePath)
        try? manager.removeItem(atPath: record.filePath + ".meta.json")
    }

    private static func intValue(_ value: Any?) -> Int? {
        if let value = value as? Int { return value }
        if let value = value as? NSNumber { return value.intValue }
        if let value = value as? String { return Int(value) }
        return nil
    }

    private static func int64Value(_ value: Any?) -> Int64? {
        if let value = value as? Int64 { return value }
        if let value = value as? Int { return Int64(value) }
        if let value = value as? NSNumber { return value.int64Value }
        if let value = value as? String { return Int64(value) }
        return nil
    }
}

/// The ONE WCSession delegate on the Apple Watch. Every WSE envelope, legacy
/// LCW envelope (playback, authorization, artwork) and incoming file passes
/// through here. Work is handed to the main actor; ordering of queued messages
/// is preserved by the main queue.
final class WSEWatchSessionManager: NSObject, WCSessionDelegate, @unchecked Sendable {
    static let shared = WSEWatchSessionManager()
    private static let logger = Logger(subsystem: "com.opentune.ios.watch", category: "wse.session")

    private let lock = NSLock()
    private var session: WCSession?
    private var storedActivation: WSEWatchActivationState = .unknown
    private var storedReachable = false
    private var storedCompanionInstalled = true
    private var outbox: [WSEEnvelope] = []
    /// WLRE user-info dictionaries waiting for session activation.
    private var wlreOutbox: [[String: Any]] = []
    /// WLRE envelopes or files handed to the main actor but not finished yet.
    private var wlrePendingCount = 0
    #if DEBUG && targetEnvironment(simulator)
    /// DEBUG simulator-only localhost transport. Never compiled for device.
    private let simLink = WSESimulatorLink(role: .watch)
    #endif

    var onWSEEnvelope: (@Sendable (WSEEnvelope) -> Void)?
    var onLCWEnvelope: (@Sendable (LCWEnvelope) -> Void)?
    var onFile: (@Sendable (WSEIncomingFileRecord) -> Void)?
    /// WatchFaceKit side channel on the same session (additive `wfk.*` keys).
    var onWFKMessage: (@Sendable ([String: Any]) -> Void)?
    var onWFKFile: (@Sendable (URL, [String: Any]) -> Void)?
    var onConnectionChange: (@Sendable (WSEWatchConnectionFacts) -> Void)?
    /// Inline snapshot fast path: manifest + compressed payload in one blob.
    var onInlineSnapshot: (@Sendable (WSESnapshotManifest, Data) -> Void)?
    /// An inline blob arrived but could not be decoded; the engine decides
    /// whether to ask the iPhone for a fresh snapshot.
    var onMalformedInlineSnapshot: (@Sendable () -> Void)?
    /// WLRE client hooks (Automatic Download Library). The replication
    /// receiver is a client of this one session and never creates its own
    /// WCSession or replaces the delegate. `done` must be called when the
    /// main-actor processing of the envelope or staged file has finished.
    var onWLREEnvelope: (@Sendable (WLRETransportEnvelope, @escaping @Sendable () -> Void) -> Void)?
    var onWLREFile: (@Sendable (URL, WLREIncomingJournalEntry?, @escaping @Sendable () -> Void) -> Void)?

    func configure(incomingDirectory: URL) {
        WSEWatchIncomingBox.shared.setDirectory(incomingDirectory)
    }

    /// Files moved to disk by an earlier run that have not been processed.
    func pendingIncomingRecords() -> [WSEIncomingFileRecord] {
        WSEWatchIncomingBox.shared.pendingRecords()
    }

    func discardIncoming(_ record: WSEIncomingFileRecord) {
        WSEWatchIncomingBox.shared.remove(record: record)
    }

    func activate() {
        #if DEBUG && targetEnvironment(simulator)
        // Apple WatchConnectivity is never paired inside the simulator, so the
        // DEBUG build carries the same envelopes over a localhost link.
        activateSimulatorLink()
        return
        #endif
        lock.lock()
        let already = session
        lock.unlock()
        if let already {
            if already.activationState != .activated {
                already.activate()
            }
            return
        }
        guard WCSession.isSupported() else {
            updateActivation(.unsupported, reachable: false, companionInstalled: true)
            return
        }
        let newSession = WCSession.default
        newSession.delegate = self
        lock.lock()
        session = newSession
        lock.unlock()
        newSession.activate()
    }

    var activation: WSEWatchActivationState {
        lock.lock()
        defer { lock.unlock() }
        return storedActivation
    }

    var isReachable: Bool {
        lock.lock()
        defer { lock.unlock() }
        return storedReachable
    }

    var isCompanionInstalled: Bool {
        lock.lock()
        defer { lock.unlock() }
        return storedCompanionInstalled
    }

    #if DEBUG && targetEnvironment(simulator)
    private func activateSimulatorLink() {
        simLink.onReachability = { [weak self] connected in
            guard let self else { return }
            self.updateActivation(connected ? .activated : .inactive, reachable: connected, companionInstalled: true)
        }
        simLink.onDictionary = { [weak self] dictionary in
            self?.deliver(dictionary)
        }
        simLink.onData = { [weak self] data in
            self?.deliverInlineSnapshot(data)
        }
        simLink.onFile = { [weak self] data, metadata in
            guard let self else { return }
            // DEBUG simulator link: WLRE files take the same durable staging
            // path as a real WCSessionFile, just with the bytes written to a
            // temporary file first.
            if let envelope = WLREEnvelopeCodec.envelope(fromFileMetadata: metadata) {
                guard let envelopeData = metadata[WLREConstants.envelopeKey] as? Data else { return }
                let directory = WLREIncomingStager.shared.currentDirectory() ?? FileManager.default.temporaryDirectory
                let ext = (metadata[WLREConstants.fileExtensionKey] as? String) ?? "bin"
                let tempURL = directory.appendingPathComponent("wlre-sim-\(UUID().uuidString).\(ext)")
                do { try data.write(to: tempURL, options: .atomic) } catch { return }
                guard let staged = WLREIncomingStager.shared.stageSynchronously(sourceURL: tempURL, envelopeData: envelopeData) else {
                    try? FileManager.default.removeItem(at: tempURL)
                    return
                }
                _ = envelope
                self.wlrePendingAdded()
                let handler = self.onWLREFile
                DispatchQueue.main.async {
                    if let handler {
                        handler(staged.fileURL, staged.journal) { self.wlrePendingFinished() }
                    } else {
                        self.wlrePendingFinished()
                    }
                }
                return
            }
            if metadata["wfk.file.kind"] != nil {
                let wfkTransferID = metadata[WSEConstants.transferIDKey] as? String ?? UUID().uuidString
                let name = metadata["wfk.file.name"] as? String ?? "incoming-\(wfkTransferID).bin"
                guard let staged = WFKIncomingFileStager.stage(data: data, transferID: wfkTransferID, fileName: name) else {
                    LWDiagnostics.shared.increment("receiveFileFailures")
                    return
                }
                let handler = self.onWFKFile
                let metadataBox = WSEUncheckedSendableBox(value: metadata)
                DispatchQueue.main.async { handler?(staged, metadataBox.value) }
                return
            }
            guard let record = WSEWatchIncomingBox.shared.acceptSimulated(data: data, metadata: metadata) else {
                LWDiagnostics.shared.increment("receiveFileFailures")
                return
            }
            let handler = self.onFile
            DispatchQueue.main.async { handler?(record) }
        }
        simLink.start()
    }
    #endif

    var hasContentPending: Bool {
        #if DEBUG && targetEnvironment(simulator)
        if simLink.pendingCount > 0 { return true }
        #endif
        lock.lock()
        let current = session
        lock.unlock()
        return current?.hasContentPending ?? false
    }

    /// True while a WLRE envelope or staged file is still being processed on
    /// the main actor. Background tasks never complete while this is true.
    var hasPendingWLRE: Bool {
        lock.lock()
        defer { lock.unlock() }
        return wlrePendingCount > 0
    }

    private func wlrePendingAdded() {
        lock.lock()
        wlrePendingCount += 1
        lock.unlock()
    }

    private func wlrePendingFinished() {
        lock.lock()
        wlrePendingCount = max(0, wlrePendingCount - 1)
        lock.unlock()
        notifyBackgroundCoordinator()
    }

    var pendingTransferCount: Int {
        #if DEBUG && targetEnvironment(simulator)
        return simLink.pendingCount
        #else
        lock.lock()
        let current = session
        lock.unlock()
        guard let current else { return 0 }
        return current.outstandingUserInfoTransfers.count + current.outstandingFileTransfers.count
        #endif
    }

    var facts: WSEWatchConnectionFacts {
        lock.lock()
        defer { lock.unlock() }
        return WSEWatchConnectionFacts(
            activation: storedActivation,
            isReachable: storedReachable,
            isCompanionInstalled: storedCompanionInstalled
        )
    }

    // MARK: Sending

    /// Queues a WSE envelope. WatchConnectivity collects it even when the
    /// iPhone app is in the background or the watch screen turns off.
    @discardableResult
    func sendDurable(_ envelope: WSEEnvelope) -> Bool {
        guard let dictionary = try? WSECodec.dictionary(for: envelope) else { return false }
        #if DEBUG && targetEnvironment(simulator)
        return simLink.send(dictionary: dictionary)
        #else
        return sendRawUserInfo(dictionary, fallbackEnvelope: envelope)
        #endif
    }

    /// Latest replaceable state. Never used as an event journal.
    @discardableResult
    func sendContext(_ envelope: LCWEnvelope) -> Bool {
        guard let dictionary = try? LCWCodec.dictionary(for: envelope) else { return false }
        #if DEBUG && targetEnvironment(simulator)
        return simLink.send(dictionary: dictionary)
        #else
        lock.lock()
        let current = session
        let state = storedActivation
        lock.unlock()
        guard let current, state == .activated || state == .inactive else {
            return sendRawUserInfo(dictionary)
        }
        do {
            try current.updateApplicationContext(dictionary)
            return true
        } catch {
            return sendRawUserInfo(dictionary)
        }
        #endif
    }

    @discardableResult
    func sendContext(_ envelope: WSEEnvelope) -> Bool {
        guard let dictionary = try? WSECodec.dictionary(for: envelope) else { return false }
        #if DEBUG && targetEnvironment(simulator)
        return simLink.send(dictionary: dictionary)
        #else
        lock.lock()
        let current = session
        let state = storedActivation
        lock.unlock()
        guard let current, state == .activated || state == .inactive else {
            return sendDurable(envelope)
        }
        do {
            try current.updateApplicationContext(dictionary)
            return true
        } catch {
            Self.logger.error("updateApplicationContext failed: \(error.localizedDescription, privacy: .public)")
            return sendDurable(envelope)
        }
        #endif
    }

    @discardableResult
    func sendRawUserInfo(_ dictionary: [String: Any], fallbackEnvelope: WSEEnvelope? = nil) -> Bool {
        #if DEBUG && targetEnvironment(simulator)
        return simLink.send(dictionary: dictionary)
        #else
        lock.lock()
        let current = session
        let state = storedActivation
        if let fallbackEnvelope, current == nil || (state != .activated && state != .inactive) {
            outbox.append(fallbackEnvelope)
            lock.unlock()
            return true
        }
        lock.unlock()
        guard let current, state == .activated || state == .inactive else {
            Self.logger.error("sendUserInfo skipped: session not active")
            return false
        }
        current.transferUserInfo(dictionary)
        return true
        #endif
    }

    /// Durable WatchConnectivity user-info delivery for a WLRE envelope
    /// (receipts, inventory, commit reports). Dictionaries are queued in an
    /// outbox while the session is not active and flushed after activation.
    /// `sendMessage` is never used for replication traffic.
    @discardableResult
    func sendWLREUserInfo(_ envelope: WLRETransportEnvelope) -> Bool {
        guard let dictionary = try? WLREEnvelopeCodec.userInfoDictionary(for: envelope) else { return false }
        #if DEBUG && targetEnvironment(simulator)
        return simLink.send(dictionary: dictionary)
        #else
        lock.lock()
        let current = session
        let state = storedActivation
        if current == nil || (state != .activated && state != .inactive) {
            if wlreOutbox.count < 512 { wlreOutbox.append(dictionary) }
            lock.unlock()
            return true
        }
        lock.unlock()
        current?.transferUserInfo(dictionary)
        return true
        #endif
    }

    /// Sends a legacy LCW payload now when the iPhone is reachable.
    @discardableResult
    func sendRawInteractive(_ dictionary: [String: Any]) -> Bool {
        #if DEBUG && targetEnvironment(simulator)
        return simLink.send(dictionary: dictionary)
        #else
        lock.lock()
        let current = session
        let state = storedActivation
        let reachable = storedReachable
        lock.unlock()
        guard let current, state == .activated, reachable else { return false }
        current.sendMessage(dictionary, replyHandler: nil, errorHandler: nil)
        return true
        #endif
    }

    /// Re-reads WCSession facts for the interface.
    func refreshStateForUI() {
        lock.lock()
        let current = session
        lock.unlock()
        guard let current else { return }
        let reachable = current.isReachable
        let installed = current.isCompanionAppInstalled
        lock.lock()
        storedReachable = reachable
        storedCompanionInstalled = installed
        let facts = WSEWatchConnectionFacts(activation: storedActivation, isReachable: reachable, isCompanionInstalled: installed)
        lock.unlock()
        onConnectionChange?(facts)
    }

    /// Immediate message when the iPhone is reachable. Falls back to nothing:
    /// callers that need delivery use `sendDurable`.
    private func interactiveContext() -> (WCSession?, WSEWatchActivationState, Bool) {
        lock.lock()
        defer { lock.unlock() }
        return (session, storedActivation, storedReachable)
    }

    private func notifyBackgroundCoordinator() {
        Task { @MainActor in
            WSEWatchBackgroundCoordinator.shared.sessionContentStateChanged()
        }
    }

    func sendInteractive(_ envelope: WSEEnvelope) async throws {
        let payload = try WSECodec.dictionary(for: envelope)
        #if DEBUG && targetEnvironment(simulator)
        if simLink.send(dictionary: payload) { return }
        throw WSEWatchSessionError.unreachable
        #else
        let (current, state, reachable) = interactiveContext()
        guard let current else { throw WSEWatchSessionError.notActivated }
        guard state == .activated || state == .inactive else { throw WSEWatchSessionError.notActivated }
        guard reachable else { throw WSEWatchSessionError.unreachable }
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            let box = WSEWatchReplyBox(continuation)
            current.sendMessage(
                payload,
                replyHandler: { _ in box.finish() },
                errorHandler: { error in box.finish(throwing: WSEWatchSessionError.sendFailed(error.localizedDescription)) }
            )
            DispatchQueue.global().asyncAfter(deadline: .now() + LCWProtocol.interactiveCommandLifetime) {
                box.finish(throwing: WSEWatchSessionError.timeout)
            }
        }
        #endif
    }

    // MARK: Receiving

    private func deliver(_ dictionary: [String: Any]) {
        if dictionary["wfk.envelope"] != nil {
            let handler = onWFKMessage
            let box = WSEUncheckedSendableBox(value: dictionary)
            DispatchQueue.main.async { handler?(box.value) }
            return
        }
        if WLREEnvelopeCodec.isWLREEnvelope(dictionary) {
            guard let envelope = try? WLREEnvelopeCodec.envelope(fromDictionary: dictionary) else {
                Self.logger.error("unreadable WLRE envelope")
                LWDiagnostics.shared.increment("malformedWLRE")
                notifyBackgroundCoordinator()
                return
            }
            wlrePendingAdded()
            let handler = onWLREEnvelope
            DispatchQueue.main.async {
                if let handler {
                    handler(envelope) { self.wlrePendingFinished() }
                } else {
                    self.wlrePendingFinished()
                }
            }
            return
        }
        if dictionary[WSEConstants.envelopeKey] != nil {
            guard let envelope = try? WSECodec.envelope(from: dictionary) else {
                Self.logger.error("unreadable WSE envelope")
                LWDiagnostics.shared.increment("malformedWSE")
                return
            }
            let handler = onWSEEnvelope
            DispatchQueue.main.async {
                handler?(envelope)
            }
            return
        }
        if dictionary[LCWProtocol.envelopeKey] != nil {
            guard let envelope = try? LCWCodec.envelope(from: dictionary) else {
                LWDiagnostics.shared.increment("malformedLCW")
                return
            }
            let handler = onLCWEnvelope
            DispatchQueue.main.async {
                handler?(envelope)
            }
        }
    }

    private func updateActivation(_ state: WSEWatchActivationState, reachable: Bool, companionInstalled: Bool) {
        lock.lock()
        storedActivation = state
        storedReachable = reachable
        storedCompanionInstalled = companionInstalled
        let pending = outbox
        outbox.removeAll()
        let pendingWLRE = wlreOutbox
        wlreOutbox.removeAll()
        let current = session
        lock.unlock()
        if state == .activated || state == .inactive, let current {
            for envelope in pending {
                if let dictionary = try? WSECodec.dictionary(for: envelope) {
                    current.transferUserInfo(dictionary)
                }
            }
            for dictionary in pendingWLRE {
                current.transferUserInfo(dictionary)
            }
        }
        let facts = WSEWatchConnectionFacts(activation: state, isReachable: reachable, isCompanionInstalled: companionInstalled)
        onConnectionChange?(facts)
    }

    private func updateReachability(_ reachable: Bool) {
        lock.lock()
        storedReachable = reachable
        let facts = WSEWatchConnectionFacts(activation: storedActivation, isReachable: reachable, isCompanionInstalled: storedCompanionInstalled)
        lock.unlock()
        onConnectionChange?(facts)
        notifyBackgroundCoordinator()
    }

    // MARK: WCSessionDelegate

    func session(_ session: WCSession, activationDidCompleteWith activationState: WCSessionActivationState, error: Error?) {
        let state: WSEWatchActivationState
        switch activationState {
        case .activated: state = .activated
        case .inactive: state = .inactive
        case .notActivated: state = .notActivated
        @unknown default: state = .notActivated
        }
        let reachable = activationState == .activated ? session.isReachable : false
        let installed = activationState == .activated ? session.isCompanionAppInstalled : true
        if let error {
            Self.logger.error("activation failed: \(error.localizedDescription, privacy: .public)")
            LWDiagnostics.shared.set("activationError", to: 1)
            updateActivation(state, reachable: reachable, companionInstalled: installed)
        } else {
            updateActivation(state, reachable: reachable, companionInstalled: installed)
        }
    }

    func sessionReachabilityDidChange(_ session: WCSession) {
        updateReachability(session.isReachable)
    }

    func sessionCompanionAppInstalledDidChange(_ session: WCSession) {
        lock.lock()
        storedCompanionInstalled = session.isCompanionAppInstalled
        let facts = WSEWatchConnectionFacts(activation: storedActivation, isReachable: storedReachable, isCompanionInstalled: storedCompanionInstalled)
        lock.unlock()
        onConnectionChange?(facts)
    }

    func session(_ session: WCSession, didReceiveMessage message: [String: Any]) {
        deliver(message)
    }

    func session(_ session: WCSession, didReceiveMessage message: [String: Any], replyHandler: @escaping ([String: Any]) -> Void) {
        deliver(message)
        replyHandler([:])
    }

    func session(_ session: WCSession, didReceiveMessageData messageData: Data) {
        deliverInlineSnapshot(messageData)
    }

    func session(_ session: WCSession, didReceiveMessageData messageData: Data, replyHandler: @escaping (Data) -> Void) {
        deliverInlineSnapshot(messageData)
        replyHandler(Data())
    }

    private func deliverInlineSnapshot(_ messageData: Data) {
        LWDiagnostics.shared.increment("messageData")
        guard let (manifest, compressedData) = try? WSEInlineSnapshot.unpack(messageData) else {
            LWDiagnostics.shared.increment("inlineSnapshotMalformed")
            let handler = onMalformedInlineSnapshot
            DispatchQueue.main.async {
                handler?()
            }
            return
        }
        let handler = onInlineSnapshot
        DispatchQueue.main.async {
            handler?(manifest, compressedData)
        }
    }

    func session(_ session: WCSession, didReceiveApplicationContext applicationContext: [String: Any]) {
        deliver(applicationContext)
    }

    func session(_ session: WCSession, didReceiveUserInfo userInfo: [String: Any] = [:]) {
        deliver(userInfo)
        notifyBackgroundCoordinator()
    }

    func session(_ session: WCSession, didReceive file: WCSessionFile) {
        // WLRE file: move the temporary URL into durable Application Support
        // staging and write its sidecar BEFORE this delegate callback returns.
        // No hashing or database work happens here.
        let metadata = file.metadata ?? [:]
        if WLREEnvelopeCodec.envelope(fromFileMetadata: metadata) != nil {
            guard let envelopeData = metadata[WLREConstants.envelopeKey] as? Data,
                  let staged = WLREIncomingStager.shared.stageSynchronously(sourceURL: file.fileURL, envelopeData: envelopeData) else {
                LWDiagnostics.shared.increment("receiveFileFailures")
                notifyBackgroundCoordinator()
                return
            }
            wlrePendingAdded()
            let handler = onWLREFile
            DispatchQueue.main.async {
                if let handler {
                    handler(staged.fileURL, staged.journal) { self.wlrePendingFinished() }
                } else {
                    self.wlrePendingFinished()
                }
            }
            notifyBackgroundCoordinator()
            return
        }
        if metadata["wfk.file.kind"] != nil {
            let wfkTransferID = metadata[WSEConstants.transferIDKey] as? String ?? UUID().uuidString
            let name = metadata["wfk.file.name"] as? String ?? "incoming-\(wfkTransferID).bin"
            guard let staged = WFKIncomingFileStager.stage(sourceURL: file.fileURL, transferID: wfkTransferID, fileName: name) else {
                LWDiagnostics.shared.increment("receiveFileFailures")
                notifyBackgroundCoordinator()
                return
            }
            let handler = onWFKFile
            let metadataBox = WSEUncheckedSendableBox(value: metadata)
            DispatchQueue.main.async { handler?(staged, metadataBox.value) }
            notifyBackgroundCoordinator()
            return
        }
        guard let record = WSEWatchIncomingBox.shared.accept(file) else {
            LWDiagnostics.shared.increment("receiveFileFailures")
            notifyBackgroundCoordinator()
            return
        }
        let handler = onFile
        DispatchQueue.main.async {
            handler?(record)
        }
        notifyBackgroundCoordinator()
    }

    func session(_ session: WCSession, didFinish fileTransfer: WCSessionFileTransfer, error: Error?) {
        if let error {
            Self.logger.error("outgoing file transfer failed: \(error.localizedDescription, privacy: .public)")
        }
        notifyBackgroundCoordinator()
    }

    func session(_ session: WCSession, didFinish userInfoTransfer: WCSessionUserInfoTransfer, error: Error?) {
        if let error {
            Self.logger.error("user info transfer finished with error: \(error.localizedDescription, privacy: .public)")
        }
        notifyBackgroundCoordinator()
    }
}

// MARK: - Background tasks

/// Coordinates watchOS background execution opportunities. Ordinary library
/// synchronization does not qualify for any public `WKExtendedRuntimeSession`
/// category, so the watch never starts one, never fakes a workout, never plays
/// silent audio and never pings the display. WatchConnectivity's system
/// transfer queue plus persisted, resumable processing is the mechanism.
@MainActor
final class WSEWatchBackgroundCoordinator {
    static let shared = WSEWatchBackgroundCoordinator()

    private var watchConnectivityTasks: [WKWatchConnectivityRefreshBackgroundTask] = []
    private var watchdogs: [ObjectIdentifier: Task<Void, Never>] = [:]
    private let maximumHold: TimeInterval = 22

    /// Set by the engine. True while an incoming file or message is being
    /// processed or persisted.
    var isEngineBusy: @MainActor () -> Bool = { false }

    func handle(_ tasks: Set<WKRefreshBackgroundTask>) {
        var sawOther = false
        for task in tasks {
            if let refresh = task as? WKWatchConnectivityRefreshBackgroundTask {
                activateSessionForBackground()
                watchConnectivityTasks.append(refresh)
                startWatchdog(for: refresh)
                LWDiagnostics.shared.increment("wcBackgroundTasks")
            } else if let refresh = task as? WKApplicationRefreshBackgroundTask {
                // WatchOS granted a background refresh: catch up the sync state.
                Task { @MainActor in
                    LWBackgroundRefresh.runSyncCheck()
                    refresh.setTaskCompletedWithSnapshot(true)
                }
                LWDiagnostics.shared.increment("appRefreshTasks")
            } else {
                task.setTaskCompletedWithSnapshot(false)
                sawOther = true
            }
        }
        if sawOther || !watchConnectivityTasks.isEmpty {
            sessionContentStateChanged()
        }
    }

    private func activateSessionForBackground() {
        WSEWatchSessionManager.shared.configure(incomingDirectory: WSEWatchStore().incomingURL)
        WSEWatchSessionManager.shared.activate()
    }

    private func startWatchdog(for task: WKWatchConnectivityRefreshBackgroundTask) {
        let key = ObjectIdentifier(task)
        watchdogs[key]?.cancel()
        watchdogs[key] = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64((self?.maximumHold ?? 22) * 1_000_000_000))
            guard let self, !Task.isCancelled else { return }
            await MainActor.run {
                self.complete(task)
            }
        }
    }

    /// Called after each message/file and when WCSession content state changes.
    func sessionContentStateChanged() {
        Task { @MainActor in
            self.completeReadyTasks()
        }
    }

    func engineBusyStateChanged() {
        completeReadyTasks()
    }

    private func completeReadyTasks() {
        guard !watchConnectivityTasks.isEmpty else { return }
        // Never complete before the delegate has drained all incoming content,
        // WLRE processing has finished and the engine saved its checkpoint.
        guard !WSEWatchSessionManager.shared.hasContentPending,
              !WSEWatchSessionManager.shared.hasPendingWLRE,
              !isEngineBusy() else { return }
        for task in watchConnectivityTasks {
            complete(task)
        }
    }

    private func complete(_ task: WKWatchConnectivityRefreshBackgroundTask) {
        guard watchConnectivityTasks.contains(where: { $0 === task }) else { return }
        watchConnectivityTasks.removeAll { $0 === task }
        let key = ObjectIdentifier(task)
        watchdogs[key]?.cancel()
        watchdogs.removeValue(forKey: key)
        task.setTaskCompletedWithSnapshot(false)
        LWDiagnostics.shared.increment("wcBackgroundCompleted")
    }
}

/// App delegate for WatchConnectivity refresh tasks. The SwiftUI app installs
/// it with `@WKApplicationDelegateAdaptor`.
final class WatchAppDelegate: NSObject, WKApplicationDelegate {
    func handle(_ backgroundTasks: Set<WKRefreshBackgroundTask>) {
        let tasks = backgroundTasks
        Task { @MainActor in
            // Ensure the engine is wired before WatchConnectivity delivers the
            // pending content for this background task.
            LWAppCoordinator.shared.start()
            WSEWatchBackgroundCoordinator.shared.handle(tasks)
        }
    }
}

// MARK: - Power and thermal awareness

struct WSEWatchResourceState: Sendable, Equatable {
    var isLowPowerMode = false
    var thermalState: String = "nominal"
    var availableStorageBytes: Int64 = 0

    var allowsOptionalArtwork: Bool {
        !isLowPowerMode && thermalState != "serious" && thermalState != "critical"
    }
}

enum WSEWatchResourceMonitor {
    static func read() -> WSEWatchResourceState {
        var state = WSEWatchResourceState()
        state.isLowPowerMode = ProcessInfo.processInfo.isLowPowerModeEnabled
        switch ProcessInfo.processInfo.thermalState {
        case .nominal: state.thermalState = "nominal"
        case .fair: state.thermalState = "fair"
        case .serious: state.thermalState = "serious"
        case .critical: state.thermalState = "critical"
        @unknown default: state.thermalState = "unknown"
        }
        state.availableStorageBytes = LWCapabilitiesDetector.availableStorage()
        return state
    }
}
