import Foundation

/// Every state the Apple Watch setup can be in. The raw value is persisted, so
/// changing a case name needs a migration.
public enum LCWPairingState: String, Codable, Sendable, CaseIterable {
    case notConfigured
    case checkingSystemPairing
    case watchNotPaired
    case watchAppNotInstalled
    case waitingForWatch
    case handshakeStarted
    case awaitingConfirmation
    case authorizingAccount
    case registeringDevice
    case configuringPlayback
    case selectingMusic
    case configuringAutomaticSync
    case configuringStorage
    case preparingSync
    case syncing
    case verifying
    case paired
    case pairedWithPendingSync
    case disconnected
    case authorizationExpired
    case recoverableFailure
    case revoked

    public var isPaired: Bool {
        switch self {
        case .paired, .pairedWithPendingSync, .disconnected, .syncing, .verifying:
            return true
        default:
            return false
        }
    }

    public var needsSetup: Bool {
        switch self {
        case .notConfigured, .checkingSystemPairing, .watchNotPaired, .watchAppNotInstalled,
             .waitingForWatch, .handshakeStarted, .awaitingConfirmation:
            return true
        default:
            return false
        }
    }

    public var title: String {
        switch self {
        case .notConfigured: return "Not Set Up"
        case .checkingSystemPairing: return "Checking Apple Watch"
        case .watchNotPaired: return "No Apple Watch Paired"
        case .watchAppNotInstalled: return "Listenify Not Installed"
        case .waitingForWatch: return "Waiting for Apple Watch"
        case .handshakeStarted: return "Connecting"
        case .awaitingConfirmation: return "Confirm on Apple Watch"
        case .authorizingAccount: return "Authorizing Account"
        case .registeringDevice: return "Registering Apple Watch"
        case .configuringPlayback: return "Choosing Playback"
        case .selectingMusic: return "Choosing Music"
        case .configuringAutomaticSync: return "Automatic Sync"
        case .configuringStorage: return "Storage"
        case .preparingSync: return "Preparing Music"
        case .syncing: return "Syncing"
        case .verifying: return "Verifying Files"
        case .paired: return "Paired"
        case .pairedWithPendingSync: return "Paired · Sync Pending"
        case .disconnected: return "Disconnected"
        case .authorizationExpired: return "Sign In Again"
        case .recoverableFailure: return "Needs Attention"
        case .revoked: return "Removed"
        }
    }

    /// The setup step a user sees for this state, when it is part of setup.
    public var setupStep: Int? {
        switch self {
        case .checkingSystemPairing, .watchNotPaired, .watchAppNotInstalled, .waitingForWatch:
            return 1
        case .handshakeStarted, .awaitingConfirmation:
            return 2
        case .authorizingAccount:
            return 3
        case .registeringDevice:
            return 4
        case .configuringPlayback:
            return 5
        case .selectingMusic:
            return 6
        case .configuringAutomaticSync:
            return 7
        case .configuringStorage:
            return 8
        case .preparingSync:
            return 9
        case .syncing, .verifying:
            return 10
        case .paired, .pairedWithPendingSync:
            return 11
        default:
            return nil
        }
    }
}

public enum LCWPairingEvent: String, Codable, Sendable, CaseIterable {
    case beginSetup
    case systemPairingFound
    case systemPairingMissing
    case watchAppMissing
    case watchAppInstalled
    case watchBecameReachable
    case handshakeCompleted
    case confirmationAccepted
    case confirmationRejected
    case cancellation
    case sessionExpired
    case authorizationSucceeded
    case authorizationFailed
    case authorizationExpired
    case registrationSucceeded
    case registrationFailed
    case playbackModeChosen
    case musicChosen
    case automaticSyncChosen
    case storageChosen
    case preparationFinished
    case syncStarted
    case syncProgressed
    case syncVerified
    case syncPending
    case allSynced
    case connectionLost
    case connectionRestored
    case failure
    case retry
    case revocation
    case resetToDefaults
}

public enum LCWPairingError: Error, Equatable, Sendable {
    case invalidTransition(from: LCWPairingState, event: LCWPairingEvent)
    case sessionExpired
    case sessionNotFound
    case duplicateRequest
    case confirmationMismatch
    case accountMismatch
    case revoked

    public var message: String {
        switch self {
        case .invalidTransition: return "This step is not available right now."
        case .sessionExpired: return "The connection code expired. Start again."
        case .sessionNotFound: return "The pairing session was not found."
        case .duplicateRequest: return "This request was already handled."
        case .confirmationMismatch: return "The confirmation code did not match."
        case .accountMismatch: return "This Apple Watch belongs to another Listenify account."
        case .revoked: return "This Apple Watch was removed from Listenify."
        }
    }
}

