import Foundation

/// Runs one activation at a time, validates input, and maps backend errors.
@MainActor
final class PKActivationManager {
    private let backend: PKBackendClient
    private let validator = PKActivationValidator()
    private var isSubmitting = false

    init(backend: PKBackendClient) {
        self.backend = backend
    }

    var isBusy: Bool { isSubmitting }

    func activate(rawKey: String, token: String) async throws -> PKActivationResponse {
        guard !isSubmitting else { throw PKActivationError.temporaryBackendFailure }
        let normalized: String
        switch validator.validate(rawKey) {
        case .success(let value): normalized = value
        case .failure(let error): throw error
        }
        isSubmitting = true
        defer { isSubmitting = false }
        let request = PKActivationRequest(key: normalized)
        do {
            let response = try await backend.redeem(request: request, normalizedKey: normalized, token: token)
            PKLogger.info("Activation accepted for plan \(response.plan.id)")
            return response
        } catch let error as PKActivationError {
            PKLogger.info("Activation failed: \(error.title)")
            throw error
        } catch {
            throw PKActivationError.temporaryBackendFailure
        }
    }
}

@MainActor
final class PKExpirationManager {
    private var task: Task<Void, Never>?

    func schedule(expiresAt: Date?, onExpire: @escaping @MainActor () -> Void) {
        task?.cancel()
        task = nil
        guard let expiresAt else { return }
        let delay = expiresAt.timeIntervalSinceNow
        guard delay > 0 else {
            onExpire()
            return
        }
        task = Task { @MainActor in
            try? await Task.sleep(for: .seconds(delay))
            guard !Task.isCancelled else { return }
            onExpire()
        }
    }

    func cancel() {
        task?.cancel()
        task = nil
    }
}

@MainActor
final class PKRevocationManager {
    private(set) var revokedEntitlementIDs: Set<String> = []

    func apply(entitlements: [PKEntitlement]) {
        revokedEntitlementIDs = Set(entitlements.filter { $0.revokedAt != nil }.map(\.id))
    }

    func isRevoked(_ entitlement: PKEntitlement) -> Bool {
        entitlement.revokedAt != nil || revokedEntitlementIDs.contains(entitlement.id)
    }

    func reset() {
        revokedEntitlementIDs.removeAll()
    }
}
