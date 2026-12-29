import Foundation
import Observation
import OSLog
import WatchConnectivity

enum WSESessionActivation: String, Sendable {
    case unknown
    case unsupported
    case notActivated
    case inactive
    case active
}

enum WSETransportError: LocalizedError, Equatable {
    case sessionUnsupported
    case notActivated
    case notReachable
    case timeout
    case rejected(String)
    case sendFailed(String)

    var errorDescription: String? {
        switch self {
        case .sessionUnsupported: return "WatchConnectivity is not available on this device."
        case .notActivated: return "The watch connection is not active yet."
        case .notReachable: return "The Apple Watch is not reachable right now."
        case .timeout: return "The Apple Watch did not answer in time."
        case .rejected(let message): return message
        case .sendFailed(let message): return message
        }
    }
}

/// Resumes one continuation exactly once even when a watchdog fires.
private final class WSEOnceResumer: @unchecked Sendable {
    private let lock = NSLock()
    private var done = false
    private let continuation: CheckedContinuation<Void, Error>

    init(_ continuation: CheckedContinuation<Void, Error>) {
        self.continuation = continuation
    }

    func resume(_ result: Result<Void, Error>) {
        lock.lock()
        guard !done else { lock.unlock(); return }
        done = true
        lock.unlock()
        continuation.resume(with: result)
    }
}

/// Fixed directory used by the nonisolated file-receive callback. The file must
/// be moved into app-controlled storage before the delegate method returns.
private final class WSEIncomingBox: @unchecked Sendable {
    static let shared = WSEIncomingBox()
    private let lock = NSLock()
    private var directory: URL?

    func setDirectory(_ url: URL) {
        lock.lock()
        directory = url
        lock.unlock()
    }

    #if DEBUG && targetEnvironment(simulator)
    /// Stores a file delivered by the DEBUG simulator-only link (no temporary
    /// WatchConnectivity file exists on the simulator).
    func saveSimulated(data: Data, transferID: String) -> URL? {
        lock.lock()
        let directory = self.directory
        lock.unlock()
        guard let directory else { return nil }
        let safe = transferID.filter { $0.isLetter || $0.isNumber || $0 == "-" || $0 == "_" }
        let name = safe.isEmpty ? UUID().uuidString : safe + "-" + UUID().uuidString.prefix(8)
        let target = directory.appendingPathComponent(name + ".bin")
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try data.write(to: target, options: .atomic)
            return target
        } catch {
            return nil
        }
    }
    #endif

    func moveIn(_ fileURL: URL, transferID: String) -> URL? {
        lock.lock()
        let directory = self.directory
        lock.unlock()
        guard let directory else { return nil }
        let safe = transferID.filter { $0.isLetter || $0.isNumber || $0 == "-" || $0 == "_" }
        let name = safe.isEmpty ? UUID().uuidString : safe + "-" + UUID().uuidString.prefix(8)
        let target = directory.appendingPathComponent(name + "." + (fileURL.pathExtension.isEmpty ? "bin" : fileURL.pathExtension))
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try? FileManager.default.removeItem(at: target)
            do {
                try FileManager.default.moveItem(at: fileURL, to: target)
            } catch {
                try FileManager.default.copyItem(at: fileURL, to: target)
            }
            return target
        } catch {
            return nil
        }
    }
}

/// The ONE WCSession delegate on the iPhone. Every WSE envelope, legacy LCW
/// envelope (playback/authorization/artwork) and file passes through here.
/// Higher layers receive decoded envelopes on the main actor.
@MainActor
@Observable
final class WSESessionManager: NSObject, WCSessionDelegate {
    static let shared = WSESessionManager()

    private(set) var activation: WSESessionActivation = .unknown
    private(set) var isWatchPaired = false
    private(set) var isWatchAppInstalled = false
    private(set) var isReachable = false
    private(set) var lastError: String?
    private(set) var messageCount = 0
    private(set) var fileTransferCount = 0
    private(set) var lastSentAt: Date?
    private(set) var lastReceivedAt: Date?

