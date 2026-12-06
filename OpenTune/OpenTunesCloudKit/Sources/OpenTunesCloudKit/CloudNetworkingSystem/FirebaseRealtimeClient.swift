import Foundation

/// Firebase Realtime Database configuration for live presence and playback.
public struct FirebaseRealtimeConfiguration: Sendable {
    /// e.g. `https://opentune-social-app-default-rtdb.firebaseio.com`
    public var databaseURL: URL

    public init(databaseURL: URL) {
        self.databaseURL = databaseURL
    }
}

/// A decoded Realtime Database value that can be merged across patch events.
public enum RealtimeValue: Codable, Sendable, Equatable {
    case null
    case bool(Bool)
    case number(Double)
    case string(String)
    case array([RealtimeValue])
    case object([String: RealtimeValue])

    public init(from decoder: Decoder) throws {
        let single = try decoder.singleValueContainer()
        if single.decodeNil() {
            self = .null
        } else if let value = try? single.decode(Bool.self) {
            self = .bool(value)
        } else if let value = try? single.decode(Double.self) {
            self = .number(value)
        } else if let value = try? single.decode(String.self) {
            self = .string(value)
        } else if let value = try? single.decode([RealtimeValue].self) {
            self = .array(value)
        } else {
            self = .object(try single.decode([String: RealtimeValue].self))
        }
    }

    public func encode(to encoder: Encoder) throws {
        var single = encoder.singleValueContainer()
        switch self {
        case .null: try single.encodeNil()
        case .bool(let value): try single.encode(value)
        case .number(let value): try single.encode(value)
        case .string(let value): try single.encode(value)
        case .array(let value): try single.encode(value)
        case .object(let value): try single.encode(value)
        }
    }

    /// Applies an RTDB `put` event at a relative slash path.
    public func putting(_ value: RealtimeValue, atRelativePath path: String) -> RealtimeValue {
        let components = path.split(separator: "/").map(String.init).filter { !$0.isEmpty }
        return Self.insert(value, at: components, into: self)
    }

    /// Applies an RTDB `patch` event (each key is replaced, siblings kept).
    public func patching(with object: [String: RealtimeValue]) -> RealtimeValue {
        guard case .object(var existing) = self else {
            return .object(object)
        }
        for (key, value) in object {
            existing[key] = value
        }
        return .object(existing)
    }

    private static func insert(_ value: RealtimeValue, at path: [String], into current: RealtimeValue) -> RealtimeValue {
        guard let head = path.first else { return value }
        var object: [String: RealtimeValue]
        if case .object(let existing) = current {
            object = existing
        } else {
            object = [:]
        }
        let tail = Array(path.dropFirst())
        object[head] = insert(value, at: tail, into: object[head] ?? .null)
        return .object(object)
    }
}

