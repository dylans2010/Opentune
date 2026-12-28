import Combine
import Foundation
import Security

/// Keychain access for the watch. Secrets never touch UserDefaults.
enum LWKeychain {
    enum Access {
        case whenUnlocked
        case afterFirstUnlock

        var attribute: CFString {
            switch self {
            case .whenUnlocked: return kSecAttrAccessibleWhenUnlockedThisDeviceOnly
            case .afterFirstUnlock: return kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
            }
        }
    }

    @discardableResult
    static func set(_ data: Data, service: String = LCWIdentity.keychainService, account: String, access: Access = .whenUnlocked) -> Bool {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
        SecItemDelete(query as CFDictionary)
        var attributes = query
        attributes[kSecValueData as String] = data
        attributes[kSecAttrAccessible as String] = access.attribute
        attributes[kSecAttrSynchronizable as String] = false
        return SecItemAdd(attributes as CFDictionary, nil) == errSecSuccess
    }

    static func data(service: String = LCWIdentity.keychainService, account: String) -> Data? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        var item: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess else { return nil }
        return item as? Data
    }

    @discardableResult
    static func remove(service: String = LCWIdentity.keychainService, account: String) -> Bool {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
        let status = SecItemDelete(query as CFDictionary)
        return status == errSecSuccess || status == errSecItemNotFound
    }
}


/// Application-level pairing on the watch. It never touches Apple's hardware
/// pairing, and it never treats a reachability loss as an unpair.
@MainActor
final class LWPairingManager: ObservableObject {
    static let shared = LWPairingManager()

    @Published private(set) var state: LCWPairingState = .notConfigured
    @Published private(set) var pendingSession: LCWPairingSession?
    @Published private(set) var deviceInfo: LCWDeviceInfo?
    @Published private(set) var lastError: String?

    private let defaults = UserDefaults.standard
    private var sender: (@Sendable (LCWEnvelope) async -> Void)?
    private var replayGuard = LCWReplayGuard()
    private var acceptedSessions: Set<String> = []
    private var secret: Data?

    private init() {
        loadPersistedState()
    }

    var installationID: String { LWInstallationIdentity.currentID() }

    func attach(sender: @escaping @Sendable (LCWEnvelope) async -> Void) {
        self.sender = sender
    }

    // MARK: Persistence

    func loadPersistedState() {
        let stored = defaults.string(forKey: LCWIdentity.pairingStateDefaultsKey)
        let restored = stored.flatMap(LCWPairingState.init(rawValue:)) ?? .notConfigured
        secret = LWKeychain.data(account: LCWIdentity.keychainPairingSecretAccount)
        if let data = defaults.data(forKey: "lcw.watch.device"), let device = try? LCWCodec.decode(LCWDeviceInfo.self, from: data) {
            deviceInfo = device
        }
        // Never invent a completed setup: a paired record without its secret
        // must ask for authorization again.
        if restored.isPaired && secret == nil {
            state = .authorizationExpired
            lastError = "The pairing key is missing. Connect the Apple Watch again."
        } else if restored == .syncing || restored == .verifying || restored == .preparingSync {
            state = restored.isPaired ? .disconnected : .recoverableFailure
        } else {
            state = restored
        }
    }

    private func persist(state newState: LCWPairingState) {
        defaults.set(newState.rawValue, forKey: LCWIdentity.pairingStateDefaultsKey)
        if let scope = accountScope {
            defaults.set(scope, forKey: LCWIdentity.accountScopeDefaultsKey)
        }
    }

    private func persist(device: LCWDeviceInfo?) {
        if let device, let data = try? LCWCodec.encode(device) {
            defaults.set(data, forKey: "lcw.watch.device")
        } else {
            defaults.removeObject(forKey: "lcw.watch.device")
        }
    }

    private var accountScope: String? {
        defaults.string(forKey: LCWIdentity.accountScopeDefaultsKey)
    }

    // MARK: Messages

    func handle(_ envelope: LCWEnvelope) async {
        guard replayGuard.accept(envelope.messageID) else { return }
        guard envelope.protocolVersion >= LCWProtocol.minimumSupportedVersion else {
            lastError = "This iPhone runs an older Listenify. Update both apps."
            return
        }
        if let expiresAt = envelope.expiresAt, expiresAt <= Date() { return }

        switch envelope.type {
        case .pairingRequest:
            await handlePairingRequest(envelope)
        case .pairingChallenge:
            handleChallenge(envelope)
        case .pairingApproved:
            handleApproval(envelope)
        case .pairingRejected, .pairingCancelled:
            pendingSession = nil
            lastError = envelope.type == .pairingRejected ? "The iPhone cancelled the connection." : "Pairing was cancelled."
            if state == .awaitingConfirmation || state == .handshakeStarted {
                apply(.cancellation)
                if state == .notConfigured { state = .waitingForWatch; persist(state: .waitingForWatch) }
            }
        case .deviceRegistration:
            if let device = try? envelope.decodePayload(LCWDeviceInfo.self) {
                markPaired(device: device)
            }
        case .deviceRevocation, .deviceRemoval:
            revoke(reason: "This Apple Watch was removed from Listenify.")
        case .hello:
            if !state.isPaired && state != .awaitingConfirmation {
                state = .waitingForWatch
            }
        case .authorizationStatus:
            break
        default:
            break
        }
    }

