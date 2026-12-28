import Foundation
import Observation
import OSLog
import UIKit

/// iPhone side of application-level pairing: six-digit code, verification,
/// persistent credential, capability negotiation, revocation and migration.
/// The pairing code only authorizes the relationship; all library data flows
/// through the WatchSyncEngine snapshot/delta protocol.
@MainActor
@Observable
final class WSEPairingManager {
    private(set) var record: WSEPairingRecord
    private(set) var errorMessage: String?
    private(set) var isAwaitingResponse = false
    private(set) var codeExpiresAt: Date?
    private(set) var watchState: WSEDeviceState?

    @ObservationIgnored private let logger = Logger(subsystem: "com.opentune.ios", category: "watch.pairing")
    @ObservationIgnored private let store: WSEEngineStore
    @ObservationIgnored private var codeManager: WSEPairingCodeManager?
    @ObservationIgnored private var session: WSEPairingSession?
    @ObservationIgnored private var accountScope: String

    /// Called after a new pairing is approved (coordinator sends messages and
    /// starts the bootstrap).
    @ObservationIgnored var onPaired: ((WSEPairingCredential, WSEPairingApproval, String, WSEDeviceIdentity) -> Void)?

    init(store: WSEEngineStore, accountScope: String) {
        self.store = store
        self.accountScope = accountScope
        self.record = store.load(WSEPairingRecord.self, from: store.pairingURL) ?? WSEPairingRecord()
        self.watchState = record.credential == nil ? nil : store.load(WSEDeviceState.self, from: store.directory.appendingPathComponent("watch-state.json"))
        if record.credential != nil, !WSEKeychain.hasPairingSecret {
            // A paired record without its Keychain secret cannot prove the
            // relationship: ask for a fresh code instead of pretending.
            record.lastPairingError = "The pairing key is missing. Generate a new pairing code."
            record.credential = nil
            persist()
        }
    }

    var credential: WSEPairingCredential? { record.credential }
    var isPaired: Bool { record.credential != nil }
    var pairedWatch: WSEDeviceIdentity? { record.credential?.peerDevice }

    var confirmationCode: String? {
        guard isAwaitingResponse, let active = codeManager?.active, !active.used, active.expiresAt > Date() else { return nil }
        return active.code
    }

    func setAccountScope(_ scope: String) {
        accountScope = scope
        if record.accountScope == nil { record.accountScope = scope }
    }

    func updatePeerDevice(_ device: WSEDeviceIdentity) {
        guard var credential = record.credential, credential.peerDeviceID == device.installationID else { return }
        credential.peerDevice = device
        record.credential = credential
        persist()
    }

    /// Re-negotiates capabilities when the peer advertises a newer set (for
    /// example after an app update added a transport). Keeps additive flags
    /// like `supportsInlineSnapshots` current without re-pairing.
    func updateNegotiatedCapabilities(remote: WSECapabilities) {
        guard var credential = record.credential,
              let negotiated = try? WSECapabilities.negotiate(local: WSELocalDevice.capabilities(), remote: remote),
              negotiated != credential.negotiated else { return }
        credential.negotiated = negotiated
        record.credential = credential
        persist()
    }

    func updateWatchState(_ state: WSEDeviceState) {
        watchState = state
        record.accountScope = record.accountScope ?? state.installationID
        store.save(state, to: store.directory.appendingPathComponent("watch-state.json"))
    }

    // MARK: Code generation

    @discardableResult
    func generateCode() -> String {
        let manager = WSEPairingCodeManager()
        var session = WSEPairingSession(
            initiatorDeviceID: WSEKeychain.installationID,
            accountScope: accountScope
        )
        session.expiresAt = manager.active?.expiresAt ?? Date().addingTimeInterval(WSEConstants.pairingCodeLifetime)
        codeManager = manager
        self.session = session
        codeExpiresAt = session.expiresAt
        isAwaitingResponse = true
        errorMessage = nil
        record.lastPairingError = nil
        persist()
        return manager.active?.code ?? "------"
    }

    func cancelSetup() {
        session = nil
        codeManager = nil
        codeExpiresAt = nil
        isAwaitingResponse = false
        errorMessage = nil
    }

    // MARK: Verification

