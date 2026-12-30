import Foundation

enum PKPlanDuration: Codable, Hashable, Sendable {
    case lifetime
    case days(Int)

    init(days: Int?, isLifetime: Bool) {
        if isLifetime || days == nil {
            self = .lifetime
        } else {
            self = .days(max(1, days ?? 30))
        }
    }

    var dayCount: Int? {
        switch self {
        case .lifetime: return nil
        case .days(let count): return count
        }
    }
}

struct PKPlan: Codable, Hashable, Identifiable, Sendable {
    let id: String
    var name: String
    var shortDescription: String
    var description: String
    var icon: String
    var accentColor: String
    var secondaryColor: String
    var isEnabled: Bool
    var isPublic: Bool
    var displayPriority: Int
    var durationDays: Int?
    var isLifetime: Bool
    var isFree: Bool
    var maxDevices: Int?
    var metadata: [String: PKJSONValue]?
    var createdAt: Date?
    var updatedAt: Date?
    var features: [PKFeature]?

    enum CodingKeys: String, CodingKey {
        case id, name, description, icon, metadata, features
        case shortDescription = "short_description"
        case accentColor = "accent_color"
        case secondaryColor = "secondary_color"
        case isEnabled = "is_enabled"
        case isPublic = "is_public"
        case displayPriority = "display_priority"
        case durationDays = "duration_days"
        case isLifetime = "is_lifetime"
        case isFree = "is_free"
        case maxDevices = "max_devices"
        case createdAt = "created_at"
        case updatedAt = "updated_at"
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let id = try c.decode(String.self, forKey: .id)
        self.id = id
        self.name = try c.decodeIfPresent(String.self, forKey: .name) ?? id
        self.shortDescription = try c.decodeIfPresent(String.self, forKey: .shortDescription) ?? ""
        self.description = try c.decodeIfPresent(String.self, forKey: .description) ?? ""
        self.icon = try c.decodeIfPresent(String.self, forKey: .icon) ?? "star.fill"
        self.accentColor = try c.decodeIfPresent(String.self, forKey: .accentColor) ?? "#8B5CF6"
        self.secondaryColor = try c.decodeIfPresent(String.self, forKey: .secondaryColor) ?? "#1C1C1E"
        self.isEnabled = try c.decodeIfPresent(Bool.self, forKey: .isEnabled) ?? true
        self.isPublic = try c.decodeIfPresent(Bool.self, forKey: .isPublic) ?? true
        self.displayPriority = try c.decodeIfPresent(Int.self, forKey: .displayPriority) ?? 100
        self.durationDays = try c.decodeIfPresent(Int.self, forKey: .durationDays)
        self.isLifetime = try c.decodeIfPresent(Bool.self, forKey: .isLifetime) ?? false
        self.isFree = try c.decodeIfPresent(Bool.self, forKey: .isFree) ?? (id == PKConstants.freePlanID)
        self.maxDevices = try c.decodeIfPresent(Int.self, forKey: .maxDevices)
        self.metadata = try c.decodeIfPresent([String: PKJSONValue].self, forKey: .metadata)
        self.createdAt = try c.decodeIfPresent(Date.self, forKey: .createdAt)
        self.updatedAt = try c.decodeIfPresent(Date.self, forKey: .updatedAt)
        self.features = try c.decodeIfPresent([PKFeature].self, forKey: .features)
    }

    init(
        id: String, name: String, shortDescription: String = "", description: String = "",
        icon: String = "star.fill", accentColor: String = "#8B5CF6", secondaryColor: String = "#1C1C1E",
        isEnabled: Bool = true, isPublic: Bool = true, displayPriority: Int = 100,
        durationDays: Int? = 30, isLifetime: Bool = false, isFree: Bool = false,
        maxDevices: Int? = nil, features: [PKFeature]? = nil
    ) {
        self.id = id
        self.name = name
        self.shortDescription = shortDescription
        self.description = description
        self.icon = icon
        self.accentColor = accentColor
        self.secondaryColor = secondaryColor
        self.isEnabled = isEnabled
        self.isPublic = isPublic
        self.displayPriority = displayPriority
        self.durationDays = durationDays
        self.isLifetime = isLifetime
        self.isFree = isFree
        self.maxDevices = maxDevices
        self.metadata = nil
        self.createdAt = nil
        self.updatedAt = nil
        self.features = features
    }

    var duration: PKPlanDuration {
        PKPlanDuration(days: isFree ? nil : durationDays, isLifetime: isLifetime || isFree)
    }

    var resolvedFeatures: [PKFeature] {
        features ?? []
    }

    /// Number of active redeemed personal devices allowed by the server policy.
    var activatedDeviceLimit: Int? {
        guard !isFree else { return nil }
        if let maxDevices, maxDevices > 0 { return maxDevices }
        if case .object(let policy)? = metadata?["device_policy"],
           case .number(let value)? = policy["max_active_redeemed_devices"], value > 0 {
            return Int(value)
        }
        return nil
    }

    var deviceAllowanceText: String {
        guard let limit = activatedDeviceLimit else { return "No paid key required" }
        return "\(limit) activated device\(limit == 1 ? "" : "s")"
    }
}

struct PKPlanCatalog: Codable, Sendable {
    var plans: [PKPlan]
    var freePlan: PKPlan?
    var updatedAt: Date

    init(plans: [PKPlan], freePlan: PKPlan? = nil, updatedAt: Date = Date()) {
        self.plans = plans
        self.freePlan = freePlan
        self.updatedAt = updatedAt
    }

    var paidPlans: [PKPlan] {
        plans.filter { !$0.isFree && $0.isEnabled && $0.isPublic }
            .sorted { ($0.displayPriority, $0.name) < ($1.displayPriority, $1.name) }
    }

    var free: PKPlan {
        freePlan ?? plans.first(where: { $0.isFree || $0.id == PKConstants.freePlanID })
            ?? PKPlan(id: PKConstants.freePlanID, name: "Listenify Free", shortDescription: "The core Listenify experience.", icon: "music.note", accentColor: "#8E8E93", durationDays: nil, isLifetime: true, isFree: true)
    }

    func plan(id: String) -> PKPlan? {
        plans.first(where: { $0.id == id })
    }
}

enum PKPlanStatus: String, Codable, Sendable, Equatable {
    case free
    case active
    case expired
    case revoked

    var title: String {
        switch self {
        case .free: return "Free"
        case .active: return "Active"
        case .expired: return "Expired"
        case .revoked: return "Revoked"
        }
    }

    var isActive: Bool { self == .active }
}
