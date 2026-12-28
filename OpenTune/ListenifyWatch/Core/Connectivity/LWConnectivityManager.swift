import Foundation
import os
@preconcurrency import WatchConnectivity

/// How an envelope travels.
enum LWTransportMode {
    /// Immediate request; fails when the iPhone is not reachable.
    case interactive
    /// Queued by the system and delivered later.
    case durable
    /// Replaces the latest snapshot; the system keeps only the newest.
    case context
}

enum LWConnectivityError: LocalizedError, Equatable {
    case unsupported
    case notActivated
    case unreachable
    case timeout
    case sendFailed(String)

    var errorDescription: String? {
        switch self {
        case .unsupported: return "Watch Connectivity is not available on this device."
        case .notActivated: return "The Connection to Your iPhone is not active yet."
        case .unreachable: return "Your iPhone is not reachable right now."
        case .timeout: return "Your iPhone did not answer in time."
        case .sendFailed(let message): return message
        }
    }
}

enum LWConnectivityEvent: Sendable {
    case activation(LWActivationState, isSystemPaired: Bool, isCompanionInstalled: Bool, isReachable: Bool)
    case activationFailed(String)
    case reachability(Bool)
    case companionInstalled(Bool)
    case receivedFile(LWReceivedFileTransfer)
    case acknowledged(milliseconds: Int)
    case sendFailed(LCWMessageType, String)
}

/// The one WCSession delegate on the watch. No other object sets a delegate.
/// Everything it receives is converted to a validated envelope by the router on
/// the main actor; nothing here decides app state.
final class LWConnectivityManager: NSObject, WCSessionDelegate, @unchecked Sendable {
    private static let logger = Logger(subsystem: "com.opentune.ios.watch", category: "connectivity")

    private let lock = NSLock()
    private var session: WCSession?
    private var storedActivation: LWActivationState = .notActivated
    private var storedReachable = false
    private var storedPaired = true
    private var storedCompanionInstalled = true
    private var incomingDirectory: URL?

    /// Called on a background queue. The coordinator hops to the main actor.
    var onEvent: (@Sendable (LWConnectivityEvent) -> Void)?
    var onEnvelope: (@Sendable (LCWEnvelope) -> Void)?

    func configure(incomingDirectory: URL) {
        lock.lock()
        self.incomingDirectory = incomingDirectory
        lock.unlock()
    }

    func activate() {
        guard WCSession.isSupported() else {
            storedActivation = .unsupported
            onEvent?(.activation(.unsupported, isSystemPaired: false, isCompanionInstalled: false, isReachable: false))
            return
        }
        let session = WCSession.default
        session.delegate = self
        lock.lock()
        self.session = session
        lock.unlock()
        session.activate()
    }

