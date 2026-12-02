import Foundation

private struct LocalDeviceIdentityRecord: Codable, Sendable {
    var deviceID: String
    var createdAt: Date

    init(deviceID: String, createdAt: Date = Date()) {
        self.deviceID = deviceID
        self.createdAt = createdAt
    }
}

public actor PairedDeviceStore {
    public let directory: URL
    private let devicesFile: URL
    private let identityFile: URL
    private let secrets: any SyncSecretStore

    private var cachedIdentity: String?
    private var cachedDevices: [PairedDevice]?

    public static func defaultDirectory() -> URL {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return appSupport
            .appendingPathComponent("OpenTune", isDirectory: true)
            .appendingPathComponent("Sync", isDirectory: true)
    }

    public init(
        directory: URL? = nil,
        secrets: any SyncSecretStore = KeychainSyncSecretStore()
    ) {
        let resolvedDir = directory ?? Self.defaultDirectory()
        self.directory = resolvedDir
        self.devicesFile = resolvedDir.appendingPathComponent("paired-devices.json")
        self.identityFile = resolvedDir.appendingPathComponent("device-identity.json")
        self.secrets = secrets
    }

    public func localIdentity() -> String {
        if let cachedIdentity {
            return cachedIdentity
        }
        ensureDirectoryExists()
        if let data = try? Data(contentsOf: identityFile),
           let record = try? JSONDecoder().decode(LocalDeviceIdentityRecord.self, from: data),
           !record.deviceID.isEmpty {
            cachedIdentity = record.deviceID
            return record.deviceID
        }
        let generated = UUID().uuidString
        let record = LocalDeviceIdentityRecord(deviceID: generated, createdAt: Date())
        if let data = try? JSONEncoder().encode(record) {
            try? data.write(to: identityFile, options: .atomic)
        }
        cachedIdentity = generated
        return generated
    }

    public func pairedDevices() -> [PairedDevice] {
        if let cachedDevices {
            return cachedDevices
        }
        ensureDirectoryExists()
        guard let data = try? Data(contentsOf: devicesFile),
              let decoded = try? JSONDecoder().decode([PairedDevice].self, from: data) else {
            cachedDevices = []
            return []
        }

        // Migrate legacy plaintext secrets into the Keychain and hydrate the
        // in-memory copies used for authentication.
        var hydrated = decoded
        var needsRewrite = false
        for index in hydrated.indices {
            let id = hydrated[index].id
            if !decoded[index].sharedSecret.isEmpty {
                secrets.setSecret(decoded[index].sharedSecret, for: id)
                needsRewrite = true
            } else if let stored = secrets.secret(for: id) {
                hydrated[index].sharedSecret = stored
            }
        }
        cachedDevices = hydrated
        if needsRewrite {
            persistDevices(hydrated)
        }
        return hydrated
    }

    public func device(id: String) -> PairedDevice? {
        pairedDevices().first { $0.id == id }
    }

    public func save(_ device: PairedDevice) {
        var devices = pairedDevices()
        if let index = devices.firstIndex(where: { $0.id == device.id }) {
            devices[index] = device
        } else {
            devices.append(device)
        }
        if !device.sharedSecret.isEmpty {
            secrets.setSecret(device.sharedSecret, for: device.id)
        }
        persistDevices(devices)
    }

    public func remove(id: String) {
        var devices = pairedDevices()
        devices.removeAll { $0.id == id }
        secrets.setSecret(nil, for: id)
        persistDevices(devices)
    }

    public func markSynced(id: String, date: Date = Date()) {
        var devices = pairedDevices()
        guard let index = devices.firstIndex(where: { $0.id == id }) else { return }
        devices[index].lastSyncedAt = date
        persistDevices(devices)
    }

    private func persistDevices(_ devices: [PairedDevice]) {
        ensureDirectoryExists()
        cachedDevices = devices
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        // Never write shared secrets to disk. The Keychain copy is authoritative.
        let redacted = devices.map { device -> PairedDevice in
            var copy = device
            copy.sharedSecret = ""
            return copy
        }
        if let data = try? encoder.encode(redacted) {
            try? data.write(to: devicesFile, options: .atomic)
        }
    }

    private func ensureDirectoryExists() {
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }
}
