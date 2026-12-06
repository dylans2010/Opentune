import Foundation

/// One account's synchronized settings.
///
/// Every field carries its own revision and timestamp, so unrelated changes
/// made on two devices both survive. Unknown keys written by a newer app
/// version are preserved verbatim and never dropped by an older device.
public struct SettingsDocument: Codable, Sendable, Equatable {
    public static let currentSchemaVersion = 1

    public var schemaVersion: Int
    /// Highest revision this device has seen for the document.
    public var revision: CloudRevision
    public var values: [String: SettingValue]
    public var fieldRevisions: [String: Int64]
    public var fieldUpdatedAt: [String: Date]
    public var fieldDevice: [String: String]
    /// Setting key -> deletion time. A tombstone beats any older value.
    public var tombstones: [String: Date]
    /// Values for keys this build does not know, kept so a newer device's
    /// settings are not erased by an older one.
    public var unknownValues: [String: SettingValue]

    public init(
        schemaVersion: Int = Self.currentSchemaVersion,
        revision: CloudRevision = .zero,
        values: [String: SettingValue] = [:],
        fieldRevisions: [String: Int64] = [:],
        fieldUpdatedAt: [String: Date] = [:],
        fieldDevice: [String: String] = [:],
        tombstones: [String: Date] = [:],
        unknownValues: [String: SettingValue] = [:]
    ) {
        self.schemaVersion = schemaVersion
        self.revision = revision
        self.values = values
        self.fieldRevisions = fieldRevisions
        self.fieldUpdatedAt = fieldUpdatedAt
        self.fieldDevice = fieldDevice
        self.tombstones = tombstones
        self.unknownValues = unknownValues
    }

    private enum CodingKeys: String, CodingKey {
        case schemaVersion, revision, values, fieldRevisions, fieldUpdatedAt, fieldDevice, tombstones, unknownValues
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        schemaVersion = try c.decodeIfPresent(Int.self, forKey: .schemaVersion) ?? Self.currentSchemaVersion
        revision = try c.decodeIfPresent(CloudRevision.self, forKey: .revision) ?? .zero
        values = try c.decodeIfPresent([String: SettingValue].self, forKey: .values) ?? [:]
        fieldRevisions = try c.decodeIfPresent([String: Int64].self, forKey: .fieldRevisions) ?? [:]
        fieldUpdatedAt = try c.decodeIfPresent([String: Date].self, forKey: .fieldUpdatedAt) ?? [:]
        fieldDevice = try c.decodeIfPresent([String: String].self, forKey: .fieldDevice) ?? [:]
        tombstones = try c.decodeIfPresent([String: Date].self, forKey: .tombstones) ?? [:]
        unknownValues = try c.decodeIfPresent([String: SettingValue].self, forKey: .unknownValues) ?? [:]
    }

    /// Applies one local change, bumping only that field's revision.
    public mutating func setValue(
        _ value: SettingValue,
        for key: String,
        deviceID: DeviceID,
        at date: Date = Date()
    ) {
        values[key] = value
        fieldRevisions[key] = (fieldRevisions[key] ?? 0) + 1
        fieldUpdatedAt[key] = date
        fieldDevice[key] = deviceID.rawValue
        tombstones.removeValue(forKey: key)
        revision = CloudRevision.next(after: revision)
    }

    public mutating func deleteValue(for key: String, deviceID: DeviceID, at date: Date = Date()) {
        values.removeValue(forKey: key)
        fieldRevisions[key] = (fieldRevisions[key] ?? 0) + 1
        fieldUpdatedAt[key] = date
        fieldDevice[key] = deviceID.rawValue
        tombstones[key] = date
        revision = CloudRevision.next(after: revision)
    }
}

