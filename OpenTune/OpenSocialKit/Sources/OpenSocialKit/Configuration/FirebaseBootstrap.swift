import Foundation
@preconcurrency import FirebaseAppCheck
@preconcurrency import FirebaseAuth
@preconcurrency import FirebaseCore
@preconcurrency import FirebaseDatabase
@preconcurrency import FirebaseFirestore
@preconcurrency import FirebaseRemoteConfig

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

@MainActor
public final class FirebaseBootstrap {
    public static let shared = FirebaseBootstrap()

    public private(set) var state: SocialConfigurationState = .unconfigured(reason: "Not initialized")
    public private(set) var environment: SocialEnvironment = .production

    #if DEBUG
    private static let debugAppCheckToken = "E3F884AF-7BFF-438D-9817-F4DBC75C4B0E"
    #endif

    private var didInstallAppCheckFactory = false
    private var didConfigureEmulators = false

    private init() {}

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
