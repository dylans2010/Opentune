import Foundation

// MARK: - Account

public struct AccountProfile: Codable, Hashable, Sendable {
    public var openTunesUserID: OpenTunesUserID
    public var auth0SubjectID: Auth0SubjectID
    public var firebaseUID: FirebaseUID
    public var email: String?
    public var emailVerified: Bool
    public var displayName: String?
    public var createdAt: Date

    public init(
        openTunesUserID: OpenTunesUserID,
        auth0SubjectID: Auth0SubjectID,
        firebaseUID: FirebaseUID,
        email: String? = nil,
        emailVerified: Bool = false,
        displayName: String? = nil,
        createdAt: Date = Date()
    ) {
        self.openTunesUserID = openTunesUserID
        self.auth0SubjectID = auth0SubjectID
        self.firebaseUID = firebaseUID
        self.email = email
        self.emailVerified = emailVerified
        self.displayName = displayName
        self.createdAt = createdAt
    }

    public var identity: AccountIdentity {
        AccountIdentity(
            openTunesUserID: openTunesUserID,
            auth0SubjectID: auth0SubjectID,
            firebaseUID: firebaseUID,
            email: email,
            emailVerified: emailVerified,
            displayName: displayName,
            createdAt: createdAt
        )
    }
}

public struct BootstrapRequest: Codable, Sendable {
    /// Verified by the backend; the account is resolved from this token, never
    /// from a client-supplied account identifier.
    public var auth0IDToken: String
    public var deviceID: DeviceID
    public var displayName: String
    public var platform: String
    public var model: String
    public var osVersion: String
    public var appVersion: String
    public var capabilities: [String]

    public init(auth0IDToken: String, deviceID: DeviceID, metadata: DeviceMetadata, capabilities: [String]) {
        self.auth0IDToken = auth0IDToken
        self.deviceID = deviceID
        self.displayName = metadata.displayName
        self.platform = metadata.platform.rawValue
        self.model = metadata.model
        self.osVersion = metadata.osVersion
        self.appVersion = "\(metadata.appVersion) (\(metadata.appBuild))"
        self.capabilities = capabilities
    }
}

/// Registers or refreshes this installation on an already established
/// session. Ownership comes from the session, never from this body.
public struct RegisterDeviceRequest: Codable, Sendable {
    public var deviceID: DeviceID
    public var displayName: String
    public var platform: String
    public var model: String
    public var osVersion: String
    public var appVersion: String
    public var capabilities: [String]

    public init(deviceID: DeviceID, metadata: DeviceMetadata, capabilities: [String]) {
        self.deviceID = deviceID
        self.displayName = metadata.displayName
        self.platform = metadata.platform.rawValue
        self.model = metadata.model
        self.osVersion = metadata.osVersion
        self.appVersion = "\(metadata.appVersion) (\(metadata.appBuild))"
        self.capabilities = capabilities
    }
}

public struct BootstrapResponse: Codable, Sendable {
    public var account: AccountProfile
    public var device: RegisteredDevice
    public var sessionID: SessionID
    public var sessionExpiresAt: Date?
    /// Firebase custom token minted for the permanent account identity.
    public var firebaseCustomToken: String?

    public init(
        account: AccountProfile,
        device: RegisteredDevice,
        sessionID: SessionID,
        sessionExpiresAt: Date? = nil,
        firebaseCustomToken: String? = nil
    ) {
        self.account = account
        self.device = device
        self.sessionID = sessionID
        self.sessionExpiresAt = sessionExpiresAt
        self.firebaseCustomToken = firebaseCustomToken
    }
}

public struct ProfileResponse: Codable, Sendable {
    public var account: AccountProfile
    public var identities: [LinkedIdentity]

    public init(account: AccountProfile, identities: [LinkedIdentity]) {
        self.account = account
        self.identities = identities
    }
}

// MARK: - Devices

public struct RegisteredDevice: Codable, Hashable, Sendable, Identifiable {
    public enum RevocationState: String, Codable, Sendable {
        case active
        case revoked
    }

    public var id: DeviceID
    public var openTunesUserID: OpenTunesUserID
    public var displayName: String
    public var customName: String?
    public var platform: String
    public var model: String
    public var osVersion: String
    public var appVersion: String
    public var registeredAt: Date
    public var lastAuthenticatedAt: Date
    public var lastActivityAt: Date?
    public var lastSyncedAt: Date?
    public var sessionState: RevocationState
    public var revocationState: RevocationState
    public var capabilities: [String]
    public var isCurrentDevice: Bool