    private func handlePairingRequest(_ envelope: LCWEnvelope) async {
        // Our own request echoed back by the iPhone: nothing to confirm here.
        guard envelope.originInstallationID != installationID else { return }
        guard let payload = try? envelope.decodePayload(LCWPairingRequest.self) else {
            lastError = "The pairing request could not be read."
            return
        }
        guard payload.expiresAt > Date() else {
            lastError = "The connection code expired. Start again on the iPhone."
            return
        }
        // A second identical request is idempotent, never a new session.
        if let existing = pendingSession, existing.id == payload.sessionID {
            return
        }
        if state.isPaired || state == .authorizationExpired {
            lastError = "This Apple Watch is already connected. Choose Set Up Again in Listenify on your iPhone."
            return
        }
        let session = LCWPairingSession(
            id: payload.sessionID,
            nonce: payload.nonce,
            confirmationCode: payload.confirmationCode,
            initiatorInstallationID: envelope.originInstallationID,
            responderInstallationID: installationID,
            accountScope: payload.accountScope,
            expiresAt: payload.expiresAt
        )
        pendingSession = session
        state = .awaitingConfirmation
        persist(state: .awaitingConfirmation)
        lastError = nil
    }

    /// The iPhone's answer to our own request: show its code and wait for the
    /// person to compare both screens.
    private func handleChallenge(_ envelope: LCWEnvelope) {
        guard let payload = try? envelope.decodePayload(LCWPairingChallenge.self) else {
            lastError = "The connection code could not be read."
            return
        }
        guard state.isPaired == false, state != .authorizationExpired else { return }
        guard payload.expiresAt > Date() else {
            lastError = "The connection code expired. Start again on the iPhone."
            return
        }
        if let existing = pendingSession, existing.id == payload.sessionID { return }
        let session = LCWPairingSession(
            id: payload.sessionID,
            confirmationCode: payload.confirmationCode,
            initiatorInstallationID: payload.responderInstallationID,
            responderInstallationID: installationID,
            accountScope: accountScope,
            expiresAt: payload.expiresAt
        )
        pendingSession = session
        state = .awaitingConfirmation
        persist(state: .awaitingConfirmation)
        lastError = nil
    }

    private func handleApproval(_ envelope: LCWEnvelope) {
        guard let payload = try? envelope.decodePayload(LCWPairingApproval.self) else {
            lastError = "The approval message could not be read."
            return
        }
        if let pending = pendingSession, pending.id != payload.sessionID { return }
        guard let data = Data(base64Encoded: payload.secretBase64), data.count >= 16 else {
            lastError = "The pairing key was not valid. Start again."
            return
        }
        guard LWKeychain.set(data, account: LCWIdentity.keychainPairingSecretAccount) else {
            lastError = "The pairing key could not be stored."
            return
        }
        secret = data
        if let scope = payload.accountScope, !scope.isEmpty {
            defaults.set(scope, forKey: LCWIdentity.accountScopeDefaultsKey)
        }
        pendingSession = nil
        markPaired(device: payload.device)
    }

    // MARK: Setup

    /// Asks the iPhone to start application-level pairing. This is not Apple's
    /// hardware pairing: it only opens a Listenify session.
    func beginSetup() {
        guard !state.isPaired else { return }
        state = .checkingSystemPairing
        persist(state: .checkingSystemPairing)
        lastError = nil
        let expiresAt = Date().addingTimeInterval(120)
        let request = LCWPairingRequest(
            sessionID: "",
            nonce: "",
            confirmationCode: "",
            accountScope: accountScope,
            expiresAt: expiresAt,
            initiatorInstallationID: installationID,
            device: LWAppCoordinator.shared.deviceInfo,
            capabilities: LWCapabilitiesDetector.report()
        )
        guard let envelope = try? LCWEnvelope(
            type: .pairingRequest,
            originInstallationID: installationID,
            accountScope: accountScope,
            expiresAt: expiresAt,
            requiresAcknowledgement: true,
            body: request
        ) else {
            lastError = "The request could not be prepared."
            return
        }
        Task { [weak self] in
            guard let self, let sender = self.sender else { return }
            await sender(envelope)
        }
    }