/// Pure transition table. The coordinator asks it, and it never guesses: an
/// unknown pair is refused with `.invalidTransition`.
public enum LCWPairingStateMachine {
    public static func transition(from state: LCWPairingState, on event: LCWPairingEvent) -> LCWPairingState? {
        switch (state, event) {
        // Discovery
        case (_, .beginSetup):
            return .checkingSystemPairing
        case (.notConfigured, .systemPairingFound), (.checkingSystemPairing, .systemPairingFound):
            return .handshakeStarted
        case (.checkingSystemPairing, .systemPairingMissing):
            return .watchNotPaired
        case (.checkingSystemPairing, .watchAppMissing), (.watchNotPaired, .watchAppMissing):
            return .watchAppNotInstalled
        case (.watchNotPaired, .systemPairingFound):
            return .handshakeStarted
        case (.watchAppNotInstalled, .watchAppInstalled):
            return .waitingForWatch
        case (.waitingForWatch, .watchBecameReachable), (.disconnected, .watchBecameReachable):
            return .handshakeStarted
        case (.handshakeStarted, .handshakeCompleted):
            return .awaitingConfirmation
        // Confirmation
        case (.awaitingConfirmation, .confirmationAccepted):
            return .authorizingAccount
        case (.awaitingConfirmation, .confirmationRejected), (.awaitingConfirmation, .cancellation):
            return .notConfigured
        case (.handshakeStarted, .cancellation):
            return .notConfigured
        case (.awaitingConfirmation, .sessionExpired), (.handshakeStarted, .sessionExpired):
            return .waitingForWatch
        // Account
        case (.authorizingAccount, .authorizationSucceeded):
            return .registeringDevice
        case (.authorizingAccount, .authorizationFailed):
            return .recoverableFailure
        case (_, .authorizationExpired):
            return .authorizationExpired
        // Registration
        case (.registeringDevice, .registrationSucceeded):
            return .configuringPlayback
        case (.registeringDevice, .registrationFailed):
            return .recoverableFailure
        // Configuration
        case (.configuringPlayback, .playbackModeChosen):
            return .selectingMusic
        case (.selectingMusic, .musicChosen):
            return .configuringAutomaticSync
        case (_, .musicChosen):
            return .configuringAutomaticSync
        case (.configuringAutomaticSync, .automaticSyncChosen):
            return .configuringStorage
        case (.configuringStorage, .storageChosen):
            return .preparingSync
        // Sync
        case (.preparingSync, .preparationFinished):
            return .syncing
        case (.syncing, .syncProgressed), (.syncing, .syncStarted):
            return .syncing
        case (.syncing, .syncPending):
            return .verifying
        case (.syncing, .syncVerified), (.verifying, .syncVerified):
            return .paired
        case (.syncing, .allSynced), (.verifying, .allSynced):
            return .paired
        case (.paired, .syncPending):
            return .pairedWithPendingSync
        case (.pairedWithPendingSync, .allSynced):
            return .paired
        case (.pairedWithPendingSync, .syncStarted), (.paired, .syncStarted):
            return .syncing
        // Connection
        case (.paired, .connectionLost), (.pairedWithPendingSync, .connectionLost):
            return .disconnected
        case (.disconnected, .connectionRestored):
            return .paired
        // Failures and recovery
        case (_, .failure) where state.isPaired:
            return .pairedWithPendingSync
        case (_, .failure):
            return .recoverableFailure
        case (.recoverableFailure, .retry):
            return .checkingSystemPairing
        case (_, .revocation):
            return .revoked
        case (_, .resetToDefaults):
            return .notConfigured
        default:
            return nil
        }
    }

    public static func canTransition(from state: LCWPairingState, on event: LCWPairingEvent) -> Bool {
        transition(from: state, on: event) != nil
    }

    /// States that keep the setup flow visible instead of the device card.
    public static func showsSetupFlow(_ state: LCWPairingState) -> Bool {
        switch state {
        case .notConfigured, .checkingSystemPairing, .watchNotPaired, .watchAppNotInstalled,
             .waitingForWatch, .handshakeStarted, .awaitingConfirmation, .authorizingAccount,
             .registeringDevice, .configuringPlayback, .selectingMusic, .configuringAutomaticSync,
             .configuringStorage, .preparingSync, .syncing, .verifying, .recoverableFailure:
            return true
        default:
            return false
        }
    }
}

/// A recoverable snapshot of setup progress.
public struct LCWPairingRecord: Codable, Sendable, Equatable, Identifiable {
    public var id: String
    public var state: LCWPairingState
    public var device: LCWDeviceInfo?
    public var accountScope: String?
    public var playbackMode: LCWPlaybackMode
    public var preferences: LCWSyncPreferences
    public var lastError: String?
    public var createdAt: Date
    public var updatedAt: Date

    public init(
        id: String = UUID().uuidString,
        state: LCWPairingState = .notConfigured,
        device: LCWDeviceInfo? = nil,
        accountScope: String? = nil,
        playbackMode: LCWPlaybackMode = .companion,
        preferences: LCWSyncPreferences = LCWSyncPreferences(),
        lastError: String? = nil,
        createdAt: Date = Date(),
        updatedAt: Date = Date()
    ) {
        self.id = id
        self.state = state
        self.device = device
        self.accountScope = accountScope
        self.playbackMode = playbackMode
        self.preferences = preferences
        self.lastError = lastError
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }

    /// Applies an event, or returns the error that refused it.
    public func applying(_ event: LCWPairingEvent, at date: Date = Date()) -> Result<LCWPairingRecord, LCWPairingError> {
        guard let next = LCWPairingStateMachine.transition(from: state, on: event) else {
            return .failure(.invalidTransition(from: state, event: event))
        }
        var copy = self
        copy.state = next
        copy.updatedAt = date
        if next == .revoked || next == .notConfigured {
            copy.device = nil
            copy.accountScope = nil
        }
        return .success(copy)
    }
}
