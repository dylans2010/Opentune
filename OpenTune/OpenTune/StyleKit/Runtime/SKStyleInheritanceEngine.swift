import Foundation

// MARK: - Style inheritance
//
// A profile can inherit whole categories from another profile. The inherited
// categories are named explicitly, which keeps resolution deterministic: an
// edited value never silently disappears because a base changed, and a user can
// reset one category back to the inherited value without leaving the editor.

struct SKProfileInheritance: Codable, Hashable, Sendable {
    var baseProfileID: String
    var inheritedCategories: [SKStyleCategory]

    init(baseProfileID: String, inheritedCategories: [SKStyleCategory] = SKStyleCategory.allCases) {
        self.baseProfileID = baseProfileID
        self.inheritedCategories = inheritedCategories
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        baseProfileID = try c.decode(String.self, forKey: .baseProfileID)
        inheritedCategories = try c.decodeIfPresent([SKStyleCategory].self, forKey: .inheritedCategories)
            ?? SKStyleCategory.allCases
    }
}

enum SKStyleInheritanceEngine {
    static let maximumDepth = 8

    struct Resolution: Sendable {
        /// Flattened profiles keyed by id — category values already merged.
        var profiles: [String: SKStyleProfile] = [:]
        /// Parent chain per profile, e.g. ["custom.a", "builtin.b"].
        var chains: [String: [String]] = [:]
        /// Profile ids whose chain loops back on itself.
        var cycles: [String] = []
        /// Profile id → base id that does not exist.
        var missingBases: [String: String] = [:]
    }

    /// Flattens every profile once. Cycles and missing bases fall back to the
    /// profile's own values and are reported instead of throwing.
    static func resolve(
        profiles: [SKStyleProfile],
        inheritances: [String: SKProfileInheritance]
    ) -> Resolution {
        let byID = Dictionary(uniqueKeysWithValues: profiles.map { ($0.id, $0) })
        var result = Resolution()
        var resolved: [String: SKStyleProfile] = [:]

        func flatten(_ id: String, path: [String]) -> SKStyleProfile? {
            if let done = resolved[id] { return done }
            guard var profile = byID[id] else { return nil }
            guard let inheritance = inheritances[id] else {
                resolved[id] = profile
                return profile
            }
            guard byID[inheritance.baseProfileID] != nil else {
                result.missingBases[id] = inheritance.baseProfileID
                resolved[id] = profile
                return profile
            }
            guard !path.contains(inheritance.baseProfileID), path.count < maximumDepth else {
                if !result.cycles.contains(id) { result.cycles.append(id) }
                resolved[id] = profile
                return profile
            }
            guard let base = flatten(inheritance.baseProfileID, path: path + [inheritance.baseProfileID]) else {
                resolved[id] = profile
                return profile
            }
            for category in inheritance.inheritedCategories {
                profile.setCategory(category, from: base)
            }
            resolved[id] = profile
            return profile
        }

        for profile in profiles {
            _ = flatten(profile.id, path: [profile.id])
            var chain: [String] = []
            var cursor: String? = profile.id
            var seen: Set<String> = []
            while let current = cursor, let inheritance = inheritances[current] {
                guard !seen.contains(inheritance.baseProfileID), chain.count < maximumDepth else {
                    if !result.cycles.contains(profile.id) { result.cycles.append(profile.id) }
                    break
                }
                seen.insert(inheritance.baseProfileID)
                chain.append(inheritance.baseProfileID)
                cursor = inheritances[inheritance.baseProfileID] == nil ? nil : inheritance.baseProfileID
            }
            if !chain.isEmpty { result.chains[profile.id] = chain }
        }

        result.profiles = resolved
        return result
    }

    /// The value a category would take from the base profile, if any.
    static func inheritedValue(
        category: SKStyleCategory,
        profileID: String,
        profiles: [SKStyleProfile],
        inheritances: [String: SKProfileInheritance]
    ) -> Any? {
        guard let inheritance = inheritances[profileID],
              inheritance.inheritedCategories.contains(category) else { return nil }
        let resolution = resolve(profiles: profiles, inheritances: inheritances)
        guard var base = resolution.profiles[inheritance.baseProfileID] else { return nil }
        base.id = profileID
        return base.categoryValue(category)
    }
}
