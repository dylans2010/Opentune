import Foundation
import Observation
import OSLog
import WatchConnectivity

/// Payload bodies that both apps must agree on. Fields are named once here; the
/// watch app mirrors these shapes in its own `LW...Body` types.
struct LCWPairingConfirmationBody: Codable, Sendable, Equatable {
    var sessionID: String
    var confirmationCode: String
    var installationID: String
    var accountScope: String?
}

struct LCWAuthorizationGrant: Codable, Sendable, Equatable {
    var id: String
    var watchInstallationID: String
    var accountScope: String
    var scopes: [String]
    var issuedAt: Date
    var expiresAt: Date
}

struct LCWDeviceRegistrationBody: Codable, Sendable, Equatable {
    var installationID: String
    var accountScope: String
    var registeredAt: Date
    var grantID: String
    var preferences: LCWSyncPreferences?
}

struct LCWSyncRequestBody: Codable, Sendable, Equatable {
    var manifestRevision: Int64
    var requestedAt: Date
    var fullResync: Bool
}

struct LCWTransferResultBody: Codable, Sendable, Equatable {
    var contentID: String
    var kind: LCWAssetKind
    var state: LCWTransferState
    var bytes: Int64
    var checksum: String?
    var errorMessage: String?
}

struct LCWDeviceRemovalBody: Codable, Sendable, Equatable {
    var installationID: String
    var removeLocalData: Bool
    var revokedGrantID: String?
}

enum LCWTransportError: LocalizedError {
    case sessionUnsupported
    case notActivated
    case notReachable
    case invalidEnvelope
    case rejected(LCWRejectReason)
    case timeout
    case transferFailed(String)

    var errorDescription: String? {
        switch self {
        case .sessionUnsupported: return "WatchConnectivity is not supported on this device."
        case .notActivated: return "The watch connection is not active yet."
        case .notReachable: return "The Apple Watch is not reachable right now."
        case .invalidEnvelope: return "The message could not be prepared."
        case .rejected(let reason): return "The Apple Watch refused the request (\(reason.rawValue))."
        case .timeout: return "The Apple Watch did not answer in time."
        case .transferFailed(let message): return message
        }
    }
}

/// Resumes one checked continuation exactly once, even when a watchdog fires.
private final class LCWOnceResumer: @unchecked Sendable {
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

/// The one WCSession delegate on iOS. Every Apple Watch message and file passes
/// through here; higher layers register an envelope handler.
@MainActor
@Observable
final class LCWConnectivityManager: NSObject, WCSessionDelegate {
    static let shared = LCWConnectivityManager()

    enum Activation: String, Sendable {
        case unknown
        case unsupported
        case notActivated
        case inactive
        case active
    }

    private(set) var activation: Activation = .unknown
    private(set) var isWatchAppInstalled = false
    private(set) var isWatchPaired = false
    private(set) var isReachable = false
    private(set) var lastError: String?
    private(set) var lastReceivedSummary: String?
    private(set) var lastSentAt: Date?
    private(set) var lastReceivedAt: Date?
    private(set) var messageCount = 0
    private(set) var fileTransferCount = 0

    @ObservationIgnored private var session: WCSession?
    @ObservationIgnored private var replayGuard = LCWReplayGuard()
    @ObservationIgnored private var revisionGate = LCWRevisionGate()
    @ObservationIgnored private var hasActivated = false
    @ObservationIgnored private var handler: (@MainActor (LCWEnvelope) -> Void)?
    @ObservationIgnored private let logger = Logger(subsystem: "com.opentune.ios", category: "watch.connectivity")
    @ObservationIgnored private var accountScope: String?
    @ObservationIgnored private var knownInstallations: Set<String> = []
    @ObservationIgnored var localInstallationID: String

    override init() {
        localInstallationID = LCWConnectionStateStore.shared.deviceInstallationID
        super.init()
    }

    var canInteract: Bool { activation == .active && isReachable }

    var connectionSummary: String {
        switch activation {
        case .unsupported: return "WatchConnectivity is unavailable"
        case .unknown: return "Checking connection"
        case .notActivated: return "Not connected"
        case .inactive: return "Connection paused"
        case .active:
            if !isWatchPaired { return "No Apple Watch paired" }
            return isReachable ? "Apple Watch reachable" : "Apple Watch not reachable"
        }
    }

    func setSecurityScope(accountScope: String?, knownInstallations: Set<String>) {
        self.accountScope = accountScope
        self.knownInstallations = knownInstallations
    }

    func setHandler(_ handler: @escaping @MainActor (LCWEnvelope) -> Void) {
        self.handler = handler
    }