/// Field-level three-way merge for settings.
public enum SettingsMergeEngine {
    /// Merges `local` and `remote` without a global last-write-wins rule.
    ///
    /// For each key independently:
    /// 1. the newer field revision wins;
    /// 2. equal revisions fall back to the later timestamp, then to the
    ///    lexicographically smaller device id (deterministic on every device);
    /// 3. a tombstone wins over any value that is not strictly newer;
    /// 4. keys unknown to this build are carried through from either side.
    public static func merge(local: SettingsDocument, remote: SettingsDocument) -> SettingsDocument {
        var merged = local
        merged.schemaVersion = max(local.schemaVersion, remote.schemaVersion)
        merged.revision = CloudRevision(max(local.revision.value, remote.revision.value))

        let allKeys = Set(local.values.keys).union(remote.values.keys)
        for key in allKeys {
            let localRevision = local.fieldRevisions[key] ?? 0
            let remoteRevision = remote.fieldRevisions[key] ?? 0

            if localRevision != remoteRevision {
                if remoteRevision > localRevision {
                    copyField(key, from: remote, to: &merged)
                }
                continue
            }

            if localRevision == 0 {
                // Neither side has revision metadata (legacy document): prefer
                // the value present on both, otherwise keep both sides intact.
                if local.values[key] == nil, let value = remote.values[key] {
                    merged.values[key] = value
                }
                if local.tombstones[key] == nil, let tombstone = remote.tombstones[key] {
                    merged.tombstones[key] = tombstone
                    merged.values.removeValue(forKey: key)
                }
                continue
            }

            let localTime = local.fieldUpdatedAt[key] ?? .distantPast
            let remoteTime = remote.fieldUpdatedAt[key] ?? .distantPast
            if remoteTime > localTime {
                copyField(key, from: remote, to: &merged)
            } else if remoteTime == localTime {
                let localDevice = local.fieldDevice[key] ?? ""
                let remoteDevice = remote.fieldDevice[key] ?? ""
                if remoteDevice < localDevice {
                    copyField(key, from: remote, to: &merged)
                }
            }
        }

        // Tombstones from either side are merged by newest timestamp.
        for (key, date) in remote.tombstones {
            if let existing = merged.tombstones[key], existing >= date { continue }
            let remoteRevision = remote.fieldRevisions[key] ?? 0
            let localRevision = merged.fieldRevisions[key] ?? 0
            if remoteRevision >= localRevision {
                merged.tombstones[key] = date
                merged.values.removeValue(forKey: key)
                merged.fieldRevisions[key] = max(localRevision, remoteRevision)
                merged.fieldUpdatedAt[key] = date
            }
        }

        // Preserve keys this build cannot interpret.
        for (key, value) in remote.unknownValues {
            merged.unknownValues[key] = value
        }
        for (key, value) in local.unknownValues where merged.unknownValues[key] == nil {
            merged.unknownValues[key] = value
        }

        return merged
    }

    /// Splits a raw dictionary into known and unknown values for this build.
    public static func classify(
        values: [String: SettingValue],
        registry: SettingsRegistry
    ) -> (known: [String: SettingValue], unknown: [String: SettingValue]) {
        var known: [String: SettingValue] = [:]
        var unknown: [String: SettingValue] = [:]
        for (key, value) in values {
            if registry.descriptor(for: key) != nil {
                known[key] = value
            } else {
                unknown[key] = value
            }
        }
        return (known, unknown)
    }

    /// Removes device-scoped and invalid values before a document is uploaded.
    public static func sanitizeForCloud(
        _ document: SettingsDocument,
        registry: SettingsRegistry,
        platform: DeviceMetadata.Platform
    ) -> SettingsDocument {
        let allowed = Set(registry.synchronizableKeys(for: platform))
        var sanitized = document
        sanitized.values = document.values.filter { key, value in
            guard allowed.contains(key), let descriptor = registry.descriptor(for: key) else {
                return false
            }
            return descriptor.validation.validate(value)
        }
        let keptKeys = Set(sanitized.values.keys)
        sanitized.fieldRevisions = document.fieldRevisions.filter { keptKeys.contains($0.key) }
        sanitized.fieldUpdatedAt = document.fieldUpdatedAt.filter { keptKeys.contains($0.key) }
        sanitized.fieldDevice = document.fieldDevice.filter { keptKeys.contains($0.key) }
        sanitized.tombstones = document.tombstones.filter { allowed.contains($0.key) }
        return sanitized
    }

    private static func copyField(_ key: String, from source: SettingsDocument, to target: inout SettingsDocument) {
        if let tombstone = source.tombstones[key] {
            target.values.removeValue(forKey: key)
            target.tombstones[key] = tombstone
        } else if let value = source.values[key] {
            target.values[key] = value
            target.tombstones.removeValue(forKey: key)
        }
        target.fieldRevisions[key] = source.fieldRevisions[key]
        target.fieldUpdatedAt[key] = source.fieldUpdatedAt[key]
        target.fieldDevice[key] = source.fieldDevice[key]
    }
}
