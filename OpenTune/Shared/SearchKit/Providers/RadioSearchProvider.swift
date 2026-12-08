import Foundation
import OpenTuneCore

struct RadioSearchProvider: SearchProvider {
    static let maximumStations = 40

    let id: SearchSourceID = .radio
    let capabilities: SearchProviderCapabilities = [.radio]
    let requiresNetwork = true

    private let service: RadioService

    init(service: RadioService = .shared) {
        self.service = service
    }

    func search(_ request: SearchProviderRequest) async throws -> SearchProviderPage {
        guard request.wantsRadio else { return .empty }
        let content = request.query.contentText.trimmingCharacters(in: .whitespacesAndNewlines)
        let text = content.isEmpty ? request.trimmedRemoteText : content
        guard !text.isEmpty else { return .empty }
        let limit = min(max(request.limit, 1), Self.maximumStations)
        do {
            let stations = try await service.search(text: text, filter: RadioFilter(limit: limit))
            try Task.checkCancellation()
            let candidates = stations.prefix(limit).enumerated().map { index, station in
                SearchCandidate(entity: SearchEntity(radioStation: station), source: .radio, providerRank: index)
            }
            return SearchProviderPage(candidates: candidates, continuation: nil)
        } catch {
            if Task.isCancelled { throw StructuredNetworkError.cancelled }
            if let failure = Self.failure(for: error) { throw failure }
            return .empty
        }
    }

    private static func failure(for error: any Error) -> StructuredNetworkError? {
        guard let catalogError = error as? RadioCatalogError else { return StructuredNetworkError.from(error) }
        switch catalogError {
        case .offline:
            return .offline
        case let .server(status):
            switch status {
            case 429: return .rateLimited(retryAfterSeconds: nil)
            case 408: return .timeout
            case 404: return .notFound
            default: return .serverError(statusCode: status)
            }
        case .invalidResponse, .malformed:
            return .decodingFailed("radio")
        case .noStations:
            return nil
        }
    }
}