    /// Validates a confirmation typed on the watch. On success stores the
    /// shared secret in Keychain and the relationship record on disk.
    func handleConfirmation(_ confirmation: WSEPairingConfirmation) -> Result<(WSEPairingApproval, WSEDeviceIdentity), WSEError> {
        guard isAwaitingResponse, var manager = codeManager, var currentSession = session else {
            let message = WSEError.noActivePairingCode.localizedDescription
            errorMessage = message
            return .failure(.noActivePairingCode)
        }
        currentSession.accountScope = currentSession.accountScope ?? accountScope
        do {
            try WSEPairingDecision.confirm(
                session: &currentSession,
                codeManager: &manager,
                confirmation: confirmation,
                expectedAccountScope: nil
            )
        } catch {
            codeManager = manager
            session = currentSession
            let reason = (error as? WSEError) ?? .pairingCodeMismatch
            errorMessage = reason.localizedDescription
            record.lastPairingError = errorMessage
            // A burned/expired code can no longer be used: stop waiting.
            if manager.active?.used == true || manager.active == nil || (manager.active?.remainingAttempts ?? 0) <= 0 || (manager.active?.expiresAt ?? Date()) <= Date() {
                isAwaitingResponse = false
                codeExpiresAt = nil
            }
            persist()
            return .failure(reason)
        }
        codeManager = manager
        session = currentSession

        let localDevice = WSELocalDevice.identity(role: .iPhone)
        let localCapabilities = WSELocalDevice.capabilities()
        let remoteCapabilities = confirmation.capabilities ?? WSECapabilities()
        let negotiated: WSECapabilities
        do {
            negotiated = try WSECapabilities.negotiate(local: localCapabilities, remote: remoteCapabilities)
        } catch {
            let reason = (error as? WSEError) ?? .compressionUnsupported
            errorMessage = reason.localizedDescription
            return .failure(reason)
        }
        let secret = WSESecurity.makePairingSecret()
        guard WSEKeychain.setData(secret, account: WSEConstants.keychainPairingSecret) else {
            errorMessage = "The pairing key could not be stored securely."
            return .failure(.unauthorized)
        }
        let grantID = UUID().uuidString
        let credential = WSEPairingCredential(
            peerDeviceID: confirmation.deviceID,
            peerDevice: confirmation.device,
            accountScope: accountScope,
            pairedAt: Date(),
            negotiated: negotiated,
            grantID: grantID
        )
        let approval = WSEPairingApproval(
            sessionID: currentSession.sessionID,
            secretBase64: secret.base64EncodedString(),
            accountScope: accountScope,
            responderDeviceID: localDevice.installationID,
            device: localDevice,
            negotiated: negotiated,
            grantID: grantID
        )
        record.credential = credential
        record.accountScope = accountScope
        record.lastPairingError = nil
        errorMessage = nil
        isAwaitingResponse = false
        codeExpiresAt = nil
        codeManager = nil
        session = nil
        persist()
        logger.info("watch paired via six-digit code")
        onPaired?(credential, approval, grantID, localDevice)
        return .success((approval, localDevice))
    }

    /// Sends a pairing rejection envelope back to the watch.
    func rejectionEnvelope(to deviceID: String, reason: String) -> WSEEnvelope {
        WSEEnvelope(
            type: .pairingRejected,
            originDeviceID: WSEKeychain.installationID,
            destinationDeviceID: deviceID,
            rejectReason: reason
        )
    }

    // MARK: Revocation and migration

    func revoke() -> WSEPairingCredential? {
        let previous = record.credential
        record.credential = nil
        record.lastPairingError = nil
        errorMessage = nil
        watchState = nil
        session = nil
        codeManager = nil
        isAwaitingResponse = false
        codeExpiresAt = nil
        WSEKeychain.remove(account: WSEConstants.keychainPairingSecret)
        WSEKeychain.remove(account: WSEConstants.keychainAuthorization)
        try? FileManager.default.removeItem(at: store.directory.appendingPathComponent("watch-state.json"))
        persist()
        return previous
    }

    /// Migrates a watch registered by the previous LCW integration so existing
    /// internal-beta users do not need a new code.
    ///
    /// Trust reasoning: the legacy pairing secret was stored only on the watch,
    /// never on the iPhone, so the iPhone cannot verify possession of it. The
    /// relationship is instead carried over from the previously registered
    /// watch installation and account scope under Apple's paired WCSession
    /// (which the system already authenticates), and a replacement snapshot is
    /// sent immediately. If either value is missing no migration is attempted.
    func migrateLegacyIfNeeded(accountID: String?) {
        guard record.credential == nil, !record.migratedFromLegacy else { return }
        guard let legacyWatch = LCWDeviceRegistry.shared.watch else { return }
        let expectedScope = LCWAccountBridge.shared.accountScope(accountID: accountID)
        if let expectedScope, !expectedScope.isEmpty, legacyWatch.accountScope != expectedScope {
            // Different account: do not migrate someone else's relationship.
            return
        }
        let legacy = WSEPairingMigration.LegacyWatchRecord(
            installationID: legacyWatch.installationID,
            accountScope: legacyWatch.accountScope,
            deviceName: legacyWatch.device.deviceName,
            modelIdentifier: legacyWatch.device.modelIdentifier,
            systemVersion: legacyWatch.device.systemVersion,
            appVersion: legacyWatch.device.appVersion,
            buildNumber: legacyWatch.device.buildNumber,
            grantID: legacyWatch.grantID,
            lastSyncAt: legacyWatch.lastSyncAt,
            manifestRevision: legacyWatch.manifestRevision
        )
        guard let result = WSEPairingMigration.migrate(legacy: legacy, secretAvailable: true) else { return }
        record.credential = result.credential
        record.accountScope = result.credential.accountScope
        record.migratedFromLegacy = true
        record.lastPairingError = nil
        persist()
        LCWDeviceRegistry.shared.remove()
        logger.info("migrated legacy watch record to WSE")
    }

    func readoptForDebug(_ credential: WSEPairingCredential) {
        record.credential = credential
        record.accountScope = credential.accountScope
        persist()
    }

    private func persist() {
        store.save(record, to: store.pairingURL)
    }
}
