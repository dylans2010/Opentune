import Foundation

/// Client for device registration and management.
///
/// Device registration happens on the trusted backend, which derives the
/// account from the validated session; a client can never register a device on
/// another account by changing an identifier.
public actor DeviceRegistryService {
    private let accountID: OpenTunesUserID
    private let client: CloudAPIClient

    public init(accountID: OpenTunesUserID, client: CloudAPIClient) {
        self.accountID = accountID
        self.client = client
    }

    public func register(
        deviceID: DeviceID,
        metadata: DeviceMetadata,
        capabilities: [DeviceCapability] = [.playback, .remoteControl, .handoff, .backgroundPlayback]
    ) async throws -> RegisteredDevice {
        let body = try CloudCoding.encode(RegisterDeviceRequest(
            deviceID: deviceID,
            metadata: metadata,
            capabilities: capabilities.map(\.rawValue)
        ))
        let request = CloudAPIRequest(
            method: .post,
            path: CloudAPIRoutes.registerDevice,
            body: body,
            idempotencyKey: "register-\(accountID.rawValue)-\(deviceID.rawValue)"
        )
        struct Response: Decodable { var device: RegisteredDevice }
        let response: Response = try await client.send(request, as: Response.self)
        return response.device
    }

    public func devices() async throws -> [RegisteredDevice] {
        let request = CloudAPIRequest(method: .get, path: CloudAPIRoutes.devices)
        let response: DevicesResponse = try await client.send(request, as: DevicesResponse.self)
        return response.devices
    }

    public func device(_ deviceID: DeviceID) async throws -> RegisteredDevice {
        let request = CloudAPIRequest(method: .get, path: CloudAPIRoutes.device(deviceID))
        struct Response: Decodable { var device: RegisteredDevice }
        let response: Response = try await client.send(request, as: Response.self)
        return response.device
    }

    @discardableResult
    public func rename(_ deviceID: DeviceID, to name: String) async throws -> RegisteredDevice {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed.count <= 64 else {
            throw CloudError.invalidPayload("Device names must be 1–64 characters.")
        }
        let body = try CloudCoding.encode(RenameDeviceRequest(name: trimmed))
        let request = CloudAPIRequest(
            method: .patch,
            path: CloudAPIRoutes.device(deviceID),
            body: body,
            idempotencyKey: "rename-\(deviceID.rawValue)-\(CloudDigest.sha256Hex(of: trimmed).prefix(16))"
        )
        struct Response: Decodable { var device: RegisteredDevice }
        let response: Response = try await client.send(request, as: Response.self)
        return response.device
    }

    /// Signs out one device. The backend revokes its session so its writes and
    /// remote commands are rejected, not merely hidden in the UI.
    public func revoke(_ deviceID: DeviceID) async throws {
        let request = CloudAPIRequest(
            method: .post,
            path: CloudAPIRoutes.revokeDevice(deviceID),
            body: Data("{}".utf8),
            idempotencyKey: "revoke-\(deviceID.rawValue)"
        )
        try await client.send(request)
    }

    public func remove(_ deviceID: DeviceID) async throws {
        let request = CloudAPIRequest(
            method: .delete,
            path: CloudAPIRoutes.device(deviceID),
            idempotencyKey: "remove-\(deviceID.rawValue)"
        )
        try await client.send(request)
    }

    @discardableResult
    public func revokeAllOtherDevices() async throws -> [DeviceID] {
        let request = CloudAPIRequest(
            method: .post,
            path: CloudAPIRoutes.revokeOtherDevices,
            body: Data("{}".utf8),
            idempotencyKey: "revoke-others-\(CloudUUID.string())"
        )
        let response: RevokeDevicesResponse = try await client.send(request, as: RevokeDevicesResponse.self)
        return response.revoked
    }
}
