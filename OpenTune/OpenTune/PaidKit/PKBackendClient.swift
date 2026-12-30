import Foundation

/// Network client for PaidKit Edge Functions. Uses only the Supabase
/// publishable anon key plus the signed-in user's Auth0 ID token.
actor PKBackendClient {
    private let configuration: PKConfiguration
    private let session: URLSession
    private let decoder: JSONDecoder
    private let encoder: JSONEncoder

    init(configuration: PKConfiguration = .shared) {
        self.configuration = configuration
        let sessionConfiguration = URLSessionConfiguration.ephemeral
        sessionConfiguration.timeoutIntervalForRequest = 20
        sessionConfiguration.timeoutIntervalForResource = 40
        sessionConfiguration.requestCachePolicy = .reloadIgnoringLocalCacheData
        self.session = URLSession(configuration: sessionConfiguration)
        self.decoder = PKCoders.makeDecoder()
        self.encoder = PKCoders.makeEncoder()
    }

    private struct PlansEnvelope: Decodable {
        let ok: Bool?
        let plans: [PKPlan]
        let freePlan: PKPlan?
        enum CodingKeys: String, CodingKey {
            case ok, plans
            case freePlan = "free_plan"
        }
    }

    private struct ErrorEnvelope: Decodable {
        struct Body: Decodable {
            let code: String
            let message: String
        }
        let error: Body?
    }

    func fetchPlans() async throws -> PKPlanCatalog {
        var request = URLRequest(url: configuration.functionURL(PKConstants.Functions.getPlans))
        request.httpMethod = "GET"
        addHeaders(&request, token: nil)
        let data = try await perform(request)
        guard let envelope = try? decoder.decode(PlansEnvelope.self, from: data) else {
            throw PKError.decoding
        }
        let plans = envelope.plans.sorted { ($0.displayPriority, $0.name) < ($1.displayPriority, $1.name) }
        return PKPlanCatalog(plans: plans, freePlan: envelope.freePlan ?? plans.first(where: { $0.isFree }))
    }

    func fetchEntitlements(token: String) async throws -> PKEntitlementStateResponse {
        var request = URLRequest(url: configuration.functionURL(PKConstants.Functions.getEntitlements))
        request.httpMethod = "POST"
        addHeaders(&request, token: token)
        request.httpBody = try? encoder.encode(["client": "ios"])
        let data = try await perform(request)
        do {
            return try decoder.decode(PKEntitlementStateResponse.self, from: data)
        } catch {
            throw PKError.decoding
        }
    }

    func redeem(request activation: PKActivationRequest, normalizedKey: String, token: String) async throws -> PKActivationResponse {
        var request = URLRequest(url: configuration.functionURL(PKConstants.Functions.redeemKey))
        request.httpMethod = "POST"
        addHeaders(&request, token: token)
        request.setValue(activation.idempotencyKey, forHTTPHeaderField: "x-idempotency-key")
        request.httpBody = try? encoder.encode([
            "key": normalizedKey,
            "idempotencyKey": activation.idempotencyKey,
        ])
        let data: Data
        do {
            data = try await perform(request)
        } catch PKError.server(let code, _) {
            throw mapRedeemError(code)
        } catch let error as PKError {
            throw mapTransportError(error)
        }
        do {
            return try decoder.decode(PKActivationResponse.self, from: data)
        } catch {
            throw PKActivationError.temporaryBackendFailure
        }
    }

    // MARK: - Patreon

    private func patreonAction(_ action: String, token: String) async throws -> Data {
        var request = URLRequest(url: configuration.functionURL(PKConstants.Functions.patreonLink))
        request.httpMethod = "POST"
        addHeaders(&request, token: token)
        request.httpBody = try? encoder.encode(["action": action])
        return try await perform(request)
    }

    func fetchPatreonStatus(token: String) async throws -> PKPatreonStatus {
        let data = try await patreonAction("status", token: token)
        do {
            return try decoder.decode(PKPatreonStatus.self, from: data)
        } catch {
            throw PKError.decoding
        }
    }

    func startPatreonConnect(token: String) async throws -> PKPatreonConnectResponse {
        let data = try await patreonAction("connect", token: token)
        do {
            return try decoder.decode(PKPatreonConnectResponse.self, from: data)
        } catch {
            throw PKError.decoding
        }
    }

    func refreshPatreonMembership(token: String) async throws -> (PKPatreonStatus, PKPatreonReconcile?) {
        let data = try await patreonAction("refresh", token: token)
        do {
            let status = try decoder.decode(PKPatreonStatus.self, from: data)
            let envelope = try? decoder.decode(PKPatreonRefreshEnvelope.self, from: data)
            return (status, envelope?.reconcile)
        } catch {
            throw PKError.decoding
        }
    }

    func disconnectPatreon(token: String) async throws -> PKPatreonStatus {
        let data = try await patreonAction("disconnect", token: token)
        do {
            return try decoder.decode(PKPatreonStatus.self, from: data)
        } catch {
            throw PKError.decoding
        }
    }

    private func addHeaders(_ request: inout URLRequest, token: String?) {
        request.setValue(configuration.supabaseAnonKey, forHTTPHeaderField: "apikey")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        if let token, !token.isEmpty {
            request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        }
    }

    private func perform(_ request: URLRequest) async throws -> Data {
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: request)
        } catch let error as URLError where error.code == .cancelled {
            throw PKError.network
        } catch {
            throw PKError.network
        }
        guard let http = response as? HTTPURLResponse else { throw PKError.invalidResponse }
        if (200..<300).contains(http.statusCode) { return data }
        let body = try? decoder.decode(ErrorEnvelope.self, from: data)
        switch http.statusCode {
        case 401: throw PKError.unauthorized
        case 403: throw PKError.forbidden
        case 429: throw PKError.rateLimited
        case 400...499:
            if let body { throw PKError.server(code: body.error?.code ?? "REQUEST_FAILED", message: body.error?.message ?? "Request failed.") }
            throw PKError.invalidResponse
        default: throw PKError.temporaryBackendFailure
        }
    }

    private func mapTransportError(_ error: PKError) -> PKActivationError {
        switch error {
        case .network: return .networkFailure
        case .rateLimited: return .rateLimited
        case .authenticationRequired, .unauthorized: return .authenticationRequired
        case .featureDisabled, .notConfigured: return .paidPlansUnavailable
        default: return .temporaryBackendFailure
        }
    }

    private func mapRedeemError(_ code: String) -> PKActivationError {
        switch code {
        case "INVALID_KEY", "MALFORMED_KEY": return .invalidKey
        case "KEY_EXPIRED": return .expiredKey
        case "KEY_ALREADY_REDEEMED": return .alreadyRedeemed
        case "KEY_REVOKED": return .revokedKey
        case "KEY_DISABLED": return .disabledKey
        case "ACCOUNT_RESTRICTED": return .accountRestricted
        case "REDEMPTION_LIMIT_REACHED": return .redemptionLimitReached
        case "CONFLICTING_MEMBERSHIP": return .conflictingMembership
        case "PLAN_UNAVAILABLE": return .planUnavailable
        case "AUTHENTICATION_REQUIRED": return .authenticationRequired
        case "RATE_LIMITED": return .rateLimited
        case "BACKEND_UNAVAILABLE", "TEMPORARY_BACKEND_FAILURE": return .temporaryBackendFailure
        default: return .temporaryBackendFailure
        }
    }
}
