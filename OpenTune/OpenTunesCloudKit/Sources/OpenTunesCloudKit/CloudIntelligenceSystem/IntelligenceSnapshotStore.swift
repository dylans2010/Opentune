import Foundation

/// Keeps the newest accepted snapshot per intelligence system.
///
/// Two rules matter: a snapshot with a revision at or below the accepted one
/// is always rejected (a stale device must never replace newer intelligence),
/// and every payload is integrity-checked before it can replace local state.
public actor IntelligenceSnapshotStore {
    private struct Index: Codable, Sendable {
        var revisions: [String: Int64]
        var updatedAt: [String: Date]
    }

    private let accountID: OpenTunesUserID
    private let paths: CloudPaths
    private let indexURL: URL
    private var index: Index

    public init(accountID: OpenTunesUserID, paths: CloudPaths = CloudPaths()) {
        self.accountID = accountID
        self.paths = paths
        let directory = paths.accountDirectory(accountID)
        self.indexURL = paths.file("intelligence-index.json", in: directory)
        self.index = (try? CloudFileStore.load(Index.self, from: indexURL)) ?? Index(revisions: [:], updatedAt: [:])
    }

    public func currentRevision(for system: IntelligenceSystem) -> Int64 {
        index.revisions[system.rawValue] ?? 0
    }

    /// Accepts a snapshot only when it is newer and valid.
    /// Returns the decoded payload, or `nil` when the snapshot is stale.
    @discardableResult
    public func accept(_ envelope: IntelligenceSnapshotEnvelope) throws -> Data? {
        guard envelope.accountID == accountID else {
            throw CloudError.permissionDenied
        }
        guard envelope.revision > currentRevision(for: envelope.system) else {
            return nil
        }
        let payload = try IntelligenceSnapshotCodec.open(envelope)
        index.revisions[envelope.system.rawValue] = envelope.revision
        index.updatedAt[envelope.system.rawValue] = envelope.createdAt
        try CloudFileStore.save(index, to: indexURL)
        return payload
    }

    public func nextRevision(for system: IntelligenceSystem) -> Int64 {
        currentRevision(for: system) + 1
    }

    public func acceptedRevisionSnapshot() -> [String: Int64] {
        index.revisions
    }
}

