import CoreFoundation
import Foundation
import Observation

enum AdminFeaturePhase: String, CaseIterable, Identifiable, Sendable {
    case internalPhase = "Internal"
    case beta = "Beta"
    case production = "Production"

    var id: String { rawValue }
}

enum AdminFeaturePlatform: String, CaseIterable, Identifiable, Sendable {
    case iOS = "iOS"
    case macOS = "macOS"
    case both = "Both"

    var id: String { rawValue }
}

struct AdminFeatureFlag: Identifiable, Equatable, Sendable {
    var identifier: String
    var isEnabled: Bool
    var phase: AdminFeaturePhase
    var platform: AdminFeaturePlatform

    var id: String { identifier }
}

enum AdminFlagConfigKind: String, CaseIterable, Identifiable, Sendable {
    case string = "String"
    case boolean = "Boolean"
    case integer = "Integer"
    case real = "Real"

    var id: String { rawValue }
}

struct AdminFlagConfigEntry: Identifiable, Equatable, Sendable {
    let id = UUID()
    var key: String
    var kind: AdminFlagConfigKind
    var stringValue: String
    var boolValue: Bool
    var numberText: String
}

struct FeatureFlagsAdminResponse: Decodable, Sendable {
    let ok: Bool?
    let name: String?
    let key: String?
    let configured: Bool?
    let plist: String?
    let updatedAt: String?
    let updatedBy: String?
}

struct FeatureFlagsSaveResponse: Decodable, Sendable {
    let ok: Bool?
    let plist: String?
    let updatedAt: String?
    let updatedBy: String?
}

/// Reads and writes `global_feature_flags` in pk_private.pk_configuration.
/// The server validates the FeatureFlags.plist XML; this manager edits every
/// flag and configuration entry in that plist and saves the complete file.
@MainActor
@Observable
final class FeatureFlagsManager {
    var flags: [AdminFeatureFlag] = []
    var config: [AdminFlagConfigEntry] = []
    private(set) var configured = false
    private(set) var updatedAt: String?
    private(set) var updatedBy: String?
    private(set) var isLoading = false
    private(set) var isSaving = false
    var error: String?
    var notice: String?

    private var loadedFlags: [AdminFeatureFlag] = []
    private var loadedConfig: [AdminFlagConfigEntry] = []
    private var loadedUpdatedAt: String?

    var hasChanges: Bool {
        flags != loadedFlags || config != loadedConfig
    }

    var enabledCount: Int { flags.filter(\.isEnabled).count }

    func load(client: AdminAPIClient) async {
        isLoading = true
        error = nil
        notice = nil
        defer { isLoading = false }
        do {
            let response: FeatureFlagsAdminResponse = try await client.get("/admin/feature-flags")
            configured = response.configured ?? false
            updatedAt = response.updatedAt
            updatedBy = response.updatedBy
            if let plist = response.plist, let parsed = Self.parse(plist: plist) {
                apply(parsed)
            } else {
                flags = []
                config = []
                loadedFlags = []
                loadedConfig = []
                loadedUpdatedAt = response.updatedAt
            }
        } catch {
            self.error = error.localizedDescription
        }
    }

    func save(client: AdminAPIClient, reason: String) async {
        error = nil
        notice = nil
        guard let plist = buildPlist() else { return }
        isSaving = true
        defer { isSaving = false }
        let cleanedReason = reason.trimmingCharacters(in: .whitespacesAndNewlines)
        do {
            let response: FeatureFlagsSaveResponse = try await client.post(
                "/admin/feature-flags",
                body: [
                    "plist": plist,
                    "reason": cleanedReason.isEmpty ? "updated_via_management" : cleanedReason,
                    "base_updated_at": loadedUpdatedAt ?? updatedAt ?? "",
                ],
                idempotencyKey: UUID().uuidString
            )
            if let savedPlist = response.plist, let parsed = Self.parse(plist: savedPlist) {
                apply(parsed)
            } else {
                loadedFlags = flags
                loadedConfig = config
                loadedUpdatedAt = response.updatedAt ?? updatedAt
            }
            configured = true
            updatedAt = response.updatedAt ?? updatedAt
            updatedBy = response.updatedBy ?? updatedBy
            notice = "Saved \(flags.count) flags and \(config.count) configuration entries. Apps pick up the change on their next refresh."
        } catch {
            self.error = error.localizedDescription
        }
    }

    func addFlag(identifier: String) {
        error = nil
        let key = identifier.trimmingCharacters(in: .whitespacesAndNewlines)
        guard key.hasSuffix(".isEnabled") else {
            error = "A flag identifier must end with .isEnabled."
            return
        }
        guard Self.isValidKey(key) else {
            error = "Use letters, digits, dots, dashes and underscores for the identifier."
            return
        }
        guard !flags.contains(where: { $0.identifier == key }) else {
            error = "A flag with this identifier already exists."
            return
        }
        flags.append(AdminFeatureFlag(identifier: key, isEnabled: false, phase: .internalPhase, platform: .both))
        flags.sort { $0.identifier < $1.identifier }
    }

    func removeFlag(identifier: String) {
        flags.removeAll { $0.identifier == identifier }
    }

