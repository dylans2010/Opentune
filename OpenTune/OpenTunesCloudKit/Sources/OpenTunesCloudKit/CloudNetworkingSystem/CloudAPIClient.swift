import Foundation

/// One authenticated request to the OpenTunes cloud API.
public struct CloudAPIRequest: Sendable {
    public enum Method: String, Sendable {
        case get = "GET"
        case post = "POST"
        case patch = "PATCH"
        case delete = "DELETE"
    }

    public var method: Method
    public var path: String
    public var query: [String: String]
    public var body: Data?
    public var idempotencyKey: String?
    public var timeout: TimeInterval

    public init(
        method: Method,
        path: String,
        query: [String: String] = [:],
        body: Data? = nil,
        idempotencyKey: String? = nil,
        timeout: TimeInterval = 30
    ) {
        self.method = method
        self.path = path
        self.query = query
        self.body = body
        self.idempotencyKey = idempotencyKey
        self.timeout = timeout
    }
}

/// Retry policy for transient failures. Mutations always carry an
/// idempotency key, so replaying them after a timeout is safe.
public struct CloudRetryPolicy: Sendable {
    public var maxAttempts: Int
    public var baseDelay: TimeInterval
    public var maxDelay: TimeInterval

    public init(maxAttempts: Int = 4, baseDelay: TimeInterval = 0.5, maxDelay: TimeInterval = 8) {
        self.maxAttempts = max(1, maxAttempts)
        self.baseDelay = max(0, baseDelay)
        self.maxDelay = max(self.baseDelay, maxDelay)
    }

    func delay(forAttempt attempt: Int) -> TimeInterval {
        let exponent = Double(max(0, attempt - 1))
        return min(maxDelay, baseDelay * pow(2, exponent))
    }
}

