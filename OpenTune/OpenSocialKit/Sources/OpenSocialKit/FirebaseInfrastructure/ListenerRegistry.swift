import Foundation
@preconcurrency import FirebaseDatabase
@preconcurrency import FirebaseFirestore

public struct SocialListenerToken: Hashable, Sendable {
    public let id: UUID
    public let scope: String

    public init(id: UUID = UUID(), scope: String) {
        self.id = id
        self.scope = scope
    }
}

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

    @discardableResult
    public func register(scope: String, cancel: @escaping @Sendable () -> Void) -> SocialListenerToken {
        let token = SocialListenerToken(scope: scope)
        entriesByScope[scope, default: [:]][token.id] = Entry(token: token, cancel: cancel)
        publishScopeCounts()
        return token
    }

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

    public func removeScope(_ scope: String) {
        guard let scopeMap = entriesByScope.removeValue(forKey: scope) else { return }
        for entry in scopeMap.values {
            entry.cancel()
        }
        publishScopeCounts()
    }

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

    public func removeAll() {
        let allEntries = entriesByScope.values.flatMap(\.values)
        entriesByScope.removeAll()
        for entry in allEntries {
            entry.cancel()
        }
        publishScopeCounts()
    }

    public func activeCount() -> Int {
        entriesByScope.values.reduce(0) { $0 + $1.count }
    }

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
