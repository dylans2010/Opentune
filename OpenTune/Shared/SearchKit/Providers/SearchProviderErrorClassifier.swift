import Foundation
import OpenTuneCore

/// Coarse failure taxonomy for provider errors, grouped by what the engine
/// can do about them.
enum SearchProviderFailureClass: String, Sendable, CaseIterable {
    /// No route to the host — retry only once connectivity returns.
    case connectivity
    /// Server asked us to back off; retryable after the suggested delay.
    case throttled
    /// Credentials missing or expired — a retry without re-auth is pointless.
    case authentication
    /// The resource does not exist — permanent for this request.
    case missing
    /// Server-side fault — transient, worth one retry with backoff.
    case serverFault
    /// Response we could not parse — permanent until the parser changes.
    case malformed
    /// The provider cannot serve this request (e.g. no stream) — permanent.
    case unsupported
    /// The caller cancelled — never retried, never counted as a failure.
    case cancelled
    /// Anything unclassifiable.
    case unknown
}

struct SearchProviderFailureAssessment: Sendable {
    var failureClass: SearchProviderFailureClass
    var isRetryable: Bool
    var suggestedDelay: Duration?
    /// Whether repeated occurrences should park the provider.
    var parksProvider: Bool
}

enum SearchProviderErrorClassifier {
    static func classify(_ error: any Error) -> SearchProviderFailureAssessment {
        classify(StructuredNetworkError.from(error))
    }

    static func classify(_ error: StructuredNetworkError) -> SearchProviderFailureAssessment {
        switch error {
        case .offline:
            return SearchProviderFailureAssessment(
                failureClass: .connectivity, isRetryable: false, suggestedDelay: nil, parksProvider: false)
        case .timeout:
            return SearchProviderFailureAssessment(
                failureClass: .serverFault, isRetryable: true, suggestedDelay: .milliseconds(300), parksProvider: true)
        case let .rateLimited(retryAfterSeconds):
            return SearchProviderFailureAssessment(
                failureClass: .throttled, isRetryable: true,
                suggestedDelay: retryAfterSeconds.map { .seconds(max($0, 1)) }, parksProvider: true)
        case .unauthorized:
            return SearchProviderFailureAssessment(
                failureClass: .authentication, isRetryable: false, suggestedDelay: nil, parksProvider: false)
        case .notFound:
            return SearchProviderFailureAssessment(
                failureClass: .missing, isRetryable: false, suggestedDelay: nil, parksProvider: false)
        case let .serverError(statusCode):
            let retryable = (500...599).contains(statusCode)
            return SearchProviderFailureAssessment(
                failureClass: .serverFault, isRetryable: retryable,
                suggestedDelay: retryable ? SearchProviderRateLimiter.backoffDelay(forAttempt: 0) : nil,
                parksProvider: retryable)
        case .decodingFailed:
            return SearchProviderFailureAssessment(
                failureClass: .malformed, isRetryable: false, suggestedDelay: nil, parksProvider: false)
        case .unplayable, .noStream:
            return SearchProviderFailureAssessment(
                failureClass: .unsupported, isRetryable: false, suggestedDelay: nil, parksProvider: false)
        case .cancelled:
            return SearchProviderFailureAssessment(
                failureClass: .cancelled, isRetryable: false, suggestedDelay: nil, parksProvider: false)
        case .unknown:
            return SearchProviderFailureAssessment(
                failureClass: .unknown, isRetryable: false, suggestedDelay: nil, parksProvider: false)
        }
    }
}
