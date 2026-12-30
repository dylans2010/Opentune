import Foundation

/// Production `WLRETransport` backed by the app's one authoritative
/// `WSESessionManager`. The replication engine never owns or replaces the
/// `WCSession` delegate; it is a client of the existing router.
@MainActor
final class WLREWatchConnectivityTransport: WLRETransport {
    private let session: WSESessionManager

    init(session: WSESessionManager = .shared) {
        self.session = session
    }

    func sendUserInfo(_ envelope: WLRETransportEnvelope) async throws {
        try session.sendWLREUserInfo(envelope)
    }

    func sendFile(at url: URL, envelope: WLRETransportEnvelope, fileExtension: String) async throws {
        let metadata = try WLREEnvelopeCodec.fileMetadata(for: envelope, fileExtension: fileExtension)
        try session.transferWLREFile(at: url, metadata: metadata, operationID: envelope.operationID)
    }

    func sendApplicationContext(_ envelope: WLRETransportEnvelope) async throws {
        try session.updateWLREApplicationContext(envelope)
    }

    func outstandingOperationIDs() async -> Set<UUID> {
        session.outstandingWLREOperationIDs()
    }

    func cancelFileTransfers(operationIDs: Set<UUID>) async {
        session.cancelWLREFileTransfers(operationIDs: operationIDs)
    }
}
