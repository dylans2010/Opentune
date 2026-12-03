import Combine
import Foundation

// MARK: - DJ voice profile store
//
// Durable home of the listener's DJ voice profiles. Profiles live in
// `Application Support/OpenTune/DJVoice/profiles.json` (authoritative user
// data, alongside the other feature stores); the active profile id lives in
// UserDefaults under `djvoice.activeProfileId` so it can be read without
// touching the file.
//
// Loading never crashes and never throws: a missing file means a fresh
// install (built-ins), a corrupt file means the same fallback with a note
// recorded in `loadNotes`. Validation on load: an unknown voice id falls
// back to the default voice with a note, out-of-range numbers are clamped
// by the profile decoder, and unknown enum raw values fall back to their
// defaults by the same decoder. Imported profiles are validated strictly
// instead (see `importProfile`).

/// The on-disk shape of the DJ voice store. Versioned so a future schema
/// can migrate instead of discarding the listener's profiles.
public struct DJVoiceProfileStoreDocument: Codable, Sendable, Equatable {
    public static let currentSchemaVersion = 1

    public var schemaVersion: Int
    public var profiles: [DJVoiceProfile]
    public var activeProfileId: UUID?
    public var favoriteVoiceIds: Set<String>
    public var recentlyUsedVoiceIds: [String]

    public init(
        schemaVersion: Int = Self.currentSchemaVersion,
        profiles: [DJVoiceProfile] = DJVoiceProfile.builtInPresets,
        activeProfileId: UUID? = nil,
        favoriteVoiceIds: Set<String> = [],
        recentlyUsedVoiceIds: [String] = []
    ) {
        self.schemaVersion = schemaVersion
        self.profiles = profiles
        self.activeProfileId = activeProfileId
        self.favoriteVoiceIds = favoriteVoiceIds
        self.recentlyUsedVoiceIds = recentlyUsedVoiceIds
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        schemaVersion = try c.decodeIfPresent(Int.self, forKey: .schemaVersion) ?? Self.currentSchemaVersion
        profiles = try c.decodeIfPresent([DJVoiceProfile].self, forKey: .profiles) ?? []
        activeProfileId = try c.decodeIfPresent(UUID.self, forKey: .activeProfileId)
        favoriteVoiceIds = try c.decodeIfPresent(Set<String>.self, forKey: .favoriteVoiceIds) ?? []
        recentlyUsedVoiceIds = try c.decodeIfPresent([String].self, forKey: .recentlyUsedVoiceIds) ?? []
    }
}

/// Errors from importing a DJ voice profile. Descriptions are generic
/// user-facing copy; they never name the model.
public enum DJVoiceProfileImportError: Error, LocalizedError, Sendable {
    case invalidData
    case unsupportedSchemaVersion(Int)
    case wrongKind(String?)
    case missingField(String)
    /// The profile names a voice that is not in the catalog. `fallbackVoiceId`
    /// is the voice the caller can offer as a replacement.
    case unknownVoice(id: String, fallbackVoiceId: String)

    public var errorDescription: String? {
        switch self {
        case .invalidData:
            return "This DJ voice profile could not be read."
        case .unsupportedSchemaVersion(let version):
            return "This DJ voice profile was made with a newer version of OpenTune (\(version)) and cannot be imported."
        case .wrongKind(let kind):
            return "This file is not a DJ voice profile\(kind.map { " (\($0))" } ?? "")."
        case .missingField(let field):
            return "This DJ voice profile is missing its \(field)."
        case .unknownVoice(let id, _):
            return "This DJ voice profile uses the voice “\(id)”, which is not available in this version of OpenTune."
        }
    }
}

@MainActor
public final class DJVoiceProfileManager: ObservableObject {
    public static let shared = DJVoiceProfileManager()

    /// UserDefaults key for the active profile id.
    public static let activeProfileDefaultsKey = "djvoice.activeProfileId"
    public static let maxRecentlyUsedVoices = 8

    public static var builtInProfiles: [DJVoiceProfile] { DJVoiceProfile.builtInPresets }

