import Foundation

// MARK: - Profile manager
//
// User-facing profile operations layered on SKStyleManager: search, organize,
// compare, merge, category-level restore.

@MainActor
@Observable
final class SKProfileManager {
    static let shared = SKProfileManager()

    private let manager = SKStyleManager.shared

    private init() {}

    // MARK: Queries

    func profiles(matching query: String, includeArchived: Bool = false) -> [SKStyleProfile] {
        let all = manager.profiles.filter { includeArchived || !$0.isArchived }
        guard !query.trimmingCharacters(in: .whitespaces).isEmpty else { return all }
        return all.filter {
            $0.name.localizedCaseInsensitiveContains(query)
                || $0.styleDescription.localizedCaseInsensitiveContains(query)
                || $0.author.localizedCaseInsensitiveContains(query)
        }
    }

    // MARK: Create / organize

    func createProfile(named name: String, basedOn sourceID: String? = nil) -> SKStyleProfile {
        var profile: SKStyleProfile
        if let sourceID, let source = manager.profile(id: sourceID) {
            profile = source
            profile.id = UUID().uuidString
            profile.isBuiltIn = false
        } else {
            profile = SKStyleProfile(name: name)
        }
        profile.name = name
        profile.createdAt = Date()
        profile.modifiedAt = Date()
        manager.saveProfile(profile)
        return profile
    }

    func mergeProfiles(_ ids: [String], named name: String, categories: [SKStyleCategory]? = nil) -> SKStyleProfile? {
        guard let primaryID = ids.first, let primary = manager.profile(id: primaryID) else { return nil }
        var merged = primary
        merged.id = UUID().uuidString
        merged.name = name
        merged.isBuiltIn = false
        merged.createdAt = Date()
        merged.modifiedAt = Date()
        let wanted = categories ?? SKStyleCategory.allCases
        for id in ids.dropFirst() {
            guard let source = manager.profile(id: id) else { continue }
            for category in wanted {
                merged.setCategory(category, from: source)
            }
        }
        manager.saveProfile(merged)
        return merged
    }

    /// Applies one category from `sourceID` onto `targetID` and saves it.
    func restoreCategory(_ category: SKStyleCategory, from sourceID: String, into targetID: String) {
        guard let source = manager.profile(id: sourceID),
              var target = manager.profile(id: targetID) else { return }
        target.setCategory(category, from: source)
        manager.saveProfile(target)
    }

    func compare(_ a: SKStyleProfile, _ b: SKStyleProfile) -> [SKStyleCategory] {
        SKStyleCategory.allCases.filter { category in
            !isSameCategory(a, b, category)
        }
    }

    private func isSameCategory(_ a: SKStyleProfile, _ b: SKStyleProfile, _ category: SKStyleCategory) -> Bool {
        switch category {
        case .lyrics: return a.lyrics == b.lyrics
        case .player: return a.player == b.player
        case .theme: return a.theme == b.theme
        case .artwork: return a.artwork == b.artwork
        case .layout: return a.layout == b.layout
        case .typography: return a.typography == b.typography
        case .motion: return a.motion == b.motion
        case .effects: return a.effects == b.effects
        case .haptics: return a.haptics == b.haptics
        case .components: return a.components == b.components
        case .audioExperience: return a.audioExperience == b.audioExperience
        }
    }

    /// Restores all built-in profiles to their shipped configurations.
    func restoreBuiltIns() {
        for builtIn in SKStyleRegistry.builtInProfiles() {
            manager.saveProfile(builtIn)
        }
    }
}