    func activateIfNeeded() {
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

    /// Re-reads the states WCSession exposes. Called from the UI and on events.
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
        logger.debug("watch state reachable=\(self.isReachable, privacy: .public) paired=\(self.isWatchPaired, privacy: .public) installed=\(self.isWatchAppInstalled, privacy: .public)")
    }

    // MARK: Transport

    /// Interactive request/response. Refuses when the watch is unreachable so
    /// the caller can show a real recovery option instead of waiting.
    func sendInteractive(_ envelope: LCWEnvelope, timeout: TimeInterval = 10) async throws {
        guard let session else { throw LCWTransportError.notActivated }
        guard session.activationState == .activated else { throw LCWTransportError.notActivated }
        guard session.isReachable else { throw LCWTransportError.notReachable }
        let dictionary = try LCWCodec.dictionary(for: envelope)
        lastSentAt = Date()
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            let resumer = LCWOnceResumer(continuation)
            session.sendMessage(dictionary, replyHandler: { reply in
                if let replyData = reply[LCWProtocol.envelopeKey] as? Data,
                   let replyEnvelope = try? LCWCodec.decode(LCWEnvelope.self, from: replyData),
                   let reason = replyEnvelope.rejectReason {
                    resumer.resume(.failure(LCWTransportError.rejected(reason)))
                    return
                }
                resumer.resume(.success(()))
            }, errorHandler: { error in
                resumer.resume(.failure(error))
            })
            Task {
                try? await Task.sleep(for: .seconds(timeout))
                resumer.resume(.failure(LCWTransportError.timeout))
            }
        }
    }

    /// Latest-state snapshot. Replaces the previous context; it is never used as
    /// an event queue.
    func updateContext(_ envelope: LCWEnvelope) throws {
        guard let session else { throw LCWTransportError.notActivated }
        let dictionary = try LCWCodec.dictionary(for: envelope)
        try session.updateApplicationContext(dictionary)
        lastSentAt = Date()
    }

    /// Durable queued message for when the watch is not reachable.
    func sendUserInfo(_ envelope: LCWEnvelope) throws {
        guard let session else { throw LCWTransportError.notActivated }
        let dictionary = try LCWCodec.dictionary(for: envelope)
        session.transferUserInfo(dictionary)
        lastSentAt = Date()
    }

    /// Sends now when reachable, queues otherwise.
    func send(_ envelope: LCWEnvelope) {
        do {
            try sendUserInfo(envelope)
        } catch {
            lastError = error.localizedDescription
        }
    }

    /// Straight to the watch when it is reachable, without waiting for a reply.
    /// The library travels in parts, and a queued transfer per part would make
    /// the first songs wait. Falls back to the durable queue.
    func sendFast(_ envelope: LCWEnvelope) {
        guard let session,
              session.activationState == .activated,
              session.isReachable,
              let dictionary = try? LCWCodec.dictionary(for: envelope) else {
            send(envelope)
            return
        }
        session.sendMessage(dictionary, replyHandler: nil, errorHandler: nil)
        lastSentAt = Date()
    }

    @discardableResult
    func transferFile(at url: URL, metadata: [String: Any] = [:]) -> WCSessionFileTransfer? {
        guard let session else { return nil }
        var merged = metadata
        merged["lcw.version"] = LCWProtocol.currentVersion
        let transfer = session.transferFile(url, metadata: merged)
        fileTransferCount += 1
        lastSentAt = Date()
        return transfer
    }

    var outstandingTransfers: [WCSessionFileTransfer] {
        session?.outstandingFileTransfers ?? []
    }

    // MARK: Receive

    private func handle(envelope: LCWEnvelope) {
        guard let context = validationContext() as LCWValidationContext? else { return }
        do {
            try envelope.validate(context)
        } catch {
            logger.error("rejected envelope \(envelope.type.rawValue, privacy: .public): \(String(describing: error), privacy: .public)")
            sendRejection(for: envelope, reason: rejectReason(for: error))
            return
        }
        guard replayGuard.accept(envelope.messageID) else { return }
        if let topic = revisionTopic(for: envelope.type), !revisionGate.accept(topic: topic, revision: envelope.revision) {
            return
        }
        messageCount += 1
        lastReceivedAt = Date()
        lastReceivedSummary = envelope.type.rawValue
        handler?(envelope)
    }

    private func validationContext() -> LCWValidationContext {
        LCWValidationContext(
            accountScope: accountScope,
            knownInstallations: knownInstallations,
            localInstallationID: localInstallationID
        )
    }

