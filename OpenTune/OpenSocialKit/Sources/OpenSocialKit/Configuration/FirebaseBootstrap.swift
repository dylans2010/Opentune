import Foundation
@preconcurrency import FirebaseAppCheck
@preconcurrency import FirebaseAuth
@preconcurrency import FirebaseCore
@preconcurrency import FirebaseDatabase
@preconcurrency import FirebaseFirestore
@preconcurrency import FirebaseRemoteConfig

/// Target backend environment for OpenSocialKit.
public enum SocialEnvironment: Sendable, Equatable {
    case production
    case staging
    case emulator(host: String)

    public var description: String {
        switch self {
        case .production:
            return "production"
        case .staging:
            return "staging"
        case .emulator(let host):
            return "emulator(\(host))"
        }
    }
}

/// Port configuration for the local Firebase Emulator Suite.
public struct FirebaseEmulatorPorts: Sendable, Equatable {
    public var auth: Int
    public var firestore: Int
    public var database: Int

    public init(
        auth: Int = 9099,
        firestore: Int = 8080,
        database: Int = 9000
    ) {
        self.auth = auth
        self.firestore = firestore
        self.database = database
    }
}

/// Runtime Firebase configuration state. Never crashes when `GoogleService-Info.plist` is absent.
public enum SocialConfigurationState: Sendable, Equatable {
    case unconfigured(reason: String)
    case configured
    case emulator
    case failed(String)

    public var isReady: Bool {
        switch self {
        case .configured, .emulator:
            return true
        case .unconfigured, .failed:
            return false
        }
    }

    public var summary: String {
        switch self {
        case .unconfigured(let reason):
            return "unconfigured(\(reason))"
        case .configured:
            return "configured"
        case .emulator:
            return "emulator"
        case .failed(let message):
            return "failed(\(message))"
        }
    }
}

/// Optional manual overrides when configuring `FirebaseBootstrap`.
public struct FirebaseBootstrapOptions: Sendable {
    public var environment: SocialEnvironment
    public var plistName: String
    public var emulatorPorts: FirebaseEmulatorPorts
    public var enableAppCheck: Bool

    public init(
        environment: SocialEnvironment = .production,
        plistName: String = "GoogleService-Info",
        emulatorPorts: FirebaseEmulatorPorts = FirebaseEmulatorPorts(),
        enableAppCheck: Bool = true
    ) {
        self.environment = environment
        self.plistName = plistName
        self.emulatorPorts = emulatorPorts
        self.enableAppCheck = enableAppCheck
    }
}

/// App Check provider factory selecting App Attest on Apple platforms and Debug provider in DEBUG builds.
final class OpenSocialAppCheckProviderFactory: NSObject, AppCheckProviderFactory {
    func createProvider(with app: FirebaseApp) -> (any AppCheckProvider)? {
        #if DEBUG
        return AppCheckDebugProvider(app: app)
        #else
        if #available(iOS 14.0, macOS 14.0, *) {
            return AppAttestProvider(app: app)
        }
        return nil
        #endif
    }
}

/// Coordinates safe, idempotent Firebase initialization, App Check setup, and emulator wiring.
@MainActor
public final class FirebaseBootstrap {
    public static let shared = FirebaseBootstrap()

    public private(set) var state: SocialConfigurationState = .unconfigured(reason: "Not initialized")
    public private(set) var environment: SocialEnvironment = .production

    #if DEBUG
    /// One App Check debug token shared by every debug build and installation, so a single
    /// registration in the Firebase console covers the iPhone and the Mac instead of each
    /// install generating its own random token. AppCheckCore persists the token under this
    /// key; seeding it before the provider is created keeps the value stable across launches.
    /// Debug builds only — a release build attests with App Attest instead.
    private static let debugAppCheckToken = "E3F884AF-7BFF-438D-9817-F4DBC75C4B0E"
    #endif

    private var didInstallAppCheckFactory = false
    private var didConfigureEmulators = false

    private init() {}

