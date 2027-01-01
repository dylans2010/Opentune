import Foundation

struct EmptyAdminBody: Encodable, Sendable {}

enum AdminAPIError: LocalizedError {
    case notSignedIn
    case invalidURL
    case network
    case invalidResponse
    case server(status: Int, code: String, message: String)

    var errorDescription: String? {
        switch self {
        case .notSignedIn:
            return "Sign in with an administrator account first."
        case .invalidURL:
            return "The Management API address is not valid."
        case .network:
            return "Could not reach Listenify. Check your connection and try again."
        case .invalidResponse:
            return "Listenify returned an unexpected response."
        case .server(_, let code, let message):
            return "\(message) (\(code))"
        }
    }
}

private struct AdminErrorEnvelope: Decodable {
    struct Body: Decodable {
        let code: String?
        let message: String?
    }
    let error: Body?
    let message: String?
    let code: String?
}

/// Native HTTPS client for the versioned PaidKit Management API. Uses URLSession
/// and the operator's Supabase access token only. No service-role key is present.
actor AdminAPIClient {
    private let configuration: AdminConfiguration
    private let session: URLSession
    private let decoder: JSONDecoder
    private let encoder: JSONEncoder
    private var accessToken: String?

    init(configuration: AdminConfiguration = .current) {
        self.configuration = configuration
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 25
        config.timeoutIntervalForResource = 60
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        self.session = URLSession(configuration: config)
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        self.decoder = decoder
        self.encoder = JSONEncoder()
    }

    func setAccessToken(_ token: String?) {
        accessToken = token
    }

    func get<T: Decodable & Sendable>(_ path: String, query: [String: String] = [:]) async throws -> T {
        try await send(method: "GET", path: path, query: query, bodyData: nil, idempotencyKey: nil, stepUpToken: nil)
    }

    func post<T: Decodable & Sendable>(_ path: String, body: [String: String] = [:], idempotencyKey: String? = nil, stepUpToken: String? = nil) async throws -> T {
        let data = body.isEmpty ? nil : try encoder.encode(body)
        return try await send(method: "POST", path: path, query: [:], bodyData: data, idempotencyKey: idempotencyKey, stepUpToken: stepUpToken)
    }

    /// POSTs an arbitrary JSON body to a dedicated versioned Edge Function
    /// (for example `watch-face-templates`) using the administrator's Supabase
    /// session token. No service-role key is used.
    func postFunction<T: Decodable & Sendable>(function: String, path: String, bodyData: Data) async throws -> T {
        guard let token = accessToken, !token.isEmpty else { throw AdminAPIError.notSignedIn }
        let base = configuration.functionURL(function)
        let normalized = path.hasPrefix("/") ? path : "/\(path)"
        guard let url = URL(string: base.absoluteString + normalized) else {
            throw AdminAPIError.invalidURL
        }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue(configuration.anonKey, forHTTPHeaderField: "apikey")
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = bodyData
        return try await execute(request)
    }

    /// Uploads bytes to a short-lived Supabase Storage signed upload URL
    /// returned by the admin Edge Function. The signed URL already carries its
    /// own token; no service-role credential is involved.
    func upload(_ data: Data, to url: URL, contentType: String) async throws {
        var request = URLRequest(url: url)
        request.httpMethod = "PUT"
        request.setValue(contentType, forHTTPHeaderField: "Content-Type")
        request.setValue("true", forHTTPHeaderField: "x-upsert")
        request.httpBody = data
        let dataResponse: Data
        let response: URLResponse
        do {
            (dataResponse, response) = try await session.data(for: request)
        } catch {
            throw AdminAPIError.network
        }
        guard let http = response as? HTTPURLResponse else { throw AdminAPIError.invalidResponse }
        guard (200..<300).contains(http.statusCode) else {
            if let envelope = try? decoder.decode(AdminErrorEnvelope.self, from: dataResponse) {
                let code = envelope.error?.code ?? envelope.code ?? "UPLOAD_FAILED"
                let message = envelope.error?.message ?? envelope.message ?? "The file upload failed."
                throw AdminAPIError.server(status: http.statusCode, code: code, message: message)
            }
            throw AdminAPIError.server(status: http.statusCode, code: "UPLOAD_FAILED", message: "The file upload failed.")
        }
    }

    // MARK: Private

    private func send<T: Decodable & Sendable>(
        method: String,
        path: String,
        query: [String: String],
        bodyData: Data?,
        idempotencyKey: String?,
        stepUpToken: String?
    ) async throws -> T {
        guard let token = accessToken, !token.isEmpty else { throw AdminAPIError.notSignedIn }
        guard var components = URLComponents(url: configuration.apiBaseURL, resolvingAgainstBaseURL: false) else {
            throw AdminAPIError.invalidURL
        }
        let basePath = components.percentEncodedPath
        let normalized = path.hasPrefix("/") ? path : "/\(path)"
        components.percentEncodedPath = basePath + normalized
        if !query.isEmpty {
            components.queryItems = query.keys.sorted().map { URLQueryItem(name: $0, value: query[$0]) }
        }
        guard let url = components.url else { throw AdminAPIError.invalidURL }
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.setValue(configuration.anonKey, forHTTPHeaderField: "apikey")
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        if bodyData != nil {
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = bodyData
        }
        if let idempotencyKey { request.setValue(idempotencyKey, forHTTPHeaderField: "Idempotency-Key") }
        if let stepUpToken { request.setValue(stepUpToken, forHTTPHeaderField: "X-PK-Step-Up-Token") }
        return try await execute(request)
    }

    private func execute<T: Decodable & Sendable>(_ request: URLRequest) async throws -> T {
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: request)
        } catch {
            throw AdminAPIError.network
        }
        guard let http = response as? HTTPURLResponse else { throw AdminAPIError.invalidResponse }
        guard (200..<300).contains(http.statusCode) else {
            if let envelope = try? decoder.decode(AdminErrorEnvelope.self, from: data) {
                let code = envelope.error?.code ?? envelope.code ?? "REQUEST_FAILED"
                let message = envelope.error?.message ?? envelope.message ?? "Request failed."
                throw AdminAPIError.server(status: http.statusCode, code: code, message: message)
            }
            throw AdminAPIError.server(status: http.statusCode, code: "REQUEST_FAILED", message: "Request failed.")
        }
        do {
            return try decoder.decode(T.self, from: data)
        } catch {
            throw AdminAPIError.invalidResponse
        }
    }
}