    private func revisionTopic(for type: LCWMessageType) -> String? {
        switch type {
        case .playbackSnapshot: return "playback"
        case .queueSnapshot: return "queue"
        case .librarySnapshot: return "library"
        case .transferManifest: return "manifest"
        case .storageReport: return "storage"
        case .capabilityReport: return "capabilities"
        default: return nil
        }
    }

    private func rejectReason(for error: Error) -> LCWRejectReason {
        if let validation = error as? LCWValidationError {
            switch validation {
            case .unsupportedProtocolVersion: return .unsupportedProtocolVersion
            case .expired: return .expired
            case .accountMismatch: return .accountMismatch
            case .unknownOrigin, .unexpectedDestination: return .unknownInstallation
            case .payloadTooLarge, .malformedPayload: return .malformedPayload
            }
        }
        return .malformedPayload
    }

    private func sendRejection(for envelope: LCWEnvelope, reason: LCWRejectReason) {
        let reply = LCWEnvelope(
            type: envelope.type,
            originInstallationID: localInstallationID,
            destinationInstallationID: envelope.originInstallationID,
            accountScope: accountScope,
            correlationID: envelope.messageID,
            rejectReason: reason
        )
        send(reply)
    }

    // MARK: WCSessionDelegate (not main-actor isolated)

    nonisolated func session(_ session: WCSession, activationDidCompleteWith activationState: WCSessionActivationState, error: Error?) {
        Task { @MainActor in
            self.lastError = error?.localizedDescription
            self.refreshState()
        }
    }

    nonisolated func sessionDidBecomeInactive(_ session: WCSession) {
        Task { @MainActor in self.refreshState() }
    }

    nonisolated func sessionDidDeactivate(_ session: WCSession) {
        // A new watch became active — the session must be activated again.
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
        guard let envelope = try? LCWCodec.envelope(from: message) else {
            replyHandler([:])
            return
        }
        replyHandler([:])
        Task { @MainActor in
            self.handle(envelope: envelope)
        }
    }

    nonisolated func session(_ session: WCSession, didReceiveMessage message: [String: Any]) {
        guard let envelope = try? LCWCodec.envelope(from: message) else { return }
        Task { @MainActor in self.handle(envelope: envelope) }
    }

    nonisolated func session(_ session: WCSession, didReceiveUserInfo userInfo: [String: Any] = [:]) {
        guard let envelope = try? LCWCodec.envelope(from: userInfo) else { return }
        Task { @MainActor in self.handle(envelope: envelope) }
    }

    nonisolated func session(_ session: WCSession, didReceiveApplicationContext applicationContext: [String: Any]) {
        guard let envelope = try? LCWCodec.envelope(from: applicationContext) else { return }
        Task { @MainActor in self.handle(envelope: envelope) }
    }

    nonisolated func session(_ session: WCSession, didReceive file: WCSessionFile) {
        let url = file.fileURL
        let metadata = file.metadata
        let fileName = url.lastPathComponent
        let fileSize = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
        _ = metadata
        Task { @MainActor in
            self.fileTransferCount += 1
            self.lastReceivedAt = Date()
            self.lastReceivedSummary = "file \(fileName) (\(fileSize) bytes)"
            NotificationCenter.default.post(name: .lcwDidReceiveFile, object: nil, userInfo: ["fileName": fileName])
        }
    }

    nonisolated func session(_ session: WCSession, didFinish fileTransfer: WCSessionFileTransfer, error: Error?) {
        Task { @MainActor in
            if let error {
                self.lastError = error.localizedDescription
            }
            self.lastSentAt = Date()
        }
    }
}

extension Notification.Name {
    static let lcwDidReceiveFile = Notification.Name("com.opentune.ios.watch.didReceiveFile")
}

/// Non-observable persistence for the iPhone installation identity.
final class LCWConnectionStateStore: @unchecked Sendable {
    static let shared = LCWConnectionStateStore()

    private let defaults: UserDefaults
    private let lock = NSLock()

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    var deviceInstallationID: String {
        lock.lock()
        defer { lock.unlock() }
        if let existing = defaults.string(forKey: LCWIdentity.installationIDDefaultsKey), !existing.isEmpty {
            return existing
        }
        let created = UUID().uuidString
        defaults.set(created, forKey: LCWIdentity.installationIDDefaultsKey)
        return created
    }

    var lastReceivedMessage: String? {
        get { defaults.string(forKey: "lcw.lastReceivedMessage") }
        set { defaults.set(newValue, forKey: "lcw.lastReceivedMessage") }
    }
}
