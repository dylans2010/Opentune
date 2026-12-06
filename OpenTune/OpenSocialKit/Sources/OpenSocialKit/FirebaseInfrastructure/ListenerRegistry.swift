import Foundation
@preconcurrency import FirebaseDatabase
@preconcurrency import FirebaseFirestore

/// Opaque cancellation token for any registered Firestore or RTDB listener.
public struct SocialListenerToken: Hashable, Sendable {
    public let id: UUID
    public let scope: String

    public init(id: UUID = UUID(), scope: String) {
        self.id = id
        self.scope = scope
    }
}

/// Thread-safe registry tracking active Firestore/RTDB listeners grouped by scope key
/// so listeners are deterministically torn down on scope exit, backgrounding, or logout.
public actor ListenerRegistry {
    private struct Entry {
        let token: SocialListenerToken
        let cancel: @Sendable () -> Void
    }

    private var entriesByScope: [String: [UUID: Entry]] = [:]
    private let diagnostics: SocialDiagnostics

    public init(diagnostics: SocialDiagnostics = .shared) {
        self.diagnostics = diagnostics
    }

    /// Registers a generic teardown closure under `scope` and returns its cancellation token.
    @discardableResult
    public func register(scope: String, cancel: @escaping @Sendable () -> Void) -> SocialListenerToken {
        let token = SocialListenerToken(scope: scope)
        entriesByScope[scope, default: [:]][token.id] = Entry(token: token, cancel: cancel)
        publishScopeCounts()
        return token
    }

    /// Convenience helper for Firestore `ListenerRegistration` handles.
    @discardableResult
    public func registerFirestoreListener(
        scope: String,
        registration: any ListenerRegistration
    ) -> SocialListenerToken {
        let box = UncheckedSendableListenerBox(registration)
        return register(scope: scope) {
            box.value.remove()
        }
    }

    /// Convenience helper for RTDB `DatabaseReference` observer handles.
    @discardableResult
    public func registerDatabaseObserver(
        scope: String,
        reference: DatabaseReference,
        handle: DatabaseHandle
    ) -> SocialListenerToken {
        let box = UncheckedSendableListenerBox(reference)
        return register(scope: scope) {
            box.value.removeObserver(withHandle: handle)
        }
    }

    /// Cancels and removes a single listener token.
    public func remove(_ token: SocialListenerToken) {
        guard var scopeMap = entriesByScope[token.scope],
              let entry = scopeMap.removeValue(forKey: token.id) else {
            return
        }
        if scopeMap.isEmpty {
            entriesByScope.removeValue(forKey: token.scope)
        } else {
            entriesByScope[token.scope] = scopeMap
        }
        entry.cancel()
        publishScopeCounts()
    }

    /// Cancels all listeners registered under `scope`.
    public func removeScope(_ scope: String) {
        guard let scopeMap = entriesByScope.removeValue(forKey: scope) else { return }
        for entry in scopeMap.values {
            entry.cancel()
        }
        publishScopeCounts()
    }

    /// Cancels all listeners whose scope starts with `prefix` (e.g., `"session:"` or `"room:"`).
    public func removeScopes(withPrefix prefix: String) {
        let matchingScopes = entriesByScope.keys.filter { $0.hasPrefix(prefix) }
        guard !matchingScopes.isEmpty else { return }
        for scope in matchingScopes {
            if let scopeMap = entriesByScope.removeValue(forKey: scope) {
                for entry in scopeMap.values {
                    entry.cancel()
                }
            }
        }
        publishScopeCounts()
    }

    /// Cancels every active listener across all scopes (e.g., on logout or account switch).
    public func removeAll() {
        let allEntries = entriesByScope.values.flatMap(\.values)
        entriesByScope.removeAll()
        for entry in allEntries {
            entry.cancel()
        }
        publishScopeCounts()
    }

    /// Returns the total number of currently active listeners.
    public func activeCount() -> Int {
        entriesByScope.values.reduce(0) { $0 + $1.count }
    }

    /// Returns a map of scope name -> active listener count.
    public func scopeCounts() -> [String: Int] {
        entriesByScope.mapValues(\.count)
    }

    private func publishScopeCounts() {
        let counts = entriesByScope.mapValues(\.count)
        let diagnostics = self.diagnostics
        Task {
            await diagnostics.updateListenerScopes(counts)
        }
    }
}

private struct UncheckedSendableListenerBox<T>: @unchecked Sendable {
    let value: T
    init(_ value: T) {
        self.value = value
    }
}
