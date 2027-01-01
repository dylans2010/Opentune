import Foundation
import Observation

/// Central PaidKit entry point. Owns observable membership state and the
/// centralized feature access API. The `com.Listenify.PaidPlans.isEnabled`
/// feature flag controls feature availability, never server authorization.
@MainActor
@Observable
final class PKManager {
    static let shared = PKManager()

    enum MembershipSource: String, Sendable {
        case none
        case server
        case offline
    }

    enum PatreonPhase: Equatable, Sendable {
        case idle
        case starting
        case authorizing
        case verifying
        case refreshing
        case disconnecting
    }

    // Observable state
    private(set) var planCatalog: PKPlanCatalog
    private(set) var currentPlan: PKPlan
    private(set) var currentEntitlement: PKEntitlement?
    private(set) var features: [PKFeature] = []
    private(set) var activeFeatureIDs: Set<String> = []
    private(set) var membershipStatus: PKPlanStatus = .free
    private(set) var redemptionHistory: [PKRedemptionRecord] = []
    private(set) var membershipEvents: [PKMembershipEvent] = []
    private(set) var allEntitlements: [PKEntitlement] = []
    private(set) var isLoadingPlans = false
    private(set) var isRefreshing = false
    private(set) var lastUpdated: Date?
    private(set) var lastError: PKError?
    private(set) var offlineValidUntil: Date?
    private(set) var membershipSource: MembershipSource = .none
    private(set) var accountID: String?
    private(set) var lastActivationResponse: PKActivationResponse?
    private(set) var patreonStatus: PKPatreonStatus?
    private(set) var patreonPhase: PatreonPhase = .idle
    private(set) var patreonError: String?
    private(set) var patreonNotice: String?
    private(set) var isLoadingPatreon = false

    @ObservationIgnored private let configuration: PKConfiguration
    @ObservationIgnored private let backend: PKBackendClient
    @ObservationIgnored private let resolver = PKAccountResolver()
    @ObservationIgnored private let cache: PKCacheManager
    @ObservationIgnored private let offlineManager: PKOfflineManager
    @ObservationIgnored private let featureAccess = PKFeatureAccessManager()
    @ObservationIgnored private let planManager = PKPlanManager()
    @ObservationIgnored private let planRepository: PKPlanRepository
    @ObservationIgnored private let entitlementManager: PKEntitlementManager
    @ObservationIgnored private let activationManager: PKActivationManager
    @ObservationIgnored private let expirationManager = PKExpirationManager()
    @ObservationIgnored private let revocationManager = PKRevocationManager()
    @ObservationIgnored private let syncManager: PKSyncManager
    @ObservationIgnored private var started = false
    @ObservationIgnored private var lastRefresh: Date?
    @ObservationIgnored private var flagObserver: NSObjectProtocol?

    var isEnabled: Bool {
        FeatureFlags.isEnabled(FeatureFlags.paidPlans)
    }

    var isAuthenticated: Bool { accountID != nil }

    var paidPlans: [PKPlan] { planManager.paidPlans }
    var freePlan: PKPlan { planManager.freePlan }

    private init(configuration: PKConfiguration = .shared) {
        self.configuration = configuration
        let backend = PKBackendClient(configuration: configuration)
        self.backend = backend
        self.cache = PKCacheManager.shared
        self.offlineManager = PKOfflineManager(publicKeyRaw: configuration.snapshotPublicKey)
        self.planRepository = PKPlanRepository(backend: backend, cache: PKCacheManager.shared)
        self.entitlementManager = PKEntitlementManager(offline: offlineManager, cache: PKCacheManager.shared)
        self.activationManager = PKActivationManager(backend: backend)
        self.syncManager = PKSyncManager(configuration: configuration)
        let cachedCatalog = planRepository.cachedCatalog() ?? PKPlanCatalog(plans: [])
        self.planCatalog = cachedCatalog
        self.currentPlan = cachedCatalog.free
        self.planManager.apply(cachedCatalog)
    }