    @Published public private(set) var profiles: [DJVoiceProfile]
    @Published public private(set) var activeProfile: DJVoiceProfile
    @Published public private(set) var favoriteVoiceIds: Set<String>
    @Published public private(set) var recentlyUsedVoiceIds: [String]
    /// Notes recorded while loading (unknown voice corrected, corrupt file
    /// replaced with defaults). Read-only diagnostics for settings UI.
    @Published public private(set) var loadNotes: [String]

    public init() {
        let loaded = Self.loadFromDisk()
        var profiles = loaded.document.profiles
        let notes = loaded.notes
        if profiles.isEmpty {
            profiles = Self.builtInProfiles
        }
        self.profiles = profiles
        self.favoriteVoiceIds = Set(loaded.document.favoriteVoiceIds.filter(DJVoiceCatalog.contains(id:)))
        self.recentlyUsedVoiceIds = Array(
            loaded.document.recentlyUsedVoiceIds.filter(DJVoiceCatalog.contains(id:)).prefix(Self.maxRecentlyUsedVoices)
        )
        self.loadNotes = notes
        let activeId = UserDefaults.standard.string(forKey: Self.activeProfileDefaultsKey)
            .flatMap(UUID.init(uuidString:))
            ?? loaded.document.activeProfileId
        if let activeId, let match = profiles.first(where: { $0.id == activeId }) {
            self.activeProfile = match
        } else {
            self.activeProfile = profiles.first ?? DJVoiceProfile.default
        }
    }

    // MARK: - Persistence