    public init(
        id: DeviceID,
        openTunesUserID: OpenTunesUserID,
        displayName: String,
        customName: String? = nil,
        platform: String,
        model: String,
        osVersion: String,
        appVersion: String,
        registeredAt: Date,
        lastAuthenticatedAt: Date,
        lastActivityAt: Date? = nil,
        lastSyncedAt: Date? = nil,
        sessionState: RevocationState = .active,
        revocationState: RevocationState = .active,
        capabilities: [String] = [],
        isCurrentDevice: Bool = false
    ) {
        self.id = id
        self.openTunesUserID = openTunesUserID
        self.displayName = displayName
        self.customName = customName
        self.platform = platform
        self.model = model
        self.osVersion = osVersion
        self.appVersion = appVersion
        self.registeredAt = registeredAt
        self.lastAuthenticatedAt = lastAuthenticatedAt
        self.lastActivityAt = lastActivityAt
        self.lastSyncedAt = lastSyncedAt
        self.sessionState = sessionState
        self.revocationState = revocationState
        self.capabilities = capabilities
        self.isCurrentDevice = isCurrentDevice
    }

    /// The name shown in Manage Devices: the user's own label when set.
    public var resolvedName: String {
        if let customName, !customName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return customName
        }
        return displayName
    }

    public var isActive: Bool {
        revocationState == .active && sessionState == .active
    }

    public var supportsRemotePlayback: Bool {
        capabilities.contains(DeviceCapability.remoteControl.rawValue)
    }
}

public enum DeviceCapability: String, Codable, Sendable, CaseIterable {
    case playback
    case remoteControl
    case handoff
    case backgroundPlayback
}

public struct DevicesResponse: Codable, Sendable {
    public var devices: [RegisteredDevice]
    public init(devices: [RegisteredDevice]) { self.devices = devices }
}

public struct RenameDeviceRequest: Codable, Sendable {
    public var name: String
    public init(name: String) { self.name = name }
}

public struct RevokeDevicesResponse: Codable, Sendable {
    public var revoked: [DeviceID]
    public init(revoked: [DeviceID]) { self.revoked = revoked }
}

// MARK: - Synchronization

public struct SyncPushOperation: Codable, Hashable, Sendable, Identifiable {
    public enum Action: String, Codable, Sendable {
        case upsert
        case delete
    }

    public var id: String
    public var category: String
    public var recordID: String
    public var action: Action
    public var payload: Data?
    public var clientTimestamp: Date
    public var attempt: Int

    public init(
        id: String = CloudUUID.string(),
        category: String,
        recordID: String,
        action: Action,
        payload: Data? = nil,
        clientTimestamp: Date = Date(),
        attempt: Int = 0
    ) {
        self.id = id
        self.category = category
        self.recordID = recordID
        self.action = action
        self.payload = payload
        self.clientTimestamp = clientTimestamp
        self.attempt = attempt
    }

    private enum CodingKeys: String, CodingKey {
        case id, category, recordID, action, payload, clientTimestamp, attempt
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        category = try c.decode(String.self, forKey: .category)
        recordID = try c.decode(String.self, forKey: .recordID)
        action = try c.decodeIfPresent(Action.self, forKey: .action) ?? .upsert
        payload = try c.decodeIfPresent(Data.self, forKey: .payload)
        clientTimestamp = try c.decodeIfPresent(Date.self, forKey: .clientTimestamp) ?? Date()
        attempt = try c.decodeIfPresent(Int.self, forKey: .attempt) ?? 0
    }
}

public struct SyncPushRequest: Codable, Sendable {
    public var operations: [SyncPushOperation]
    public init(operations: [SyncPushOperation]) { self.operations = operations }
}

public struct SyncPushReceipt: Codable, Sendable {
    public struct Acceptance: Codable, Sendable {
        public var id: String
        public var revision: CloudRevision
        public init(id: String, revision: CloudRevision) {
            self.id = id
            self.revision = revision
        }
    }

    public struct Rejection: Codable, Sendable {
        public var id: String
        public var code: String
        public var message: String
        public init(id: String, code: String, message: String) {
            self.id = id
            self.code = code
            self.message = message
        }
    }

    public var accepted: [Acceptance]
    public var rejected: [Rejection]
    public var serverRevision: CloudRevision

    public init(accepted: [Acceptance], rejected: [Rejection], serverRevision: CloudRevision) {
        self.accepted = accepted
        self.rejected = rejected
        self.serverRevision = serverRevision
    }
}

public struct SyncChange: Codable, Hashable, Sendable, Identifiable {
    public var sequence: Int64
    public var category: String
    public var recordID: String
    public var action: SyncPushOperation.Action
    public var revision: CloudRevision
    public var payload: Data?
    public var updatedAt: Date
    public var deviceID: DeviceID?