    /// The person typed the code shown on the iPhone. The watch sends it and
    /// waits for the approval; the iPhone compares the code itself.
    func submitPairingCode(_ code: String) {
        let digits = code.filter(\.isNumber)
        guard digits.count == 6 else {
            lastError = "Type the six-digit code from your iPhone."
            return
        }
        let confirmation = LCWPairingConfirmation(
            sessionID: "",
            code: digits,
            installationID: installationID,
            accepted: true,
            device: LWAppCoordinator.shared.deviceInfo
        )
        guard let envelope = try? LCWEnvelope(
            type: .pairingResponse,
            originInstallationID: installationID,
            accountScope: accountScope,
            requiresAcknowledgement: true,
            body: confirmation
        ) else {
            lastError = "The code could not be sent."
            return
        }
        lastError = nil
        state = .handshakeStarted
        persist(state: .handshakeStarted)
        Task { [weak self] in
            guard let self, let sender = self.sender else { return }
            await sender(envelope)
        }
    }

    // MARK: Confirmation

    func beginConfirmation(session: LCWPairingSession) {
        pendingSession = session
        state = .awaitingConfirmation
        persist(state: .awaitingConfirmation)
    }

    /// Sends the approved answer. Idempotent: a second tap changes nothing.
    func acceptConfirmation() {
        guard let session = pendingSession else { return }
        guard !session.isExpired() else {
            lastError = LCWPairingError.sessionExpired.message
            pendingSession = nil
            state = .waitingForWatch
            persist(state: .waitingForWatch)
            return
        }
        guard !acceptedSessions.contains(session.id) else { return }
        acceptedSessions.insert(session.id)

        apply(.confirmationAccepted)
        persist(state: state)

        let payload = LCWPairingConfirmation(
            sessionID: session.id,
            code: session.confirmationCode,
            installationID: installationID,
            accepted: true,
            device: LWAppCoordinator.shared.deviceInfo
        )
        if let envelope = try? LCWEnvelope(
            type: .pairingResponse,
            originInstallationID: installationID,
            destinationInstallationID: session.initiatorInstallationID,
            accountScope: session.accountScope,
            correlationID: session.id,
            body: payload
        ) {
            Task { [weak self] in
                guard let self, let sender = self.sender else { return }
                await sender(envelope)
            }
        }
    }

    func rejectConfirmation() {
        guard let session = pendingSession else { return }
        pendingSession = nil
        let payload = LCWPairingConfirmation(
            sessionID: session.id,
            code: "",
            installationID: installationID,
            accepted: false
        )
        if let envelope = try? LCWEnvelope(
            type: .pairingResponse,
            originInstallationID: installationID,
            destinationInstallationID: session.initiatorInstallationID,
            accountScope: session.accountScope,
            correlationID: session.id,
            body: payload
        ) {
            Task { [weak self] in
                guard let self, let sender = self.sender else { return }
                await sender(envelope)
            }
        }
        state = .waitingForWatch
        persist(state: .waitingForWatch)
    }

    // MARK: Transitions

    func markPaired(device: LCWDeviceInfo?) {
        if let device {
            deviceInfo = device
            persist(device: device)
        }
        if secret == nil {
            secret = LWKeychain.data(account: LCWIdentity.keychainPairingSecretAccount)
        }
        state = .paired
        persist(state: .paired)
        lastError = nil
    }

    func markSyncing() {
        guard state.isPaired else { return }
        state = .syncing
        persist(state: .syncing)
    }

    func markSyncPending() {
        guard state.isPaired else { return }
        state = .pairedWithPendingSync
        persist(state: .pairedWithPendingSync)
    }

    func markSyncFinished() {
        guard state.isPaired else { return }
        state = .paired
        persist(state: .paired)
    }

    func markDisconnected() {
        guard state.isPaired else { return }
        state = .disconnected
        persist(state: .disconnected)
    }

    func markReconnected() {
        guard state == .disconnected else { return }
        state = .paired
        persist(state: .paired)
    }

    func revoke(reason: String) {
        pendingSession = nil
        acceptedSessions.removeAll()
        secret = nil
        LWKeychain.remove(account: LCWIdentity.keychainPairingSecretAccount)
        LWKeychain.remove(account: LCWIdentity.keychainAuthorizationAccount)
        state = .revoked
        lastError = reason
        persist(state: .revoked)
        persist(device: nil)
        deviceInfo = nil
    }

    func reset() {
        pendingSession = nil
        acceptedSessions.removeAll()
        secret = nil
        LWKeychain.remove(account: LCWIdentity.keychainPairingSecretAccount)
        state = .notConfigured
        lastError = nil
        persist(state: .notConfigured)
        persist(device: nil)
        deviceInfo = nil
    }

    /// Applies a state machine event and keeps the persisted record in step.
    @discardableResult
    private func apply(_ event: LCWPairingEvent) -> Bool {
        guard let next = LCWPairingStateMachine.transition(from: state, on: event) else {
            return false
        }
        state = next
        persist(state: next)
        return true
    }
}