/// Direct, authenticated Realtime Database access.
///
/// Writes and reads use the Firebase ID token; security rules enforce account
/// isolation. Live state uses the REST event stream so no polling loop is
/// needed and no Firebase SDK dependency is added to the package.
public actor FirebaseRealtimeClient {
    private let configuration: FirebaseRealtimeConfiguration
    private let tokenProvider: any CloudTokenProviding
    private let session: URLSession

    public init(
        configuration: FirebaseRealtimeConfiguration,
        tokenProvider: any CloudTokenProviding,
        session: URLSession = .shared
    ) {
        self.configuration = configuration
        self.tokenProvider = tokenProvider
        self.session = session
    }

    // MARK: - REST

    public func set<T: Encodable>(_ value: T, at path: String) async throws {
        let data = try CloudCoding.encode(value)
        try await write(data, method: "PUT", path: path, timeout: 20)
    }

    public func remove(at path: String) async throws {
        try await write(nil, method: "DELETE", path: path, timeout: 20)
    }

    public func value<T: Decodable & Sendable>(_ type: T.Type, at path: String) async throws -> T? {
        let data = try await read(path: path)
        if data.isEmpty || data == Data("null".utf8) { return nil }
        return try CloudCoding.decode(type, from: data)
    }

    /// Live updates for one path. Finishes when the caller cancels the stream.
    public func changes(at path: String) -> AsyncThrowingStream<RealtimeValue, Error> {
        AsyncThrowingStream { continuation in
            let task = Task { [configuration, tokenProvider, session] in
                do {
                    var request = try await Self.eventRequest(
                        configuration: configuration,
                        tokenProvider: tokenProvider,
                        path: path
                    )
                    request.timeoutInterval = 300
                    let (bytes, response) = try await session.bytes(for: request)
                    guard let http = response as? HTTPURLResponse, http.statusCode == 200 else {
                        throw CloudError.server(status: (response as? HTTPURLResponse)?.statusCode ?? 0, code: "realtime-stream")
                    }
                    var current: RealtimeValue = .null
                    var eventName = ""
                    for try await line in bytes.lines {
                        if line.hasPrefix("event:") {
                            eventName = String(line.dropFirst(6)).trimmingCharacters(in: .whitespaces)
                            continue
                        }
                        guard line.hasPrefix("data:") else { continue }
                        let payload = String(line.dropFirst(5)).trimmingCharacters(in: .whitespaces)
                        guard let data = payload.data(using: .utf8),
                              let event = try? CloudCoding.makeDecoder().decode(StreamEvent.self, from: data)
                        else { continue }
                        switch eventName {
                        case "put":
                            current = current.putting(event.data ?? .null, atRelativePath: event.path ?? "/")
                        case "patch":
                            if case .object(let patch) = event.data {
                                current = current.patching(with: patch)
                            }
                        case "keep-alive":
                            continue
                        default:
                            continue
                        }
                        continuation.yield(current)
                    }
                    continuation.finish()
                } catch {
                    if !Task.isCancelled {
                        continuation.finish(throwing: error)
                    } else {
                        continuation.finish()
                    }
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    private struct StreamEvent: Decodable {
        var path: String?
        var data: RealtimeValue?
    }

    // MARK: - Transport

    private func read(path: String) async throws -> Data {
        var request = try Self.request(configuration: configuration, path: path)
        request.httpMethod = "GET"
        request.setValue(try await authorizationHeader(), forHTTPHeaderField: "Authorization")
        let (data, response) = try await session.data(for: request)
        try Self.check(response: response, data: data)
        return data
    }

    private func write(_ body: Data?, method: String, path: String, timeout: TimeInterval) async throws {
        var request = try Self.request(configuration: configuration, path: path)
        request.httpMethod = method
        request.timeoutInterval = timeout
        request.setValue(try await authorizationHeader(), forHTTPHeaderField: "Authorization")
        if let body {
            request.httpBody = body
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        let (data, response) = try await session.data(for: request)
        try Self.check(response: response, data: data)
    }

    private func authorizationHeader() async throws -> String {
        "Bearer \(try await tokenProvider.currentIDToken())"
    }

    private static func request(
        configuration: FirebaseRealtimeConfiguration,
        path: String
    ) throws -> URLRequest {
        let trimmed = path.hasPrefix("/") ? String(path.dropFirst()) : path
        let encoded = trimmed
            .split(separator: "/")
            .map { String($0).addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? String($0) }
            .joined(separator: "/")
        guard let url = URL(string: encoded + ".json", relativeTo: configuration.databaseURL) else {
            throw CloudError.notConfigured
        }
        return URLRequest(url: url)
    }

    private static func eventRequest(
        configuration: FirebaseRealtimeConfiguration,
        tokenProvider: any CloudTokenProviding,
        path: String
    ) async throws -> URLRequest {
        var request = try request(configuration: configuration, path: path)
        request.setValue("text/event-stream", forHTTPHeaderField: "Accept")
        request.setValue("no-cache", forHTTPHeaderField: "Cache-Control")
        request.setValue("Bearer \(try await tokenProvider.currentIDToken())", forHTTPHeaderField: "Authorization")
        return request
    }

    private static func check(response: URLResponse, data: Data) throws {
        guard let http = response as? HTTPURLResponse else { throw CloudError.network }
        guard (200..<300).contains(http.statusCode) else {
            throw CloudAPIClient.mapError(status: http.statusCode, data: data)
        }
    }
}