    public var id: Int64 { sequence }

    public init(
        sequence: Int64,
        category: String,
        recordID: String,
        action: SyncPushOperation.Action,
        revision: CloudRevision,
        payload: Data? = nil,
        updatedAt: Date,
        deviceID: DeviceID? = nil
    ) {
        self.sequence = sequence
        self.category = category
        self.recordID = recordID
        self.action = action
        self.revision = revision
        self.payload = payload
        self.updatedAt = updatedAt
        self.deviceID = deviceID
    }
}

public struct SyncChangePage: Codable, Sendable {
    public var changes: [SyncChange]
    public var nextCursor: String?
    public var hasMore: Bool
    public var serverRevision: CloudRevision

    public init(changes: [SyncChange], nextCursor: String?, hasMore: Bool, serverRevision: CloudRevision) {
        self.changes = changes
        self.nextCursor = nextCursor
        self.hasMore = hasMore
        self.serverRevision = serverRevision
    }
}

public struct SyncStatusResponse: Codable, Sendable {
    public var serverRevision: CloudRevision
    public var pendingDeviceOperations: Int
    public var lastServerWriteAt: Date?

    public init(serverRevision: CloudRevision, pendingDeviceOperations: Int, lastServerWriteAt: Date? = nil) {
        self.serverRevision = serverRevision
        self.pendingDeviceOperations = pendingDeviceOperations
        self.lastServerWriteAt = lastServerWriteAt
    }
}

public struct SyncBatchRequest: Codable, Sendable {
    public var operations: [SyncPushOperation]
    public init(operations: [SyncPushOperation]) { self.operations = operations }
}

// MARK: - Intelligence

public struct IntelligenceEventEnvelope: Codable, Hashable, Sendable, Identifiable {
    public var id: String
    public var type: String
    public var occurredAt: Date
    public var deviceID: DeviceID
    public var payload: Data

    public init(id: String, type: String, occurredAt: Date, deviceID: DeviceID, payload: Data) {
        self.id = id
        self.type = type
        self.occurredAt = occurredAt
        self.deviceID = deviceID
        self.payload = payload
    }
}

public struct IntelligenceEventsRequest: Codable, Sendable {
    public var events: [IntelligenceEventEnvelope]
    public init(events: [IntelligenceEventEnvelope]) { self.events = events }
}

public struct IntelligenceEventsResponse: Codable, Sendable {
    public var acceptedIDs: [String]
    public var duplicateIDs: [String]
    public var checkpoint: String?
    public init(acceptedIDs: [String], duplicateIDs: [String], checkpoint: String? = nil) {
        self.acceptedIDs = acceptedIDs
        self.duplicateIDs = duplicateIDs
        self.checkpoint = checkpoint
    }
}

public struct SnapshotUploadRequest: Codable, Sendable {
    public var system: String
    public var schemaVersion: Int
    public var algorithmVersion: String
    public var modelVersion: String
    public var revision: Int64
    public var checksum: String
    public var encoding: String
    public var createdAt: Date
    public var compatibility: [String]
    public var payloadBase64: String

    public init(
        system: String,
        schemaVersion: Int,
        algorithmVersion: String,
        modelVersion: String,
        revision: Int64,
        checksum: String,
        encoding: String,
        createdAt: Date,
        compatibility: [String],
        payloadBase64: String
    ) {
        self.system = system
        self.schemaVersion = schemaVersion
        self.algorithmVersion = algorithmVersion
        self.modelVersion = modelVersion
        self.revision = revision
        self.checksum = checksum
        self.encoding = encoding
        self.createdAt = createdAt
        self.compatibility = compatibility
        self.payloadBase64 = payloadBase64
    }
}

public struct SnapshotResponse: Codable, Sendable {
    public var snapshot: SnapshotUploadRequest?
    public var serverRevision: CloudRevision
    public init(snapshot: SnapshotUploadRequest?, serverRevision: CloudRevision) {
        self.snapshot = snapshot
        self.serverRevision = serverRevision
    }
}

// MARK: - Playback

public struct RemotePlaybackCommandRequest: Codable, Sendable {
    public var command: RemoteCommand
    public init(command: RemoteCommand) { self.command = command }
}

public struct RemoteCommandAck: Codable, Sendable {
    public var commandID: String
    public var state: RemoteCommandState
    public var detail: String?
    public init(commandID: String, state: RemoteCommandState, detail: String? = nil) {
        self.commandID = commandID
        self.state = state
        self.detail = detail
    }
}