    @ObservationIgnored private var session: WCSession?
    @ObservationIgnored private var hasActivated = false
    #if DEBUG && targetEnvironment(simulator)
    /// DEBUG simulator-only localhost transport. Never compiled for device.
    @ObservationIgnored private let simLink = WSESimulatorLink(role: .phone)
    #endif
    @ObservationIgnored private var wseHandler: (@MainActor (WSEEnvelope) -> Void)?
    @ObservationIgnored private var lcwHandler: (@MainActor (LCWEnvelope) -> Void)?
    @ObservationIgnored private var incomingFileHandler: (@MainActor (URL) -> Void)?
    @ObservationIgnored private var outgoingTransferIDs: [URL: String] = [:]
    @ObservationIgnored private let logger = Logger(subsystem: "com.opentune.ios", category: "watch.session")

    override private init() {
        super.init()
    }

    var canInteract: Bool { activation == .active && isReachable }

    var connectionSummary: String {
        switch activation {
        case .unsupported: return "WatchConnectivity unavailable"
        case .unknown: return "Checking connection"
        case .notActivated: return "Not connected"
        case .inactive: return "Connection paused"
        case .active:
            if !isWatchPaired { return "No Apple Watch paired" }
            return isReachable ? "Apple Watch reachable" : "Apple Watch not reachable"
        }
    }

    func setHandlers(
        wse: @escaping @MainActor (WSEEnvelope) -> Void,
        lcw: @escaping @MainActor (LCWEnvelope) -> Void,
        incomingFile: @escaping @MainActor (URL) -> Void
    ) {
        self.wseHandler = wse
        self.lcwHandler = lcw
        self.incomingFileHandler = incomingFile
    }

    func configureIncomingDirectory(_ url: URL) {
        WSEIncomingBox.shared.setDirectory(url)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    }

    func activateIfNeeded() {
        #if DEBUG && targetEnvironment(simulator)
        // Apple WatchConnectivity is never paired inside the simulator, so the
        // DEBUG build carries the same envelopes over a localhost link.
        activateSimulatorLink()
        return
        #endif
        guard !hasActivated else {
            refreshState()
            return
        }
        guard WCSession.isSupported() else {
            activation = .unsupported
            return
        }
        hasActivated = true
        let session = WCSession.default
        self.session = session
        session.delegate = self
        session.activate()
    }

    #if DEBUG && targetEnvironment(simulator)
    private func activateSimulatorLink() {
        guard !hasActivated else { return }
        hasActivated = true
        activation = .active
        isWatchPaired = true
        isWatchAppInstalled = true
        simLink.onReachability = { [weak self] connected in
            Task { @MainActor in
                self?.isReachable = connected
                self?.activation = .active
                NotificationCenter.default.post(name: .wseSessionStateChanged, object: nil)
            }
        }
        simLink.onDictionary = { [weak self] dictionary in
            self?.receive(dictionary)
        }
        simLink.onFile = { [weak self] data, metadata in
            let transferID = metadata[WSEConstants.transferIDKey] as? String ?? UUID().uuidString
            guard let moved = WSEIncomingBox.shared.saveSimulated(data: data, transferID: transferID) else {
                return
            }
            Task { @MainActor in
                self?.fileTransferCount += 1
                self?.lastReceivedAt = Date()
                self?.incomingFileHandler?(moved)
            }
        }
        simLink.start()
    }
    #endif

    func refreshState() {
        guard let session else { return }
        isWatchPaired = session.isPaired
        isWatchAppInstalled = session.isWatchAppInstalled
        isReachable = session.isReachable
        switch session.activationState {
        case .activated: activation = .active
        case .inactive: activation = .inactive
        case .notActivated: activation = .notActivated
        @unknown default: activation = .unknown
        }
        NotificationCenter.default.post(name: .wseSessionStateChanged, object: nil)
    }

    // MARK: Transports