    public static var storeDirectory: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("OpenTune/DJVoice", isDirectory: true)
    }

    public static var storeURL: URL {
        storeDirectory.appendingPathComponent("profiles.json", isDirectory: false)
    }

    private struct LoadedStore {
        var document: DJVoiceProfileStoreDocument
        var notes: [String]
        var hadFile: Bool
    }

    /// Raw voice ids straight from the stored JSON, before the profile
    /// decoder normalizes them. Used to notice — and note — voices that
    /// had to fall back to the default.
    private static func rawVoiceIds(in data: Data) -> [String] {
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let profiles = json["profiles"] as? [[String: Any]] else { return [] }
        return profiles.compactMap { $0["voiceId"] as? String }
    }

    private static func loadFromDisk() -> LoadedStore {
        let url = storeURL
        guard let data = try? Data(contentsOf: url) else {
            return LoadedStore(document: DJVoiceProfileStoreDocument(), notes: [], hadFile: false)
        }
        do {
            let document = try JSONDecoder().decode(DJVoiceProfileStoreDocument.self, from: data)
            var notes: [String] = []
            for voiceId in Set(rawVoiceIds(in: data)) where !DJVoiceCatalog.contains(id: voiceId) {
                notes.append("A saved DJ voice profile used the unavailable voice “\(voiceId)”, so it now uses the default voice.")
            }
            return LoadedStore(document: document, notes: notes, hadFile: true)
        } catch {
            return LoadedStore(
                document: DJVoiceProfileStoreDocument(),
                notes: ["The saved DJ voice profiles were damaged and could not be read, so the built-in profiles were restored."],
                hadFile: true
            )
        }
    }

    private func save() {
        let document = DJVoiceProfileStoreDocument(
            profiles: profiles,
            activeProfileId: activeProfile.id,
            favoriteVoiceIds: favoriteVoiceIds,
            recentlyUsedVoiceIds: recentlyUsedVoiceIds
        )
        let url = Self.storeURL
        do {
            try FileManager.default.createDirectory(at: Self.storeDirectory, withIntermediateDirectories: true)
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.sortedKeys]
            try encoder.encode(document).write(to: url, options: .atomic)
        } catch {
            // Best effort: profiles stay live in memory for this session.
            // A failed save must never crash the DJ or lose the session.
        }
        UserDefaults.standard.set(activeProfile.id.uuidString, forKey: Self.activeProfileDefaultsKey)
    }

    /// Re-reads the store from disk, replacing in-memory state. Used after
    /// a backup restore writes a new profiles file.
    public func reloadFromDisk() {
        let loaded = Self.loadFromDisk()
        var profiles = loaded.document.profiles
        if profiles.isEmpty { profiles = Self.builtInProfiles }
        self.profiles = profiles
        self.favoriteVoiceIds = Set(loaded.document.favoriteVoiceIds.filter(DJVoiceCatalog.contains(id:)))
        self.recentlyUsedVoiceIds = Array(
            loaded.document.recentlyUsedVoiceIds.filter(DJVoiceCatalog.contains(id:)).prefix(Self.maxRecentlyUsedVoices)
        )
        self.loadNotes = loaded.notes
        let activeId = UserDefaults.standard.string(forKey: Self.activeProfileDefaultsKey)
            .flatMap(UUID.init(uuidString:))
            ?? loaded.document.activeProfileId
        if let activeId, let match = profiles.first(where: { $0.id == activeId }) {
            self.activeProfile = match
        } else {
            self.activeProfile = profiles.first ?? DJVoiceProfile.default
        }
    }

    // MARK: - CRUD

    @discardableResult
    public func createProfile(named name: String, basedOn: DJVoiceProfile?) -> DJVoiceProfile {
        let base = basedOn ?? DJVoiceProfile.default
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        var profile = base
        profile.id = UUID()
        profile.name = trimmed.isEmpty ? "Untitled DJ Voice" : trimmed
        let now = Date()
        profile.createdAt = now
        profile.updatedAt = now
        profiles.append(profile)
        save()
        return profile
    }

    public func renameProfile(_ id: UUID, to name: String) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let index = profiles.firstIndex(where: { $0.id == id }) else { return }
        profiles[index].name = trimmed
        profiles[index].updatedAt = Date()
        if activeProfile.id == id { activeProfile = profiles[index] }
        save()
    }

    @discardableResult
    public func duplicateProfile(_ id: UUID) -> DJVoiceProfile? {
        guard let source = profiles.first(where: { $0.id == id }) else { return nil }
        var copy = source
        copy.id = UUID()
        copy.name = "\(source.name) Copy"
        let now = Date()
        copy.createdAt = now
        copy.updatedAt = now
        profiles.append(copy)
        save()
        return copy
    }

    public func deleteProfile(_ id: UUID) {
        guard profiles.contains(where: { $0.id == id }) else { return }
        profiles.removeAll { $0.id == id }
        if profiles.isEmpty {
            profiles = Self.builtInProfiles
        }
        if activeProfile.id == id {
            activeProfile = profiles.first ?? DJVoiceProfile.default
        }
        save()
    }

    public func selectProfile(_ id: UUID) {
        guard let match = profiles.first(where: { $0.id == id }) else { return }
        activeProfile = match
        save()
    }

    /// Mutates the active profile in place. The voice id is re-validated
    /// after the mutation (unknown -> default voice) and the language
    /// follows the voice, so a profile can never end up with a voice and
    /// language that disagree.
    public func updateActiveProfile(_ mutate: (inout DJVoiceProfile) -> Void) {
        var profile = activeProfile
        mutate(&profile)
        if !DJVoiceCatalog.contains(id: profile.voiceId) {
            profile.voiceId = DJVoiceCatalog.defaultVoiceId
        }
        profile.language = DJVoiceCatalog.language(forVoiceId: profile.voiceId) ?? "en-US"
        profile.customInstructions = DJVoiceProfile.clampedInstructions(profile.customInstructions)
        profile.updatedAt = Date()
        activeProfile = profile
        if let index = profiles.firstIndex(where: { $0.id == profile.id }) {
            profiles[index] = profile
        }
        save()
    }

    /// Restores the built-in profile set and makes the default profile
    /// active. Favorites and recently used voices are the listener's own
    /// voice choices, not profiles, so they are left alone.
    public func resetToDefaults() {
        profiles = Self.builtInProfiles
        activeProfile = DJVoiceProfile.default
        loadNotes = []
        save()
    }

    // MARK: - Favorites & recents

    public func toggleFavoriteVoice(_ id: String) {
        guard DJVoiceCatalog.contains(id: id) else { return }
        if favoriteVoiceIds.contains(id) {
            favoriteVoiceIds.remove(id)
        } else {
            favoriteVoiceIds.insert(id)
        }
        save()
    }

    public func recordVoiceUse(_ id: String) {
        guard DJVoiceCatalog.contains(id: id) else { return }
        recentlyUsedVoiceIds.removeAll { $0 == id }
        recentlyUsedVoiceIds.insert(id, at: 0)
        if recentlyUsedVoiceIds.count > Self.maxRecentlyUsedVoices {
            recentlyUsedVoiceIds = Array(recentlyUsedVoiceIds.prefix(Self.maxRecentlyUsedVoices))
        }
        save()
    }

    // MARK: - Import / export

    private struct ExportEnvelope: Codable {
        var schemaVersion: Int
        var kind: String
        var profile: DJVoiceProfile
    }

    /// Exports one profile as versioned JSON. The export carries the
    /// profile only — never listening history, cached commentary,
    /// credentials or model weights.
    public func exportProfile(_ id: UUID) throws -> Data {
        guard let profile = profiles.first(where: { $0.id == id }) else {
            throw DJVoiceProfileImportError.missingField("profile")
        }
        let envelope = ExportEnvelope(schemaVersion: 1, kind: "opentune.djvoice.profile", profile: profile)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return try encoder.encode(envelope)
    }

    /// Imports a profile exported by `exportProfile`. Validation:
    /// - the JSON must decode and carry `schemaVersion` 1 and kind
    ///   `opentune.djvoice.profile`;
    /// - `id`, `name` and `voiceId` must be present and non-empty
    ///   (checked against the raw JSON, since the profile decoder
    ///   supplies defaults for missing keys);
    /// - the voice id must exist in the catalog — otherwise a typed
    ///   `unknownVoice` error is thrown naming the voice and offering the
    ///   default voice as a replacement (the caller UI handles the offer);
    /// - the language must be one the catalog supports for that voice; a
    ///   mismatched language is corrected to the voice's language;
    /// - out-of-range numbers are clamped by the profile decoder.
    /// An imported profile whose id already exists gets a fresh id. The
    /// profile is stored but not selected; the caller decides.
    public func importProfile(_ data: Data) throws -> DJVoiceProfile {
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw DJVoiceProfileImportError.invalidData
        }
        guard let version = json["schemaVersion"] as? Int else {
            throw DJVoiceProfileImportError.missingField("schemaVersion")
        }
        guard version == 1 else {
            throw DJVoiceProfileImportError.unsupportedSchemaVersion(version)
        }
        guard json["kind"] as? String == "opentune.djvoice.profile" else {
            throw DJVoiceProfileImportError.wrongKind(json["kind"] as? String)
        }
        guard let profileJSON = json["profile"] as? [String: Any] else {
            throw DJVoiceProfileImportError.missingField("profile")
        }
        guard let rawName = profileJSON["name"] as? String,
              !rawName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw DJVoiceProfileImportError.missingField("name")
        }
        guard let rawVoiceId = profileJSON["voiceId"] as? String, !rawVoiceId.isEmpty else {
            throw DJVoiceProfileImportError.missingField("voiceId")
        }
        guard DJVoiceCatalog.contains(id: rawVoiceId) else {
            throw DJVoiceProfileImportError.unknownVoice(id: rawVoiceId, fallbackVoiceId: DJVoiceCatalog.defaultVoiceId)
        }
        let profileData: Data
        do {
            profileData = try JSONSerialization.data(withJSONObject: profileJSON)
        } catch {
            throw DJVoiceProfileImportError.invalidData
        }
        var profile: DJVoiceProfile
        do {
            profile = try JSONDecoder().decode(DJVoiceProfile.self, from: profileData)
        } catch {
            throw DJVoiceProfileImportError.invalidData
        }
        // The profile decoder already clamped ranges and unknown enums;
        // the language follows the voice by construction.
        if profiles.contains(where: { $0.id == profile.id }) {
            profile.id = UUID()
        }
        let now = Date()
        profile.updatedAt = now
        profiles.append(profile)
        save()
        return profile
    }
}