    func addConfig(key: String, kind: AdminFlagConfigKind) {
        error = nil
        let cleaned = key.trimmingCharacters(in: .whitespacesAndNewlines)
        guard Self.isValidKey(cleaned) else {
            error = "Use letters, digits, dots, dashes and underscores for the configuration key."
            return
        }
        guard !cleaned.hasSuffix(".isEnabled") else {
            error = "Configuration keys must not end with .isEnabled."
            return
        }
        guard !config.contains(where: { $0.key == cleaned }) else {
            error = "A configuration entry with this key already exists."
            return
        }
        config.append(AdminFlagConfigEntry(key: cleaned, kind: kind, stringValue: "", boolValue: false, numberText: kind == .integer ? "0" : "0.0"))
        config.sort { $0.key < $1.key }
    }

    func removeConfig(key: String) {
        config.removeAll { $0.key == key }
    }

    /// Generated XML for the current unsaved state. Used for saving and preview.
    func buildPlist() -> String? {
        error = nil
        guard !flags.isEmpty else {
            error = "Feature flags must contain at least one flag ending with .isEnabled."
            return nil
        }
        var dictionary: [String: Any] = [:]
        var seen = Set<String>()
        for flag in flags {
            let key = flag.identifier.trimmingCharacters(in: .whitespacesAndNewlines)
            guard key.hasSuffix(".isEnabled"), Self.isValidKey(key) else {
                error = "Flag identifier \"\(flag.identifier)\" is not valid."
                return nil
            }
            guard seen.insert(key).inserted else {
                error = "Flag identifier \"\(key)\" is duplicated."
                return nil
            }
            dictionary[key] = [
                "IsEnabled": flag.isEnabled,
                "DevelopmentPhase": flag.phase.rawValue,
                "SupportedPlatform": flag.platform.rawValue,
            ]
        }
        seen.removeAll()
        for entry in config {
            let key = entry.key.trimmingCharacters(in: .whitespacesAndNewlines)
            guard Self.isValidKey(key), !key.hasSuffix(".isEnabled") else {
                error = "Configuration key \"\(entry.key)\" is not valid."
                return nil
            }
            guard seen.insert(key).inserted else {
                error = "Configuration key \"\(key)\" is duplicated."
                return nil
            }
            switch entry.kind {
            case .string:
                dictionary[key] = entry.stringValue
            case .boolean:
                dictionary[key] = entry.boolValue
            case .integer:
                guard let value = Int64(entry.numberText.trimmingCharacters(in: .whitespacesAndNewlines)) else {
                    error = "Configuration \"\(key)\" must be a whole number."
                    return nil
                }
                dictionary[key] = NSNumber(value: value)
            case .real:
                guard let value = Double(entry.numberText.trimmingCharacters(in: .whitespacesAndNewlines)), value.isFinite else {
                    error = "Configuration \"\(key)\" must be a number."
                    return nil
                }
                dictionary[key] = NSNumber(value: value)
            }
        }
        guard PropertyListSerialization.propertyList(dictionary, isValidFor: .xml),
              let data = try? PropertyListSerialization.data(fromPropertyList: dictionary, format: .xml, options: 0),
              let string = String(data: data, encoding: .utf8) else {
            error = "The feature flag values could not be converted to a plist."
            return nil
        }
        return string
    }

    private static func isValidKey(_ key: String) -> Bool {
        let pattern = #"^[A-Za-z0-9][A-Za-z0-9_.-]{0,159}$"#
        return key.range(of: pattern, options: .regularExpression) != nil
    }

    private func apply(_ parsed: ([AdminFeatureFlag], [AdminFlagConfigEntry])) {
        flags = parsed.0
        config = parsed.1
        loadedFlags = parsed.0
        loadedConfig = parsed.1
        loadedUpdatedAt = updatedAt
    }

    private static func parse(plist: String) -> ([AdminFeatureFlag], [AdminFlagConfigEntry])? {
        guard let data = plist.data(using: .utf8),
              let object = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil),
              let dictionary = object as? [String: Any] else {
            return nil
        }
        var flags: [AdminFeatureFlag] = []
        var config: [AdminFlagConfigEntry] = []
        for (key, value) in dictionary {
            if key.hasSuffix(".isEnabled") {
                guard let fields = value as? [String: Any],
                      let enabled = fields["IsEnabled"] as? Bool,
                      let phaseRaw = fields["DevelopmentPhase"] as? String,
                      let phase = AdminFeaturePhase(rawValue: phaseRaw) ?? AdminFeaturePhase(rawValue: phaseRaw.capitalized),
                      let platformRaw = fields["SupportedPlatform"] as? String,
                      let platform = AdminFeaturePlatform(rawValue: platformRaw) ?? AdminFeaturePlatform(rawValue: platformRaw.lowercased()) else {
                    continue
                }
                flags.append(AdminFeatureFlag(identifier: key, isEnabled: enabled, phase: phase, platform: platform))
            } else if let value = value as? String {
                config.append(AdminFlagConfigEntry(key: key, kind: .string, stringValue: value, boolValue: false, numberText: "0"))
            } else if let number = value as? NSNumber {
                if CFGetTypeID(number) == CFBooleanGetTypeID() {
                    config.append(AdminFlagConfigEntry(key: key, kind: .boolean, stringValue: "", boolValue: number.boolValue, numberText: "0"))
                } else {
                    let double = number.doubleValue
                    if double.rounded() == double {
                        config.append(AdminFlagConfigEntry(key: key, kind: .integer, stringValue: "", boolValue: false, numberText: String(number.int64Value)))
                    } else {
                        config.append(AdminFlagConfigEntry(key: key, kind: .real, stringValue: "", boolValue: false, numberText: String(double)))
                    }
                }
            }
        }
        flags.sort { $0.identifier < $1.identifier }
        config.sort { $0.key < $1.key }
        return (flags, config)
    }
}