    /// Immediate request/response. Only used when the watch is reachable;
    /// everything durable must use queued transports.
    func sendInteractive(_ envelope: WSEEnvelope, timeout: TimeInterval = 10) async throws {
        let dictionary = try WSECodec.dictionary(for: envelope)
        #if DEBUG && targetEnvironment(simulator)
        lastSentAt = Date()
        if simLink.send(dictionary: dictionary) { return }
        throw WSETransportError.notReachable
        #else
        guard let session else { throw WSETransportError.notActivated }
        guard session.activationState == .activated else { throw WSETransportError.notActivated }
        guard session.isReachable else { throw WSETransportError.notReachable }
        lastSentAt = Date()
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            let resumer = WSEOnceResumer(continuation)
            session.sendMessage(
                dictionary,
                replyHandler: Self.interactiveReplyHandler(resumer),
                errorHandler: Self.interactiveErrorHandler(resumer)
            )
            Task {
                try? await Task.sleep(for: .seconds(timeout))
                resumer.resume(.failure(WSETransportError.timeout))
            }
        }
        #endif
    }

    /// Immediate binary payload when the watch is reachable. Used by the
    /// inline snapshot fast path; anything durable must use queued transports.
    func sendMessageDataInteractive(_ data: Data, timeout: TimeInterval = 15) async throws {
        #if DEBUG && targetEnvironment(simulator)
        lastSentAt = Date()
        if simLink.send(data: data) { return }
        throw WSETransportError.notReachable
        #else
        guard let session else { throw WSETransportError.notActivated }
        guard session.activationState == .activated else { throw WSETransportError.notActivated }
        guard session.isReachable else { throw WSETransportError.notReachable }
        lastSentAt = Date()
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            let resumer = WSEOnceResumer(continuation)
            session.sendMessageData(
                data,
                replyHandler: Self.interactiveDataReplyHandler(resumer),
                errorHandler: Self.interactiveErrorHandler(resumer)
            )
            Task {
                try? await Task.sleep(for: .seconds(timeout))
                resumer.resume(.failure(WSETransportError.timeout))
            }
        }
        #endif
    }

    // WatchConnectivity calls reply and error handlers on a background queue.
    // These factories are nonisolated so Swift 6 does not infer @MainActor
    // isolation for the closures and trap when WatchConnectivity invokes them.
    nonisolated private static func interactiveReplyHandler(_ resumer: WSEOnceResumer) -> @Sendable ([String: Any]) -> Void {
        { reply in
            if let replyData = reply[WSEConstants.envelopeKey] as? Data,
               let replyEnvelope = try? WSECodec.decode(WSEEnvelope.self, from: replyData),
               let reason = replyEnvelope.rejectReason {
                let failure = WSETransportError.rejected(reason)
                Task { @MainActor in resumer.resume(.failure(failure)) }
                return
            }
            Task { @MainActor in resumer.resume(.success(())) }
        }
    }

    nonisolated private static func interactiveDataReplyHandler(_ resumer: WSEOnceResumer) -> @Sendable (Data) -> Void {
        { _ in
            Task { @MainActor in resumer.resume(.success(())) }
        }
    }

    nonisolated private static func interactiveErrorHandler(_ resumer: WSEOnceResumer) -> @Sendable (Error) -> Void {
        { error in
            let failure = WSETransportError.sendFailed(error.localizedDescription)
            Task { @MainActor in resumer.resume(.failure(failure)) }
        }
    }

    /// Durable queued message. Delivered by the system later when needed.
    func sendUserInfo(_ envelope: WSEEnvelope) throws {
        let dictionary = try WSECodec.dictionary(for: envelope)
        #if DEBUG && targetEnvironment(simulator)
        lastSentAt = Date()
        if simLink.send(dictionary: dictionary) { return }
        throw WSETransportError.notActivated
        #else
        guard let session else { throw WSETransportError.notActivated }
        guard session.activationState == .activated else { throw WSETransportError.notActivated }
        session.transferUserInfo(dictionary)
        lastSentAt = Date()
        #endif
    }

    /// Latest replaceable state. Never used as an event queue.
    func updateApplicationContext(_ envelope: WSEEnvelope) throws {
        let dictionary = try WSECodec.dictionary(for: envelope)
        #if DEBUG && targetEnvironment(simulator)
        lastSentAt = Date()
        if simLink.send(dictionary: dictionary) { return }
        throw WSETransportError.notActivated
        #else
        guard let session else { throw WSETransportError.notActivated }
        guard session.activationState == .activated else { throw WSETransportError.notActivated }
        try session.updateApplicationContext(dictionary)
        lastSentAt = Date()
        #endif
    }

    /// Raw legacy LCW user info for compatibility messages.
    func sendRawUserInfo(_ dictionary: [String: Any]) throws {
        #if DEBUG && targetEnvironment(simulator)
        lastSentAt = Date()
        if simLink.send(dictionary: dictionary) { return }
        throw WSETransportError.notActivated
        #else
        guard let session else { throw WSETransportError.notActivated }
        guard session.activationState == .activated else { throw WSETransportError.notActivated }
        session.transferUserInfo(dictionary)
        lastSentAt = Date()
        #endif
    }

    /// Queues a file. Returns false when an identical transfer is already
    /// outstanding so the same work is never scheduled twice.
    @discardableResult
    func transferFile(at url: URL, metadata: [String: Any]) -> Bool {
        #if DEBUG && targetEnvironment(simulator)
        guard let data = try? Data(contentsOf: url) else { return false }
        var merged = metadata
        merged["wse.protocolVersion"] = WSEConstants.protocolVersion
        lastSentAt = Date()
        return simLink.sendFile(data: data, metadata: merged)
        #else
        guard let session, session.activationState == .activated else { return false }
        let transferID = metadata[WSEConstants.transferIDKey] as? String
        if let transferID {
            for existing in session.outstandingFileTransfers {
                if let existingID = existing.file.metadata?[WSEConstants.transferIDKey] as? String, existingID == transferID {
                    outgoingTransferIDs[existing.file.fileURL] = transferID
                    return false
                }
            }
        }
        var merged = metadata
        merged["wse.protocolVersion"] = WSEConstants.protocolVersion
        let transfer = session.transferFile(url, metadata: merged)
        if let transferID {
            outgoingTransferIDs[url] = transferID
            outgoingTransferIDs[transfer.file.fileURL] = transferID
        }
        lastSentAt = Date()
        logger.debug("queued file transfer kind=\(String(describing: metadata[WSEConstants.fileKindKey]), privacy: .public)")
        return true
        #endif
    }

    /// Transfer ids currently queued or in flight with the system.
    var outstandingTransferIDs: Set<String> {
        #if DEBUG && targetEnvironment(simulator)
        // The simulator link delivers files immediately; nothing stays queued.
        return []
        #else
        var ids = Set<String>()
        for transfer in session?.outstandingFileTransfers ?? [] {
            if let id = transfer.file.metadata?[WSEConstants.transferIDKey] as? String {
                ids.insert(id)
            }
        }
        return ids
        #endif
    }

    /// Cancels queued file transfers selected by `shouldCancel`, which sees the
    /// transfer's WSE transferID and file kind (nil when the metadata lacks
    /// them). WCSession delivers files strictly in queue order, so stale
    /// transfers — thousands of old audio files, for example — can hold a small
    /// snapshot hostage forever. Returns the cancelled transferIDs so the
    /// caller can reconcile its own queue state.
    @discardableResult
    func cancelFileTransfers(where shouldCancel: (_ transferID: String?, _ kind: String?) -> Bool) -> Set<String> {
        #if DEBUG && targetEnvironment(simulator)
        return []
        #else
        guard let session else { return [] }
        var cancelled = Set<String>()
        for transfer in session.outstandingFileTransfers {
            let metadata = transfer.file.metadata ?? [:]
            let transferID = metadata[WSEConstants.transferIDKey] as? String
            let kind = metadata[WSEConstants.fileKindKey] as? String
            guard shouldCancel(transferID, kind) else { continue }
            transfer.cancel()
            if let transferID { cancelled.insert(transferID) }
        }
        return cancelled
        #endif
    }

    var outstandingTransferCount: Int {
        #if DEBUG && targetEnvironment(simulator)
        return simLink.pendingCount
        #else
        guard let session else { return 0 }
        return session.outstandingFileTransfers.count + session.outstandingUserInfoTransfers.count
        #endif
    }

    // MARK: Receive

    private func handleWSE(_ envelope: WSEEnvelope) {
        messageCount += 1
        lastReceivedAt = Date()
        wseHandler?(envelope)
    }

    private func handleLCW(_ envelope: LCWEnvelope) {
        lastReceivedAt = Date()
        lcwHandler?(envelope)
    }

    private func rejectWSE(_ envelope: WSEEnvelope, reason: String) {
        let reply = WSEEnvelope(
            type: envelope.type,
            originDeviceID: WSEKeychain.installationID,
            destinationDeviceID: envelope.originDeviceID,
            accountScope: envelope.accountScope,
            correlationID: envelope.messageID,
            rejectReason: reason
        )
        try? sendUserInfo(reply)
    }

    // MARK: WCSessionDelegate (nonisolated)

    nonisolated func session(_ session: WCSession, activationDidCompleteWith activationState: WCSessionActivationState, error: Error?) {
        Task { @MainActor in
            self.lastError = error?.localizedDescription
            self.refreshState()
            if let error {
                self.logger.error("activation error: \(error.localizedDescription, privacy: .public)")
            }
        }
    }

    nonisolated func sessionDidBecomeInactive(_ session: WCSession) {
        Task { @MainActor in self.refreshState() }
    }

    nonisolated func sessionDidDeactivate(_ session: WCSession) {
        // Another watch became active: the session must be activated again.
        session.activate()
        Task { @MainActor in
            self.refreshState()
            self.hasActivated = true
        }
    }

    nonisolated func sessionReachabilityDidChange(_ session: WCSession) {
        Task { @MainActor in self.refreshState() }
    }

    nonisolated func sessionWatchStateDidChange(_ session: WCSession) {
        Task { @MainActor in self.refreshState() }
    }

    nonisolated func session(_ session: WCSession, didReceiveMessage message: [String: Any], replyHandler: @escaping ([String: Any]) -> Void) {
        replyHandler([:])
        receive(message)
    }

    nonisolated func session(_ session: WCSession, didReceiveMessage message: [String: Any]) {
        receive(message)
    }

    nonisolated func session(_ session: WCSession, didReceiveUserInfo userInfo: [String: Any] = [:]) {
        receive(userInfo)
    }

    nonisolated func session(_ session: WCSession, didReceiveApplicationContext applicationContext: [String: Any]) {
        receive(applicationContext)
    }

    private nonisolated func receive(_ dictionary: [String: Any]) {
        if dictionary[WSEConstants.envelopeKey] != nil {
            guard let envelope = try? WSECodec.envelope(from: dictionary) else {
                Task { @MainActor in self.logger.error("unreadable WSE envelope") }
                return
            }
            Task { @MainActor in self.handleWSE(envelope) }
            return
        }
        if dictionary[LCWProtocol.envelopeKey] != nil {
            guard let envelope = try? LCWCodec.envelope(from: dictionary) else { return }
            Task { @MainActor in self.handleLCW(envelope) }
        }
    }

    nonisolated func session(_ session: WCSession, didReceive file: WCSessionFile) {
        let metadata = file.metadata ?? [:]
        let transferID = metadata[WSEConstants.transferIDKey] as? String ?? UUID().uuidString
        // Move immediately; the system removes the temporary file after return.
        guard let moved = WSEIncomingBox.shared.moveIn(file.fileURL, transferID: transferID) else {
            Task { @MainActor in
                self.lastError = "Received file could not be saved."
                self.logger.error("failed to move incoming file")
            }
            return
        }
        Task { @MainActor in
            self.fileTransferCount += 1
            self.lastReceivedAt = Date()
            self.incomingFileHandler?(moved)
        }
    }

    nonisolated func session(_ session: WCSession, didFinish fileTransfer: WCSessionFileTransfer, error: Error?) {
        let transferID = fileTransfer.file.metadata?[WSEConstants.transferIDKey] as? String
        Task { @MainActor in
            self.lastSentAt = Date()
            if let transferID {
                self.outgoingTransferIDs = self.outgoingTransferIDs.filter { $0.value != transferID }
            }
            if let error {
                self.lastError = error.localizedDescription
                self.logger.error("file transfer finished with error: \(error.localizedDescription, privacy: .public)")
                NotificationCenter.default.post(
                    name: .wseFileTransferFailed,
                    object: nil,
                    userInfo: ["transferID": transferID ?? "", "error": error.localizedDescription]
                )
            }
        }
    }
}

extension Notification.Name {
    static let wseFileTransferFailed = Notification.Name("com.opentune.ios.wse.fileTransferFailed")
    static let wseSessionStateChanged = Notification.Name("com.opentune.ios.wse.sessionStateChanged")
}