    var activationState: LWActivationState {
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

    var pendingTransferCount: Int {
        lock.lock()
        defer { lock.unlock() }
        guard let session else { return 0 }
        return session.outstandingUserInfoTransfers.count + session.outstandingFileTransfers.count
    }

    var currentSnapshot: LWConnectionSnapshot {
        lock.lock()
        defer { lock.unlock() }
        var snapshot = LWConnectionSnapshot()
        snapshot.activation = storedActivation
        snapshot.isReachable = storedReachable
        snapshot.isSystemPaired = storedPaired
        snapshot.isCompanionInstalled = storedCompanionInstalled
        snapshot.state = storedReachable ? .reachable : (storedActivation == .activated ? .unreachable : .notActivated)
        return snapshot
    }

    // MARK: Sending

    func send(_ envelope: LCWEnvelope, mode: LWTransportMode = .interactive) async throws {
        let payload = try LCWCodec.dictionary(for: envelope)
        let session = try activeSession()
        switch mode {
        case .interactive:
            guard session.isReachable else { throw LWConnectivityError.unreachable }
            let started = Date()
            try await sendMessage(session: session, payload: payload)
            let elapsed = Int(Date().timeIntervalSince(started) * 1000)
            onEvent?(.acknowledged(milliseconds: elapsed))
        case .durable:
            session.transferUserInfo(payload)
        case .context:
            do {
                try session.updateApplicationContext(payload)
            } catch {
                throw LWConnectivityError.sendFailed(error.localizedDescription)
            }
        }
        LWDiagnostics.shared.record(.outbound, type: envelope.type, bytes: envelope.payload.count)
    }

    /// Sends a validated envelope without throwing so call sites in the UI do
    /// not need to handle transport errors themselves.
    func sendSafely(_ envelope: LCWEnvelope, mode: LWTransportMode = .interactive) {
        Task { [weak self] in
            do {
                try await self?.send(envelope, mode: mode)
            } catch {
                Self.logger.error("Send failed: \(error.localizedDescription, privacy: .public)")
                LWDiagnostics.shared.increment("sendFailures")
                self?.onEvent?(.sendFailed(envelope.type, error.localizedDescription))
            }
        }
    }

    private func activeSession() throws -> WCSession {
        lock.lock()
        let session = self.session
        let activation = storedActivation
        lock.unlock()
        guard WCSession.isSupported() else { throw LWConnectivityError.unsupported }
        guard let session else { throw LWConnectivityError.notActivated }
        guard activation == .activated || activation == .inactive else { throw LWConnectivityError.notActivated }
        return session
    }

    private func sendMessage(session: WCSession, payload: [String: Any]) async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            let box = LWReplyBox(continuation)
            session.sendMessage(
                payload,
                replyHandler: { _ in box.finish() },
                errorHandler: { error in
                    box.finish(throwing: LWConnectivityError.sendFailed(error.localizedDescription))
                }
            )
            DispatchQueue.global().asyncAfter(deadline: .now() + LCWProtocol.interactiveCommandLifetime) {
                box.finish(throwing: LWConnectivityError.timeout)
            }
        }
    }

    // MARK: Receiving

    private func deliver(_ dictionary: [String: Any]) {
        do {
            let envelope = try LCWCodec.envelope(from: dictionary)
            onEnvelope?(envelope)
        } catch {
            Self.logger.error("Received an unreadable envelope")
            LWDiagnostics.shared.increment("malformed")
        }
    }

    private func moveIncomingFile(_ file: WCSessionFile) -> LWReceivedFileTransfer? {
        lock.lock()
        let directory = incomingDirectory
        lock.unlock()
        guard let directory else { return nil }
        let name = UUID().uuidString
        let target = directory.appendingPathComponent(name)
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            if FileManager.default.fileExists(atPath: target.path) {
                try FileManager.default.removeItem(at: target)
            }
            try FileManager.default.moveItem(at: file.fileURL, to: target)
        } catch {
            Self.logger.error("Could not take the received file: \(error.localizedDescription, privacy: .public)")
            return nil
        }
        let metadata = file.metadata ?? [:]
        let entryID = metadata["entryID"] as? String
        let contentID = metadata["contentID"] as? String
        let kind = (metadata["kind"] as? String).flatMap(LCWAssetKind.init(rawValue:))
        let size = Int64((try? target.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
        return LWReceivedFileTransfer(url: target, entryID: entryID, contentID: contentID, kind: kind, byteSize: size)
    }

    // MARK: WCSessionDelegate

    func session(
        _ session: WCSession,
        activationDidCompleteWith activationState: WCSessionActivationState,
        error: Error?
    ) {
        let state: LWActivationState
        switch activationState {
        case .activated: state = .activated
        case .inactive: state = .inactive
        case .notActivated: state = .notActivated
        @unknown default: state = .notActivated
        }
        var reachable = false
        let paired = true
        var companionInstalled = true
        if activationState == .activated {
            reachable = session.isReachable
            companionInstalled = session.isCompanionAppInstalled
        }
        lock.lock()
        storedActivation = state
        storedReachable = reachable
        storedPaired = paired
        storedCompanionInstalled = companionInstalled
        lock.unlock()

        if let error {
            onEvent?(.activationFailed(error.localizedDescription))
        } else {
            onEvent?(.activation(state, isSystemPaired: paired, isCompanionInstalled: companionInstalled, isReachable: reachable))
        }
    }

    func sessionReachabilityDidChange(_ session: WCSession) {
        lock.lock()
        storedReachable = session.isReachable
        lock.unlock()
        onEvent?(.reachability(session.isReachable))
    }

    func sessionCompanionAppInstalledDidChange(_ session: WCSession) {
        lock.lock()
        storedCompanionInstalled = session.isCompanionAppInstalled
        lock.unlock()
        onEvent?(.companionInstalled(session.isCompanionAppInstalled))
    }

    func session(_ session: WCSession, didReceiveMessage message: [String: Any]) {
        deliver(message)
    }

    func session(
        _ session: WCSession,
        didReceiveMessage message: [String: Any],
        replyHandler: @escaping ([String: Any]) -> Void
    ) {
        deliver(message)
        // Acknowledge the transport; the typed answer travels as its own envelope.
        replyHandler([:])
    }

    func session(_ session: WCSession, didReceiveApplicationContext applicationContext: [String: Any]) {
        deliver(applicationContext)
    }

    func session(_ session: WCSession, didReceiveUserInfo userInfo: [String: Any] = [:]) {
        deliver(userInfo)
    }

    func session(_ session: WCSession, didReceive file: WCSessionFile) {
        guard let transfer = moveIncomingFile(file) else {
            LWDiagnostics.shared.increment("receiveFileFailures")
            return
        }
        onEvent?(.receivedFile(transfer))
    }

    #if os(iOS)
    func sessionDidBecomeInactive(_ session: WCSession) {}

    func sessionDidDeactivate(_ session: WCSession) {
        session.activate()
    }

    func sessionWatchStateDidChange(_ session: WCSession) {
        onEvent?(.companionInstalled(session.isWatchAppInstalled))
    }
    #endif
}

/// Resumes a continuation exactly once, from whichever thread wins the race.
private final class LWReplyBox: @unchecked Sendable {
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
