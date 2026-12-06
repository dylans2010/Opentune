import Foundation

/// Uploads durable listening events to the account's cloud pipeline.
///
/// The ingestor owns durability and deduplication; the uploader only marks an
/// event delivered once the backend has accepted it or reported it as a
/// duplicate (both mean the account already has it).
public actor ListeningEventUploader {
    private let accountID: OpenTunesUserID
    private let deviceID: DeviceID
    private let ingestor: ListeningEventIngestor
    private let client: CloudAPIClient

    public init(
        accountID: OpenTunesUserID,
        deviceID: DeviceID,
        ingestor: ListeningEventIngestor,
        client: CloudAPIClient
    ) {
        self.accountID = accountID
        self.deviceID = deviceID
        self.ingestor = ingestor
        self.client = client
    }

    /// Uploads one batch. Returns the number of events the account now owns.
    @discardableResult
    public func uploadPending(limit: Int = 200) async throws -> Int {
        let events = await ingestor.pendingEvents(limit: limit)
        guard !events.isEmpty else { return 0 }

        let envelopes = events.map { event -> IntelligenceEventEnvelope in
            let payload = (try? CloudCoding.encode(event)) ?? Data()
            return IntelligenceEventEnvelope(
                id: event.id,
                type: event.kind.rawValue,
                occurredAt: event.occurredAt,
                deviceID: deviceID,
                payload: payload
            )
        }

        let body = try CloudCoding.encode(IntelligenceEventsRequest(events: envelopes))
        let request = CloudAPIRequest(
            method: .post,
            path: CloudAPIRoutes.intelligenceEvents,
            body: body,
            idempotencyKey: "events-\(accountID.rawValue)-\(events.map(\.id).sorted().joined(separator: ","))"
        )
        let response: IntelligenceEventsResponse = try await client.send(request, as: IntelligenceEventsResponse.self)

        let delivered = response.acceptedIDs + response.duplicateIDs
        try await ingestor.markUploaded(delivered)
        return delivered.count
    }
}
