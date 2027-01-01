import Foundation
import Observation

enum AdminSection: String, CaseIterable, Identifiable, Sendable {
    case overview
    case deviceLimits
    case featureFlags
    case credentials
    case idempotency
    case devices
    case fulfillments
    case replacementChallenges
    case securityEvents
    case restrictions
    case playbackSessions
    case jobs
    case atomicRPCs
    case watchFaceTemplates

    var id: String { rawValue }

    var title: String {
        switch self {
        case .overview: return "Overview"
        case .deviceLimits: return "Device Limits"
        case .featureFlags: return "Feature Flags"
        case .credentials: return "Credential Registry"
        case .idempotency: return "Idempotency"
        case .devices: return "Device Registry"
        case .fulfillments: return "Fulfillments"
        case .replacementChallenges: return "Replacement Challenges"
        case .securityEvents: return "Security Events"
        case .restrictions: return "Restrictions"
        case .playbackSessions: return "Playback Sessions"
        case .jobs: return "Jobs"
        case .atomicRPCs: return "Atomic RPCs"
        case .watchFaceTemplates: return "Watch Face Templates"
        }
    }

    var systemImage: String {
        switch self {
        case .overview: return "gauge.with.dots.needle.33percent"
        case .deviceLimits: return "laptopcomputer.and.iphone"
        case .featureFlags: return "flag.fill"
        case .credentials: return "key.horizontal.fill"
        case .idempotency: return "arrow.triangle.2.circlepath"
        case .devices: return "desktopcomputer"
        case .fulfillments: return "shippingbox.fill"
        case .replacementChallenges: return "arrow.triangle.swap"
        case .securityEvents: return "exclamationmark.shield.fill"
        case .restrictions: return "person.crop.circle.badge.xmark"
        case .playbackSessions: return "play.circle.fill"
        case .jobs: return "list.bullet.rectangle.portrait.fill"
        case .atomicRPCs: return "atom"
        case .watchFaceTemplates: return "applewatch.radiowaves.left.and.right"
        }
    }

}

@MainActor
@Observable
final class ManagementModel {
    let client = AdminAPIClient()
    let deviceLimits = DeviceLimitsManager()
    let featureFlags = FeatureFlagsManager()
    let credentials = CredentialRegistryManager()
    let idempotency = IdempotencyManager()
    let devices = DeviceRegistryManager()
    let fulfillments = FulfillmentsManager()
    let replacementChallenges = ReplacementChallengesManager()
    let securityEvents = SecurityEventsManager()
    let restrictions = RestrictionsManager()
    let playbackSessions = PlaybackSessionsManager()
    let jobs = JobsManager()
    let atomicRPCs = AtomicRPCManager()
    let watchFaceTemplates = WatchFaceTemplatesManager()

    var selectedSection: AdminSection = .overview
    private(set) var overviewStats: AdminOverviewResponse.Stats?
    private(set) var actorRole: String?
    private(set) var overviewLoading = false
    var overviewError: String?

    var canSupport: Bool {
        guard let actorRole else { return false }
        return ["support", "admin", "owner"].contains(actorRole)
    }

    var canAdmin: Bool {
        guard let actorRole else { return false }
        return ["admin", "owner"].contains(actorRole)
    }

    var isOwner: Bool { actorRole == "owner" }

    func setToken(_ token: String?) async {
        await client.setAccessToken(token)
        if token == nil {
            actorRole = nil
            overviewStats = nil
        }
    }

    func loadOverview() async {
        overviewLoading = true
        overviewError = nil
        defer { overviewLoading = false }
        do {
            let response: AdminOverviewResponse = try await client.get("/admin/overview")
            overviewStats = response.stats
            actorRole = response.actorRole
        } catch {
            overviewError = error.localizedDescription
        }
    }

    func refreshCurrentSection() async {
        switch selectedSection {
        case .overview: await loadOverview()
        case .deviceLimits: await deviceLimits.load(client: client)
        case .featureFlags: await featureFlags.load(client: client)
        case .credentials: await credentials.load(client: client)
        case .idempotency: await idempotency.load(client: client)
        case .devices: await devices.load(client: client)
        case .fulfillments: await fulfillments.load(client: client)
        case .replacementChallenges: await replacementChallenges.load(client: client)
        case .securityEvents: await securityEvents.load(client: client)
        case .restrictions: await restrictions.load(client: client)
        case .playbackSessions: await playbackSessions.load(client: client)
        case .jobs: await jobs.load(client: client)
        case .atomicRPCs: break
        case .watchFaceTemplates: await watchFaceTemplates.load(client: client)
        }
    }
}