/// Authenticated JSON client for the trusted Vercel backend.
public actor CloudAPIClient {
    public let baseURL: URL

    private let tokenProvider: any CloudTokenProviding
    private let session: URLSession
    private let retryPolicy: CloudRetryPolicy
    private var deviceID: DeviceID?

    public init(
        baseURL: URL,
        tokenProvider: any CloudTokenProviding,
        session: URLSession = .shared,
        retryPolicy: CloudRetryPolicy = CloudRetryPolicy()
    ) {
        self.baseURL = baseURL
        self.tokenProvider = tokenProvider
        self.session = session
        self.retryPolicy = retryPolicy
    }

    public func setDeviceID(_ deviceID: DeviceID) {
        self.deviceID = deviceID
    }

    public func send<Response: Decodable & Sendable>(
        _ request: CloudAPIRequest,
        as type: Response.Type
    ) async throws -> Response {
        let data = try await perform(request)
        if data.isEmpty, let empty = EmptyCloudResponse() as? Response {
            return empty
        }
        return try CloudCoding.decode(type, from: data)
    }

    @discardableResult
    public func send(_ request: CloudAPIRequest) async throws -> Data {
        try await perform(request)
    }

    // MARK: - Transport

    private func perform(_ request: CloudAPIRequest) async throws -> Data {
        let token = try await tokenProvider.currentIDToken()
        var lastError: CloudError = .network

        for attempt in 1...retryPolicy.maxAttempts {
            do {
                return try await sendOnce(request, token: token)
            } catch let error as CloudError {
                lastError = error
                guard error.isRetryable, attempt < retryPolicy.maxAttempts else { throw error }
                try? await Task.sleep(for: .seconds(retryPolicy.delay(forAttempt: attempt)))
            } catch is CancellationError {
                throw CloudError.network
            } catch {
                lastError = .network
                guard attempt < retryPolicy.maxAttempts else { break }
                try? await Task.sleep(for: .seconds(retryPolicy.delay(forAttempt: attempt)))
            }
        }
        throw lastError
    }

    private func sendOnce(_ request: CloudAPIRequest, token: String) async throws -> Data {
        guard var components = URLComponents(url: baseURL, resolvingAgainstBaseURL: false) else {
            throw CloudError.notConfigured
        }
        let trimmedBase = components.path.hasSuffix("/") ? String(components.path.dropLast()) : components.path
        components.path = trimmedBase + (request.path.hasPrefix("/") ? request.path : "/" + request.path)
        if !request.query.isEmpty {
            components.queryItems = request.query
                .sorted { $0.key < $1.key }
                .map { URLQueryItem(name: $0.key, value: $0.value) }
        }
        guard let url = components.url else { throw CloudError.notConfigured }

        var urlRequest = URLRequest(url: url, timeoutInterval: request.timeout)
        urlRequest.httpMethod = request.method.rawValue
        urlRequest.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        urlRequest.setValue("application/json", forHTTPHeaderField: "Accept")
        if let deviceID {
            urlRequest.setValue(deviceID.rawValue, forHTTPHeaderField: "X-OpenTunes-Device")
        }
        if let key = request.idempotencyKey {
            urlRequest.setValue(key, forHTTPHeaderField: "Idempotency-Key")
        }
        if let body = request.body {
            urlRequest.httpBody = body
            urlRequest.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }

        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: urlRequest)
        } catch {
            throw CloudError.network
        }

        guard let http = response as? HTTPURLResponse else {
            throw CloudError.network
        }

        guard (200..<300).contains(http.statusCode) else {
            throw Self.mapError(status: http.statusCode, data: data)
        }
        return data
    }

    private struct ErrorEnvelope: Decodable {
        struct Body: Decodable {
            var code: String?
            var message: String?
        }
        var error: Body?
    }

    static func mapError(status: Int, data: Data) -> CloudError {
        let envelope = try? CloudCoding.makeDecoder().decode(ErrorEnvelope.self, from: data)
        let code = envelope?.error?.code
        let message = envelope?.error?.message?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""

        switch status {
        case 401:
            return .unauthenticated
        case 403:
            return code == "session-revoked" || code == "device-revoked" ? .sessionRevoked : .permissionDenied
        case 404:
            return .notFound(message)
        case 409:
            return .conflict(message)
        case 410:
            return .operationExpired
        case 412:
            return .sessionRevoked
        case 423:
            return .permissionDenied
        case 400, 405, 413, 422:
            return .invalidPayload(message)
        case 429:
            return .rateLimited(retryAfterSeconds: nil)
        default:
            return .server(status: status, code: code)
        }
    }
}

/// Decodes an empty 2xx body when a route has nothing to return.
public struct EmptyCloudResponse: Decodable, Sendable {
    public init() {}
}

/// Route paths for the trusted backend. Kept in one place so app code never
/// hand-writes URLs.
public enum CloudAPIRoutes {
    public static let bootstrap = "/api/account/bootstrap"
    public static let profile = "/api/account/profile"
    public static let accountSnapshot = "/api/account/snapshot"
    public static let restore = "/api/account/restore"
    public static let migrate = "/api/account/migrate"
    public static let linkAccount = "/api/account/link"
    public static let deleteAccount = "/api/account"

    public static let firebaseToken = "/api/auth/firebase-token"
    public static let refreshSession = "/api/auth/session/refresh"
    public static let revokeSession = "/api/auth/session/revoke"

    public static let devices = "/api/devices"
    public static let registerDevice = "/api/devices/register"
    public static let revokeOtherDevices = "/api/devices/revoke-others"
    public static func device(_ id: DeviceID) -> String { "/api/devices/\(id.rawValue)" }
    public static func revokeDevice(_ id: DeviceID) -> String { "/api/devices/\(id.rawValue)/revoke" }

    public static let syncChanges = "/api/sync/changes"
    public static let syncBatch = "/api/sync/batch"
    public static let syncStatus = "/api/sync/status"

    public static let intelligenceEvents = "/api/intelligence/events"
    public static let intelligenceSnapshot = "/api/intelligence/snapshot"
    public static let intelligenceRecompute = "/api/intelligence/recompute"

    public static let playbackCommand = "/api/playback/command"
    public static let playbackHandoff = "/api/playback/handoff"

    public static let backups = "/api/backups"
}
