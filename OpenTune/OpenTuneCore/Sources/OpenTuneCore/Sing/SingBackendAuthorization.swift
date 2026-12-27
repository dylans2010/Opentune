import Foundation

/// The single authoritative record of which Sing backend the user selected.
/// Every code path that can read, download, compile, load or run a third-party
/// Sing separation model must pass through `allowsLegacyModelAccess`.
public enum SingBackend: String, Sendable, Equatable, Codable {
    case listenify
    case legacy
}

public struct SingIsolationDiagnostics: Sendable, Equatable {
    public var backend: SingBackend
    public var generation: UInt64
    public var blockedOperations: Int
    public var lastBlockedOperation: String?
}

/// Centralized runtime authorization for legacy Sing model infrastructure.
/// The persisted choice is restored before any Sing manager is created so a
/// launch can never load a legacy model before the setting is evaluated.
public final class SingBackendAuthorization: @unchecked Sendable {
    public static let shared = SingBackendAuthorization()
    public static let defaultsKey = "sing.useListenifyEngine"

    private let lock = NSLock()
    private let defaults: UserDefaults
    private var backend: SingBackend
    private var generation: UInt64 = 0
    private var blockedOperations: Int = 0
    private var lastBlockedOperation: String?

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        self.backend = Self.persistedBackend(in: defaults)
    }

    /// The native Listenify engine is the default. The legacy model is used only
    /// when the person has explicitly switched to it.
    private static func persistedBackend(in defaults: UserDefaults) -> SingBackend {
        guard defaults.object(forKey: defaultsKey) != nil else { return .listenify }
        return defaults.bool(forKey: defaultsKey) ? .listenify : .legacy
    }

    /// Re-reads the persisted backend. Called at launch before any Sing manager
    /// can access legacy model resources.
    @discardableResult
    public func restoreFromDefaults() -> SingBackend {
        lock.withLock {
            backend = Self.persistedBackend(in: defaults)
            generation &+= 1
            return backend
        }
    }

    public var currentBackend: SingBackend { lock.withLock { backend } }
    public var isListenifyEnabled: Bool { lock.withLock { backend == .listenify } }
    public var currentGeneration: UInt64 { lock.withLock { generation } }

    /// Persists and activates the selected backend. Increments the generation so
    /// every stale asynchronous operation can detect the transition.
    public func setBackend(_ backend: SingBackend) {
        lock.withLock {
            defaults.set(backend == .listenify, forKey: Self.defaultsKey)
            if self.backend != backend {
                self.backend = backend
                generation &+= 1
            } else {
                generation &+= 1
            }
        }
    }

    /// Central gate for every legacy model operation (download, read, load,
    /// compile, inference, cache and stem access).
    public func allowsLegacyModelAccess(_ operation: String) -> Bool {
        lock.withLock {
            if backend == .listenify {
                blockedOperations += 1
                lastBlockedOperation = operation
                return false
            }
            return true
        }
    }

    /// Returns false when a value captured before a backend switch is stale.
    public func isGenerationCurrent(_ captured: UInt64) -> Bool {
        lock.withLock { captured == generation }
    }

    public func diagnostics() -> SingIsolationDiagnostics {
        lock.withLock {
            SingIsolationDiagnostics(
                backend: backend,
                generation: generation,
                blockedOperations: blockedOperations,
                lastBlockedOperation: lastBlockedOperation
            )
        }
    }

    public func resetDiagnostics() {
        lock.withLock {
            blockedOperations = 0
            lastBlockedOperation = nil
        }
    }
}