    /// Safely detects `GoogleService-Info.plist` (or emulator config) and configures Firebase.
    /// Never crashes or traps when the plist is missing; transitions cleanly to `.unconfigured`.
    @discardableResult
    public func configure(
        options: FirebaseBootstrapOptions = FirebaseBootstrapOptions(),
        bundle: Bundle = .main
    ) -> SocialConfigurationState {
        self.environment = options.environment

        if FirebaseApp.app() != nil {
            if case .emulator(let host) = options.environment {
                connectEmulatorsIfNeeded(host: host, ports: options.emulatorPorts)
                updateState(.emulator)
            } else {
                updateState(.configured)
            }
            return state
        }

        if options.enableAppCheck, !didInstallAppCheckFactory {
            #if DEBUG
            UserDefaults.standard.set(Self.debugAppCheckToken, forKey: "GACAppCheckDebugToken")
            AppCheck.setAppCheckProviderFactory(AppCheckDebugProviderFactory())
            #else
            AppCheck.setAppCheckProviderFactory(OpenSocialAppCheckProviderFactory())
            #endif
            didInstallAppCheckFactory = true
        }

        switch options.environment {
        case .emulator(let host):
            if let plistPath = locatePlist(named: options.plistName, in: bundle),
               let firebaseOptions = FirebaseOptions(contentsOfFile: plistPath) {
                FirebaseApp.configure(options: firebaseOptions)
            } else {
                let synthetic = FirebaseOptions(
                    googleAppID: "1:000000000000:ios:0000000000000000000000",
                    gcmSenderID: "000000000000"
                )
                synthetic.apiKey = "emulator-api-key"
                synthetic.projectID = "opentune-social-emulator"
                synthetic.databaseURL = "http://\(host):\(options.emulatorPorts.database)?ns=opentune-social-emulator-default-rtdb"
                FirebaseApp.configure(options: synthetic)
            }
            connectEmulatorsIfNeeded(host: host, ports: options.emulatorPorts)
            updateState(.emulator)
            SocialLogger.bootstrap.info("Configured Firebase in emulator mode at \(host, privacy: .public)")
            return state

        case .production, .staging:
            guard let plistPath = locatePlist(named: options.plistName, in: bundle) else {
                let reason = "Missing \(options.plistName).plist in bundle"
                updateState(.unconfigured(reason: reason))
                SocialLogger.bootstrap.notice("Firebase not configured: \(reason, privacy: .public)")
                return state
            }
            guard let firebaseOptions = FirebaseOptions(contentsOfFile: plistPath) else {
                let reason = "Invalid \(options.plistName).plist contents"
                updateState(.failed(reason))
                SocialLogger.bootstrap.error("Firebase configuration failed: \(reason, privacy: .public)")
                return state
            }
            FirebaseApp.configure(options: firebaseOptions)
            configureFirestoreDefaults()
            updateState(.configured)
            SocialLogger.bootstrap.info("Configured Firebase for \(options.environment.description, privacy: .public)")
            return state
        }
    }

    /// Connects Auth, Firestore, and Realtime Database to local emulators.
    public func connectEmulatorsIfNeeded(host: String, ports: FirebaseEmulatorPorts = FirebaseEmulatorPorts()) {
        guard !didConfigureEmulators, FirebaseApp.app() != nil else { return }
        didConfigureEmulators = true

        Auth.auth().useEmulator(withHost: host, port: ports.auth)

        let firestore = Firestore.firestore()
        let settings = firestore.settings
        settings.host = "\(host):\(ports.firestore)"
        settings.isSSLEnabled = false
        settings.cacheSettings = MemoryCacheSettings()
        firestore.settings = settings

        Database.database().useEmulator(withHost: host, port: ports.database)
    }

    /// Throws `SocialError.unconfigured` if Firebase has not been initialized.
    public func requireConfigured() throws {
        guard state.isReady, FirebaseApp.app() != nil else {
            if case .unconfigured(let reason) = state {
                throw SocialError.unconfigured(reason: reason)
            }
            if case .failed(let message) = state {
                throw SocialError.unconfigured(reason: message)
            }
            throw SocialError.unconfigured(reason: "Firebase is not initialized.")
        }
    }

    /// Convenience accessors that guard on configuration state.
    public func auth() throws -> Auth {
        try requireConfigured()
        return Auth.auth()
    }

    public func firestore() throws -> Firestore {
        try requireConfigured()
        return Firestore.firestore()
    }

    public func database() throws -> Database {
        try requireConfigured()
        return Database.database()
    }

    public func remoteConfig() throws -> RemoteConfig {
        try requireConfigured()
        return RemoteConfig.remoteConfig()
    }

    // MARK: - Private

    private func locatePlist(named name: String, in bundle: Bundle) -> String? {
        if let path = bundle.path(forResource: name, ofType: "plist") {
            return path
        }
        return nil
    }

    private func configureFirestoreDefaults() {
        let firestore = Firestore.firestore()
        let settings = firestore.settings
        settings.cacheSettings = PersistentCacheSettings(sizeBytes: NSNumber(value: 50 * 1024 * 1024))
        firestore.settings = settings
    }

    private func updateState(_ newState: SocialConfigurationState) {
        self.state = newState
        let summary = newState.summary
        Task {
            await SocialDiagnostics.shared.setConfigurationStateDescription(summary)
        }
    }
}
