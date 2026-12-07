import Foundation
import AEFoundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// One HTTP range response, already validated against the request.
public struct AEHTTPRangeResponse: Sendable, Hashable {
    public var data: Data
    public var totalLength: Int64?
    public var etag: String?
    public var statusCode: Int
    public var returnedRange: ClosedRange<Int64>?

    public init(
        data: Data,
        totalLength: Int64? = nil,
        etag: String? = nil,
        statusCode: Int = 200,
        returnedRange: ClosedRange<Int64>? = nil
    ) {
        self.data = data
        self.totalLength = totalLength
        self.etag = etag
        self.statusCode = statusCode
        self.returnedRange = returnedRange
    }
}

/// Range transport for progressive `.ae` playback over HTTP.
///
/// It issues real `Range` requests, honours `If-Range`/ETag, retries transient failures with
/// exponential backoff and refuses to silently accept a full-body `200` as if it were the requested
/// slice. A custom `URLSession` can be injected (tests use a `URLProtocol` stub).
public struct AEHTTPRangeFetcher: Sendable {
    public var maximumRetries: Int
    public var retryBaseDelayMilliseconds: Int
    public var timeoutSeconds: Double

    private let session: URLSession

    public init(
        session: URLSession? = nil,
        maximumRetries: Int = 3,
        retryBaseDelayMilliseconds: Int = 250,
        timeoutSeconds: Double = 30
    ) {
        if let session {
            self.session = session
        } else {
            let configuration = URLSessionConfiguration.ephemeral
            configuration.timeoutIntervalForRequest = timeoutSeconds
            configuration.timeoutIntervalForResource = max(60, timeoutSeconds * 4)
            configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
            configuration.httpShouldUsePipelining = true
            self.session = URLSession(configuration: configuration)
        }
        self.maximumRetries = max(0, maximumRetries)
        self.retryBaseDelayMilliseconds = max(0, retryBaseDelayMilliseconds)
        self.timeoutSeconds = timeoutSeconds
    }

    /// Fetches an inclusive byte range.
    public func fetch(
        url: URL,
        range: ClosedRange<Int64>,
        etag: String? = nil
    ) async throws(AEError) -> AEHTTPRangeResponse {
        guard range.lowerBound >= 0, range.upperBound >= range.lowerBound else {
            throw .invalid("Invalid byte range \(range).")
        }
        var attempt = 0
        var lastError: AEError?
        while attempt <= maximumRetries {
            if attempt > 0 {
                let delay = retryBaseDelayMilliseconds * (1 << min(attempt - 1, 6))
                try? await Task.sleep(for: .milliseconds(delay))
            }
            if Task.isCancelled { throw .cancelled() }
            do {
                return try await perform(url: url, range: range, etag: etag)
            } catch {
                lastError = error
                switch error.code {
                case .invalidArgument, .unsupportedFormat, .cancelled:
                    throw error
                default:
                    attempt += 1
                }
            }
        }
        throw lastError ?? .io("The range request failed.", url: url)
    }

    // MARK: Request

    private func perform(
        url: URL,
        range: ClosedRange<Int64>,
        etag: String?
    ) async throws(AEError) -> AEHTTPRangeResponse {
        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.setValue("bytes=\(range.lowerBound)-\(range.upperBound)", forHTTPHeaderField: "Range")
        request.setValue("identity", forHTTPHeaderField: "Accept-Encoding")
        if let etag, !etag.isEmpty {
            request.setValue(etag, forHTTPHeaderField: "If-Range")
        }

        let result: (Data, URLResponse)
        do {
            result = try await session.data(for: request)
        } catch is CancellationError {
            throw .cancelled()
        } catch {
            throw .io("The network request failed.", url: url)
        }

        let data = result.0
        let response = result.1
        guard let http = response as? HTTPURLResponse else {
            throw .io("The response was not HTTP.", url: url)
        }
        let total = Self.contentLength(from: http)
        let etagValue = http.value(forHTTPHeaderField: "ETag")

        switch http.statusCode {
        case 206:
            let returned = Self.contentRange(from: http)
            let expected = Int(range.upperBound - range.lowerBound + 1)
            guard data.count <= expected, data.count > 0 else {
                throw AEError(
                    code: .integrityFailure,
                    message: "Range response length \(data.count) does not fit the request.",
                    context: ["url": url.lastPathComponent, "status": "\(http.statusCode)"]
                )
            }
            return AEHTTPRangeResponse(
                data: data,
                totalLength: total,
                etag: etagValue,
                statusCode: 206,
                returnedRange: returned ?? range
            )
        case 200:
            // The server ignored Range and returned the whole body. Accept only when the whole body
            // actually covers the requested slice, and slice it explicitly.
            guard let total, Int64(data.count) == total,
                  range.upperBound < Int64(data.count)
            else {
                throw AEError(
                    code: .capabilityUnavailable,
                    message: "The server did not honour the byte range request.",
                    context: ["status": "200", "url": url.lastPathComponent]
                )
            }
            let start = Int(range.lowerBound)
            let end = Int(range.upperBound) + 1
            guard end <= data.count else {
                throw .io("The full response is shorter than the requested range.", url: url)
            }
            return AEHTTPRangeResponse(
                data: data.subdata(in: start..<end),
                totalLength: total,
                etag: etagValue,
                statusCode: 200,
                returnedRange: range
            )
        case 416:
            throw AEError(
                code: .limitExceeded,
                message: "The requested range is not satisfiable for this resource.",
                context: ["total": total.map(String.init) ?? "unknown"]
            )
        case 429, 500...599:
            throw AEError(
                code: .ioFailure,
                message: "Transient server failure \(http.statusCode).",
                context: ["status": "\(http.statusCode)"]
            )
        default:
            throw AEError(
                code: .ioFailure,
                message: "Unexpected HTTP status \(http.statusCode).",
                context: ["status": "\(http.statusCode)"]
            )
        }
    }

    // MARK: Header parsing

    static func contentLength(from response: HTTPURLResponse) -> Int64? {
        if let value = response.value(forHTTPHeaderField: "Content-Range"),
           let total = parseContentRange(value)?.total {
            return total
        }
        if let value = response.value(forHTTPHeaderField: "Content-Length"), let length = Int64(value), length >= 0 {
            return length
        }
        return nil
    }

    static func contentRange(from response: HTTPURLResponse) -> ClosedRange<Int64>? {
        guard let value = response.value(forHTTPHeaderField: "Content-Range") else { return nil }
        guard let parsed = parseContentRange(value), let range = parsed.range else { return nil }
        return range
    }

    /// Parses `bytes 0-1023/4096` (and `bytes */4096` for 416 responses).
    public static func parseContentRange(_ value: String) -> (range: ClosedRange<Int64>?, total: Int64?)? {
        let trimmed = value.trimmingCharacters(in: .whitespaces)
        guard trimmed.lowercased().hasPrefix("bytes ") else { return nil }
        let body = trimmed.dropFirst("bytes ".count)
        let parts = body.split(separator: "/", maxSplits: 1, omittingEmptySubsequences: false)
        guard parts.count == 2 else { return nil }
        let rangePart = String(parts[0])
        let totalPart = String(parts[1])
        let total = totalPart == "*" ? nil : Int64(totalPart)
        if rangePart == "*" { return (nil, total) }
        let bounds = rangePart.split(separator: "-", maxSplits: 1, omittingEmptySubsequences: false)
        guard bounds.count == 2,
              let start = Int64(bounds[0]),
              let end = Int64(bounds[1]),
              start >= 0, end >= start
        else { return nil }
        return (start...end, total)
    }
}
