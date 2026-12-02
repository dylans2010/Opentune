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

    private var cachedIdentity: String?
    private var cachedDevices: [PairedDevice]?

    public static func defaultDirectory() -> URL {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return appSupport
            .appendingPathComponent("OpenTune", isDirectory: true)
            .appendingPathComponent("Sync", isDirectory: true)
    }

    public init(directory: URL? = nil) {
        let resolvedDir = directory ?? Self.defaultDirectory()
        self.directory = resolvedDir
        self.devicesFile = resolvedDir.appendingPathComponent("paired-devices.json")
        self.identityFile = resolvedDir.appendingPathComponent("device-identity.json")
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
        cachedDevices = decoded
        return decoded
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
        persistDevices(devices)
    }

    public func remove(id: String) {
        var devices = pairedDevices()
        devices.removeAll { $0.id == id }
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
        if let data = try? encoder.encode(devices) {
            try? data.write(to: devicesFile, options: .atomic)
        }
    }

    private func ensureDirectoryExists() {
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }
}