    func configure(
        accountIDProvider: @escaping @MainActor () -> String?,
        tokenProvider: @escaping @MainActor () async throws -> String
    ) {
        resolver.accountIDProvider = accountIDProvider
        resolver.tokenProvider = tokenProvider
    }

    /// Starts PaidKit once at app launch. Cheap: cache only, network deferred.
    func start() {
        guard !started else { return }
        started = true
        syncManager.onAccountChanged = { [weak self] accountID in
            self?.handleRealtimeChange(accountID: accountID)
        }
        flagObserver = NotificationCenter.default.addObserver(
            forName: .featureFlagsDidChange,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.featureFlagDidChange()
            }
        }
        if isEnabled {
            cache.purgeExpiredAccountCache()
            accountDidChange(accountID: resolver.accountID)
            Task {
                await loadCatalogIfNeeded()
                await checkUserSubscriptionPlan()
            }
        }
    }

    private func featureFlagDidChange() {
        if isEnabled {
            if membershipSource == .none, let accountID = resolver.accountID {
                accountDidChange(accountID: accountID)
            }
        } else {
            // Preserve cached entitlements; only stop network and sync work.
            syncManager.stop()
        }
    }

    // MARK: - Account lifecycle

    func accountDidChange(accountID newAccountID: String?) {
        let normalized = newAccountID?.trimmingCharacters(in: .whitespacesAndNewlines)
        let newID = (normalized?.isEmpty == false) ? normalized : nil
        if newID == accountID { return }
        let previous = accountID
        if let newID {
            if let previous, previous != newID {
                cache.clearAccount(previous)
            }
            accountID = newID
            revocationManager.reset()
            lastError = nil
            patreonStatus = nil
            patreonPhase = .idle
            patreonError = nil
            patreonNotice = nil
            isLoadingPatreon = false
            if let cached = cache.loadFreshState(accountID: newID) {
                applyServerState(cached)
            } else if let offlineMembership = entitlementManager.cachedOfflineMembership(accountID: newID, catalog: planCatalog) {
                applyMembership(offlineMembership, source: .offline)
            } else {
                resetMembershipToFree()
            }
            syncManager.start(accountID: newID)
            if isEnabled {
                Task {
                    await loadCatalogIfNeeded()
                    await checkUserSubscriptionPlan()
                }
            }
        } else {
            if let previous {
                cache.clearAccount(previous)
            }
            resetAllAccountState()
        }
    }

    func handleSignOut() {
        let previous = accountID ?? resolver.accountID
        if let previous {
            cache.clearAccount(previous)
        }
        resetAllAccountState()
    }

    private func resetAllAccountState() {
        syncManager.stop()
        expirationManager.cancel()
        revocationManager.reset()
        accountID = nil
        lastError = nil
        lastActivationResponse = nil
        lastRefresh = nil
        offlineValidUntil = nil
        patreonStatus = nil
        patreonPhase = .idle
        patreonError = nil
        patreonNotice = nil
        isLoadingPatreon = false
        membershipSource = .none
        redemptionHistory = []
        membershipEvents = []
        allEntitlements = []
        resetMembershipToFree()
    }

    private func resetMembershipToFree() {
        currentPlan = planCatalog.free
        currentEntitlement = nil
        features = []
        activeFeatureIDs = []
        membershipStatus = .free
    }

    private func handleRealtimeChange(accountID changedAccount: String) {
        guard isEnabled, changedAccount == accountID else { return }
        Task { await refreshEntitlements(force: true) }
    }

    func handleForeground() {
        guard isEnabled else { return }
        let current = resolver.accountID
        if current != accountID {
            accountDidChange(accountID: current)
            return
        }
        guard current != nil else { return }
        Task {
            await loadCatalogIfNeeded()
            await checkUserSubscriptionPlan()
        }
    }

    // MARK: - Plans

    func loadCatalogIfNeeded() async {
        guard isEnabled, !isLoadingPlans else { return }
        isLoadingPlans = true
        defer { isLoadingPlans = false }
        do {
            let catalog = try await planRepository.refreshCatalog()
            planCatalog = catalog
            planManager.apply(catalog)
            if membershipStatus == .free {
                currentPlan = catalog.free
            }
        } catch let error as PKError {
            if planCatalog.plans.isEmpty { lastError = error }
        } catch {
            if planCatalog.plans.isEmpty { lastError = .network }
        }
    }

    // MARK: - Entitlements

    /// App-start and foreground subscription check. A fresh cached answer is
    /// shown immediately without a network call; after 24 hours the old cache
    /// is deleted and the account status and subscription are fetched again.
    func checkUserSubscriptionPlan(force: Bool = false) async {
        guard isEnabled else { return }
        guard let requestedAccount = accountID ?? resolver.accountID else { return }
        if accountID == nil { accountDidChange(accountID: requestedAccount) }
        if !force {
            if let cached = cache.loadFreshState(accountID: requestedAccount) {
                if currentEntitlement == nil || membershipSource != .server {
                    applyServerState(cached)
                }
                lastError = nil
                return
            }
        }
        await refreshEntitlements(force: true)
    }

    func refreshEntitlements(force: Bool = true) async {
        guard isEnabled else { return }
        guard let requestedAccount = accountID ?? resolver.accountID else { return }
        if accountID == nil { accountDidChange(accountID: requestedAccount) }
        guard !isRefreshing else { return }
        if !force, let lastRefresh, Date().timeIntervalSince(lastRefresh) < PKConstants.refreshDebounceSeconds {
            return
        }
        isRefreshing = true
        defer { isRefreshing = false }
        do {
            let token = try await resolver.freshToken()
            let state = try await backend.fetchEntitlements(token: token)
            guard state.accountID == requestedAccount, accountID == requestedAccount else { return }
            applyServerState(state)
        } catch let error as PKError {
            handleRefreshFailure(error)
        } catch {
            handleRefreshFailure(.network)
        }
    }

    private func applyServerState(_ state: PKEntitlementStateResponse, fetchedAt: Date = Date()) {
        guard state.accountID == accountID else { return }
        allEntitlements = state.entitlements ?? []
        redemptionHistory = state.history ?? []
        membershipEvents = state.events ?? []
        revocationManager.apply(entitlements: allEntitlements)
        // Refresh plan details from the catalog when available.
        let catalog = planCatalog
        let membership = entitlementManager.resolve(state: state, catalog: catalog)
        applyMembership(membership, source: .server)
        if let snapshot = state.snapshot {
            if let validUntil = entitlementManager.verifyAndStore(snapshot: snapshot, accountID: state.accountID) {
                offlineValidUntil = validUntil
            }
        }
        cache.saveState(state, fetchedAt: fetchedAt)
        lastUpdated = fetchedAt
        lastRefresh = fetchedAt
        lastError = nil
        let expiry = (membership.entitlement?.isLifetime == true) ? nil : membership.entitlement?.expiresAt
        expirationManager.schedule(expiresAt: expiry) { [weak self] in
            self?.membershipDidExpire()
        }
    }

    private func handleRefreshFailure(_ error: PKError) {
        lastError = error
        // Use a previously verified offline snapshot if one is still valid.
        if membershipStatus != .active, let accountID,
           let offlineMembership = entitlementManager.cachedOfflineMembership(accountID: accountID, catalog: planCatalog) {
            applyMembership(offlineMembership, source: .offline)
            return
        }
        if membershipSource == .server, let accountID,
           let offlineMembership = entitlementManager.cachedOfflineMembership(accountID: accountID, catalog: planCatalog) {
            offlineValidUntil = offlineMembership.offlineValidUntil
        }
    }

    private func applyMembership(_ membership: PKResolvedMembership, source: MembershipSource) {
        currentPlan = membership.plan
        currentEntitlement = membership.entitlement
        features = membership.features
        activeFeatureIDs = entitlementManager.resolver.activeFeatureIDs(from: membership)
        membershipStatus = membership.status
        membershipSource = source
        if source == .offline {
            offlineValidUntil = membership.offlineValidUntil
        }
    }

    private func membershipDidExpire() {
        let now = Date()
        if let entitlement = currentEntitlement, !entitlement.isActive(at: now) {
            resetMembershipToFree()
            membershipStatus = entitlement.revokedAt != nil ? .revoked : .expired
            currentEntitlement = entitlement
            features = []
            activeFeatureIDs = []
        }
    }

    // MARK: - Activation

    func redeem(activationKey: String) async -> Result<PKActivationResponse, PKActivationError> {
        guard isEnabled else { return .failure(.paidPlansUnavailable) }
        guard let accountID = resolver.accountID else { return .failure(.authenticationRequired) }
        let token: String
        do {
            token = try await resolver.freshToken()
        } catch {
            return .failure(.authenticationRequired)
        }
        do {
            let response = try await activationManager.activate(rawKey: activationKey, token: token)
            lastActivationResponse = response
            if let state = response.state, state.accountID == accountID {
                applyServerState(state)
            } else {
                await refreshEntitlements(force: true)
            }
            return .success(response)
        } catch let error as PKActivationError {
            return .failure(error)
        } catch {
            return .failure(.temporaryBackendFailure)
        }
    }

    // MARK: - Patreon

    var isPatreonBusy: Bool { patreonPhase != .idle || isLoadingPatreon }

    func loadPatreonStatusIfNeeded() async {
        guard patreonStatus == nil else { return }
        await loadPatreonStatus()
    }

    func loadPatreonStatus() async {
        guard isEnabled, !isLoadingPatreon else { return }
        guard let requestedAccount = accountID ?? resolver.accountID else {
            patreonStatus = nil
            return
        }
        if accountID == nil { accountDidChange(accountID: requestedAccount) }
        isLoadingPatreon = true
        defer { isLoadingPatreon = false }
        do {
            let token = try await resolver.freshToken()
            let status = try await backend.fetchPatreonStatus(token: token)
            guard accountID == requestedAccount else { return }
            patreonStatus = status
            patreonError = nil
        } catch let error as PKError {
            if patreonStatus == nil { patreonError = patreonMessage(error) }
        } catch {
            if patreonStatus == nil { patreonError = "Patreon is temporarily unavailable. Try again." }
        }
    }

    /// Starts Patreon OAuth and returns the authorize URL. The app opens it
    /// with the system authentication session; tokens never reach the app.
    func startPatreonConnect() async -> URL? {
        guard isEnabled else {
            patreonError = "Paid Plans are currently unavailable."
            return nil
        }
        guard resolver.accountID != nil || accountID != nil else {
            patreonError = "Sign in to your Listenify account first."
            return nil
        }
        guard patreonPhase == .idle else { return nil }
        patreonError = nil
        patreonNotice = nil
        patreonPhase = .starting
        do {
            let token = try await resolver.freshToken()
            let response = try await backend.startPatreonConnect(token: token)
            guard let url = URL(string: response.authorizeUrl) else {
                patreonPhase = .idle
                patreonError = "Patreon linking returned an invalid address."
                return nil
            }
            patreonPhase = .authorizing
            return url
        } catch let error as PKError {
            patreonPhase = .idle
            patreonError = patreonMessage(error)
            return nil
        } catch {
            patreonPhase = .idle
            patreonError = "Patreon linking is temporarily unavailable. Try again."
            return nil
        }
    }

    func handlePatreonAuthCancelled() {
        patreonPhase = .idle
        patreonError = nil
        patreonNotice = "Patreon connection was cancelled."
    }

    func handlePatreonAuthFailed() {
        patreonPhase = .idle
        patreonError = "Could not open Patreon. Check your connection and try again."
    }

    /// Handles the `listenify://patreon/complete` callback. Only a status and
    /// an error reason are accepted; no token is ever in the URL.
    func handlePatreonCallback(url: URL) async {
        guard url.scheme?.lowercased() == "listenify", url.host?.lowercased() == "patreon" else { return }
        guard isEnabled else { return }
        patreonPhase = .verifying
        patreonError = nil
        patreonNotice = nil
        let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        let status = items.first(where: { $0.name == "status" })?.value ?? "error"
        let reason = items.first(where: { $0.name == "reason" })?.value ?? ""
        switch status {
        case "connected":
            patreonNotice = "Patreon is connected."
        case "connected_pending":
            patreonNotice = "Patreon is connected. Membership check is pending. Tap Refresh Membership."
        case "cancelled":
            patreonNotice = "Patreon connection was cancelled."
        default:
            patreonError = patreonReasonMessage(reason)
        }
        patreonPhase = .idle
        guard accountID != nil || resolver.accountID != nil else { return }
        await refreshEntitlements(force: true)
        await loadPatreonStatus()
    }

    func refreshPatreonMembership() async {
        guard isEnabled else { return }
        guard patreonStatus?.isLinked == true else {
            patreonError = "Connect Patreon first."
            return
        }
        guard patreonPhase == .idle, !isLoadingPatreon else { return }
        guard let requestedAccount = accountID ?? resolver.accountID else { return }
        patreonPhase = .refreshing
        patreonError = nil
        patreonNotice = nil
        do {
            let token = try await resolver.freshToken()
            let (status, reconcile) = try await backend.refreshPatreonMembership(token: token)
            guard accountID == requestedAccount else { return }
            patreonStatus = status
            applyPatreonReconcile(reconcile, status: status)
        } catch let error as PKError {
            patreonError = patreonMessage(error)
        } catch {
            patreonError = "Patreon is temporarily unavailable. Try again."
        }
        patreonPhase = .idle
        await refreshEntitlements(force: true)
    }

    func disconnectPatreon() async {
        guard isEnabled else { return }
        guard patreonPhase == .idle, !isLoadingPatreon else { return }
        guard patreonStatus?.isLinked == true else {
            patreonError = "No Patreon account is linked."
            return
        }
        guard let requestedAccount = accountID ?? resolver.accountID else { return }
        patreonPhase = .disconnecting
        patreonError = nil
        patreonNotice = nil
        do {
            let token = try await resolver.freshToken()
            let status = try await backend.disconnectPatreon(token: token)
            guard accountID == requestedAccount else { return }
            patreonStatus = status
            patreonNotice = "Patreon disconnected."
        } catch let error as PKError {
            patreonError = patreonMessage(error)
        } catch {
            patreonError = "Could not disconnect Patreon. Try again."
        }
        patreonPhase = .idle
        await refreshEntitlements(force: true)
    }

    private func applyPatreonReconcile(_ reconcile: PKPatreonReconcile?, status: PKPatreonStatus) {
        guard let reconcile else {
            if status.status == "active" { patreonNotice = "Patreon membership verified." }
            return
        }
        if reconcile.transient == true {
            patreonError = "Patreon could not be reached. Your existing membership is kept until it expires. Try again later."
            return
        }
        switch reconcile.status {
        case "verified":
            patreonNotice = "Patreon membership verified."
        case "reauthorization_required":
            patreonError = "Patreon needs you to reconnect your account."
        case "unknown_tier":
            patreonNotice = "Your Patreon tier is not mapped to a Listenify plan yet."
        case "free_member", "no_membership":
            patreonNotice = "Patreon did not confirm an active paid membership."
        case "cancelled":
            patreonNotice = "Your Patreon membership is cancelled."
        case "declined":
            patreonError = "Patreon reported a declined payment. Update your payment method on Patreon."
        case "error":
            patreonError = "Patreon membership could not be verified. Try again later."
        default:
            break
        }
    }

    private func patreonMessage(_ error: PKError) -> String {
        switch error {
        case .server(let code, let message):
            switch code {
            case "PATREON_NOT_CONFIGURED": return "Patreon linking is not configured yet."
            case "PATREON_ALREADY_LINKED": return message
            case "NOT_LINKED": return "No Patreon account is linked."
            default: return message
            }
        case .network: return "Could not reach Listenify. Check your connection and try again."
        case .rateLimited: return "Too many attempts. Wait a few minutes and try again."
        case .unauthorized, .authenticationRequired: return "Sign in to your Listenify account first."
        case .forbidden: return "This account cannot perform that action."
        default: return error.localizedDescription
        }
    }

    private func patreonReasonMessage(_ reason: String) -> String {
        switch reason {
        case "invalid_state", "state_expired":
            return "The Patreon sign-in expired or was already used. Try again."
        case "missing_state", "missing_code":
            return "Patreon did not return a complete sign-in response. Try again."
        case "exchange_failed", "identity_failed", "verification_failed":
            return "Patreon could not be verified. Try again."
        case "insufficient_scope":
            return "Patreon did not grant the permissions Listenify needs."
        case "account_already_linked":
            return "Your account is already linked to a different Patreon account. Disconnect Patreon first."
        case "patreon_already_linked":
            return "This Patreon account is already linked to another Listenify account."
        case "server_not_configured":
            return "Patreon linking is not configured yet."
        case "authorization_failed", "cancelled":
            return "Patreon authorization was not completed."
        case "rate_limited":
            return "Too many attempts. Wait a few minutes and try again."
        case "reauthorization_required":
            return "Patreon needs you to reconnect your account."
        default:
            return "Could not connect Patreon. Try again."
        }
    }

    // MARK: - Feature access

    /// Centralized check for future paid feature integration.
    /// Example: `if PKManager.shared.hasAccess(to: .advancedStyleKit) { ... }`
    func hasAccess(to feature: PKFeature) -> Bool {
        featureAccess.hasAccess(
            to: feature,
            activeFeatureIDs: activeFeatureIDs,
            membershipActive: membershipStatus == .active && isEntitlementCurrentlyValid
        )
    }

    var isEntitlementCurrentlyValid: Bool {
        guard let entitlement = currentEntitlement else { return false }
        if revocationManager.isRevoked(entitlement) { return false }
        return entitlement.isActive()
    }

    /// True when the active membership came from an activation key rather
    /// than from Patreon.
    var hasKeyActivatedPlan: Bool {
        guard membershipStatus == .active, let entitlement = currentEntitlement else { return false }
        let normalized = entitlement.source.lowercased()
        if normalized.contains("patreon") { return false }
        if normalized.contains("key") || normalized.contains("redemption") || normalized.contains("license") {
            return true
        }
        return entitlement.licenseKeyID != nil || entitlement.redemptionID != nil
    }

    var isLifetimeMembership: Bool {
        currentEntitlement?.isLifetime == true && membershipStatus == .active
    }

    var membershipExpiresAt: Date? {
        guard membershipStatus == .active, let entitlement = currentEntitlement, !entitlement.isLifetime else { return nil }
        return entitlement.expiresAt
    }

    var remainingMembershipDays: Int? {
        guard let expiresAt = membershipExpiresAt else { return nil }
        let seconds = expiresAt.timeIntervalSinceNow
        guard seconds > 0 else { return 0 }
        return Int(ceil(seconds / 86_400))
    }

    func plan(id: String) -> PKPlan? {
        if currentPlan.id == id { return currentPlan }
        return planCatalog.plan(id: id)
    }

    func planName(for id: String) -> String {
        plan(id: id)?.name ?? id.capitalized
    }
}