/// Uploads and restores intelligence snapshots through the trusted backend.
public actor IntelligenceSyncService {
    private let accountID: OpenTunesUserID
    private let store: IntelligenceSnapshotStore
    private let client: CloudAPIClient
    private let platform: DeviceMetadata.Platform

    public init(
        accountID: OpenTunesUserID,
        store: IntelligenceSnapshotStore,
        client: CloudAPIClient,
        platform: DeviceMetadata.Platform
    ) {
        self.accountID = accountID
        self.store = store
        self.client = client
        self.platform = platform
    }

    /// Publishes a portable payload for one system. Revision is derived from
    /// the accepted cloud revision, never from a device clock.
    @discardableResult
    public func publish(
        payload: Data,
        system: IntelligenceSystem,
        schemaVersion: Int,
        algorithmVersion: String,
        modelVersion: String
    ) async throws -> IntelligenceSnapshotArtifact {
        let revision = await store.nextRevision(for: system)
        let envelope = try IntelligenceSnapshotCodec.seal(
            payload: payload,
            accountID: accountID,
            system: system,
            schemaVersion: schemaVersion,
            algorithmVersion: algorithmVersion,
            modelVersion: modelVersion,
            revision: revision,
            compatibility: [platformName]
        )

        let artifact = IntelligenceSnapshotPolicy.plan(envelope: envelope)
        switch artifact.storage {
        case .inline(let inline):
            try await upload(envelope: inline, objectPath: nil)
        case .object(let object):
            struct UploadOutline: Encodable {
                var system: String
                var revision: Int64
                var byteCount: Int
                var checksum: String
            }
            struct UploadResponse: Decodable {
                var uploadURL: String
                var objectPath: String
            }
            let outline = UploadOutline(
                system: system.rawValue,
                revision: revision,
                byteCount: object.byteCount,
                checksum: object.checksum
            )
            let request = CloudAPIRequest(
                method: .post,
                path: CloudAPIRoutes.intelligenceSnapshot,
                query: ["action": "uploadURL"],
                body: try CloudCoding.encode(outline)
            )
            let response: UploadResponse = try await client.send(request, as: UploadResponse.self)
            try await uploadObject(object.compressed, to: response.uploadURL)
            let descriptor = IntelligenceSnapshotEnvelope(
                accountID: envelope.accountID,
                system: envelope.system,
                schemaVersion: envelope.schemaVersion,
                algorithmVersion: envelope.algorithmVersion,
                modelVersion: envelope.modelVersion,
                revision: envelope.revision,
                createdAt: envelope.createdAt,
                checksum: envelope.checksum,
                encoding: envelope.encoding,
                compatibility: envelope.compatibility,
                payload: Data()
            )
            try await upload(envelope: descriptor, objectPath: response.objectPath)
        }
        // Record locally so the next revision is monotonic even before the
        // next pull confirms it.
        try await store.accept(envelope)
        return artifact
    }

    /// Fetches the authoritative snapshot for a system and accepts it when it
    /// is newer than what this device already has.
    public func restore(
        system: IntelligenceSystem,
        schemaVersion: Int
    ) async throws -> Data? {
        struct Response: Decodable {
            var snapshot: IntelligenceSnapshotEnvelope?
            var payloadBase64: String?
        }
        let request = CloudAPIRequest(
            method: .get,
            path: CloudAPIRoutes.intelligenceSnapshot,
            query: ["system": system.rawValue]
        )
        let response: Response = try await client.send(request, as: Response.self)
        guard var envelope = response.snapshot else { return nil }
        if envelope.payload.isEmpty, let base64 = response.payloadBase64, let data = Data(base64Encoded: base64) {
            envelope.payload = data
        }
        guard IntelligenceSnapshotCodec.isCompatible(envelope, withSchema: schemaVersion) else {
            return nil
        }
        return try await store.accept(envelope)
    }

    private func upload(envelope: IntelligenceSnapshotEnvelope, objectPath: String?) async throws {
        let payloadBase64 = envelope.payload.base64EncodedString()
        let body = SnapshotUploadRequest(
            system: envelope.system.rawValue,
            schemaVersion: envelope.schemaVersion,
            algorithmVersion: envelope.algorithmVersion,
            modelVersion: envelope.modelVersion,
            revision: envelope.revision,
            checksum: envelope.checksum,
            encoding: envelope.encoding,
            createdAt: envelope.createdAt,
            compatibility: envelope.compatibility,
            payloadBase64: payloadBase64
        )
        var components = try CloudCoding.encode(body)
        if let objectPath,
           var object = try JSONSerialization.jsonObject(with: components) as? [String: Any] {
            object["objectPath"] = objectPath
            components = try JSONSerialization.data(withJSONObject: object)
        }
        let request = CloudAPIRequest(
            method: .post,
            path: CloudAPIRoutes.intelligenceSnapshot,
            body: components,
            idempotencyKey: "snapshot-\(accountID.rawValue)-\(envelope.system.rawValue)-\(envelope.revision)"
        )
        _ = try await client.send(request)
    }

    private func uploadObject(_ data: Data, to urlString: String) async throws {
        guard let url = URL(string: urlString), url.scheme?.hasPrefix("http") == true else {
            throw CloudError.invalidPayload("The storage upload URL was invalid.")
        }
        var request = URLRequest(url: url)
        request.httpMethod = "PUT"
        request.setValue("application/zlib", forHTTPHeaderField: "Content-Type")
        request.httpBody = data
        let (_, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            throw CloudError.server(status: (response as? HTTPURLResponse)?.statusCode ?? 0, code: "storage-upload")
        }
    }

    private var platformName: String {
        switch platform {
        case .iOS: return "ios"
        case .macOS: return "macos"
        case .visionOS: return "visionos"
        case .unknown: return "unknown"
        }
    }
}
