import Foundation
#if canImport(GoogleMobileAds) && os(iOS)
@preconcurrency import GoogleMobileAds
#if canImport(UserMessagingPlatform)
@preconcurrency import UserMessagingPlatform
#endif
import UIKit
#endif

/// Isolated Google AdMob adapter. Google Mobile Ads APIs are used only in this
/// file; the rest of Listenify talks to `AKAdProvider`.
///
/// AdMob supports iOS only. Other Apple platforms report the provider as
/// unavailable and gracefully fall back to any other configured provider.
@MainActor
public final class AKGoogleAdMobProvider: NSObject, AKAdProvider, AKAdConsentHandling {
    public nonisolated let identifier = AKAdProviderIdentifier.googleAdMob
    public nonisolated let displayName = "Google AdMob"
    public nonisolated let capabilities = AKAdProviderCapabilities(
        supportedAdTypes: [.native, .banner, .rewarded, .interstitial],
        requiresConsent: true,
        supportsTestAds: true,
        supportsNativeRendering: true,
        supportsBannerRendering: true,
        supportsFullScreenPresentation: true,
        supportsAudio: false,
        supportsVideo: false,
        supportsImpressionCallbacks: true,
        supportsClickCallbacks: true,
        supportsRequestCancellation: true,
        requiresNetwork: true,
        isMockOnly: false
    )

    /// Provider-reported SDK callbacks forwarded to `AKAdManager`.
    public var onReportedEvent: (@MainActor @Sendable (AKAdProviderReportedEvent) -> Void)?

    private var configuration: AKAdProviderConfiguration?
    private var effectiveIdentifiers: AKAdUnitIdentifiers = .empty
    private var initialization: AKAdProviderInitializationState = .uninitialized
    private var configurationValid = false
    private var configurationDetail: String? = "Not configured"
    private var lastError: String?
    private var didStartSDK = false

    #if canImport(GoogleMobileAds) && os(iOS)
    private struct PendingNativeLoad {
        let loader: AdLoader
        let request: AKAdRequest
        let responseID: UUID
        let continuation: CheckedContinuation<AKAdResponse, Error>
    }

    private struct PendingBannerLoad {
        let banner: BannerView
        let request: AKAdRequest
        let responseID: UUID
        let continuation: CheckedContinuation<AKAdResponse, Error>
    }

    private var loadedNativeAds: [String: NativeAd] = [:]
    private var loadedBanners: [String: BannerView] = [:]
    private var loadedInterstitials: [String: InterstitialAd] = [:]
    private var loadedRewarded: [String: RewardedAd] = [:]
    private var pendingNative: [UUID: PendingNativeLoad] = [:]
    private var nativeByLoader: [ObjectIdentifier: UUID] = [:]
    private var pendingBanner: [UUID: PendingBannerLoad] = [:]
    private var bannerByView: [ObjectIdentifier: UUID] = [:]
    private var nativeResponseIDByAd: [ObjectIdentifier: UUID] = [:]
    private var fullScreenResponseIDByAd: [ObjectIdentifier: UUID] = [:]
    private var presentationCallbacks: [UUID: @MainActor @Sendable (AKAdPresentationEvent) -> Void] = [:]
    private var cancelledRequests: Set<UUID> = []
    private var rewardedEarned: Set<UUID> = []
    #endif

    public override init() {
        super.init()
    }

    // MARK: - AKAdProvider

    public nonisolated func status() async -> AKAdProviderStatus {
        await statusOnMain()
    }

    public nonisolated func initialize(configuration: AKAdProviderConfiguration) async {
        await initializeOnMain(configuration: configuration)
    }

    public nonisolated func load(_ request: AKAdRequest) async throws -> AKAdResponse {
        try await loadOnMain(request)
    }

    public nonisolated func cancel(requestID: UUID) async {
        await cancelOnMain(requestID: requestID)
    }

    public nonisolated func recordImpression(for response: AKAdResponse) async {
        // AdMob records impressions through its own SDK delegate callbacks,
        // which are forwarded through `onReportedEvent`.
    }

    public nonisolated func recordClick(for response: AKAdResponse) async {
        // AdMob records clicks through its own SDK delegate callbacks, which
        // are forwarded through `onReportedEvent`.
    }

    public nonisolated func clearCache() async {
        await clearCacheOnMain()
    }

    // MARK: - Consent bridge

    public nonisolated func refreshConsentStatus() async -> AKAdConsentStatus {
        await refreshConsentOnMain()
    }

    /// Gathers consent, present a privacy message form when required, and
    /// return the resulting status. Only call this when advertising is enabled.
    @discardableResult
    public func gatherConsent(from viewController: AnyObject?) async -> AKAdConsentStatus {
        #if canImport(GoogleMobileAds) && os(iOS) && canImport(UserMessagingPlatform)
        let parameters = RequestParameters()
        _ = await withCheckedContinuation { (continuation: CheckedContinuation<Error?, Never>) in
            ConsentInformation.shared.requestConsentInfoUpdate(with: parameters) { error in
                continuation.resume(returning: error)
            }
        }
        let presenter = (viewController as? UIViewController) ?? Self.topViewController()
        if let presenter {
            do {
                try await ConsentForm.loadAndPresentIfRequired(from: presenter)
            } catch {
                lastError = "Consent form error: \(error.localizedDescription)"
            }
        }
        return Self.mapConsentStatus()
        #else
        return .unknown
        #endif
    }

    /// Presents the UMP privacy options form when Google requires an entry
    /// point. Hosts call this only from an explicit user action.
    @discardableResult
    public func presentPrivacyOptionsForm(from viewController: AnyObject?) async -> Bool {
        #if canImport(GoogleMobileAds) && os(iOS) && canImport(UserMessagingPlatform)
        guard ConsentInformation.shared.privacyOptionsRequirementStatus == .required else { return false }
        guard let presenter = (viewController as? UIViewController) ?? Self.topViewController() else {
            lastError = "No view controller is available to present the privacy options form."
            return false
        }
        do {
            try await ConsentForm.presentPrivacyOptionsForm(from: presenter)
            return true
        } catch {
            lastError = "Privacy options form error: \(error.localizedDescription)"
            return false
        }
        #else
        return false
        #endif
    }

    /// Whether Google requires a privacy options entry point for this user.
    public nonisolated func privacyOptionsFormRequired() async -> Bool {
        await privacyOptionsFormRequiredOnMain()
    }

    private func privacyOptionsFormRequiredOnMain() -> Bool {
        #if canImport(GoogleMobileAds) && os(iOS) && canImport(UserMessagingPlatform)
        return ConsentInformation.shared.privacyOptionsRequirementStatus == .required
        #else
        return false
        #endif
    }

    // MARK: - Main-actor implementation

    private func statusOnMain() -> AKAdProviderStatus {
        let platformSupported = Self.isPlatformSupported
        return AKAdProviderStatus(
            identifier: identifier,
            displayName: displayName,
            initialization: platformSupported ? initialization : .unavailable("Google Mobile Ads supports iOS only"),
            isAvailable: platformSupported,
            availabilityDetail: platformSupported ? nil : "Google Mobile Ads supports iOS only.",
            isConfigurationValid: configurationValid,
            configurationDetail: configurationDetail,
            supportedAdTypes: capabilities.supportedAdTypes,
            isTestMode: configuration?.isTestMode ?? true,
            requiresConsent: capabilities.requiresConsent,
            isMockOnly: false,
            lastError: lastError
        )
    }

    private func initializeOnMain(configuration: AKAdProviderConfiguration) async {
        self.configuration = configuration
        guard Self.isPlatformSupported else {
            initialization = .unavailable("Google Mobile Ads supports iOS only")
            configurationValid = false
            configurationDetail = "AdMob is not available on this platform."
            return
        }

        let resolved = configuration.adUnitIdentifiers.isEmpty && configuration.isTestMode
            ? AKAdUnitIdentifiers.googleTest
            : configuration.adUnitIdentifiers
        effectiveIdentifiers = resolved

        guard !resolved.isEmpty else {
            configurationValid = false
            configurationDetail = "AdMob application ID and unit IDs are not configured."
            initialization = .failed("Missing AdMob identifiers")
            return
        }
        let infoAppID = Bundle.main.object(forInfoDictionaryKey: "GADApplicationIdentifier") as? String
        guard let infoAppID, !infoAppID.isEmpty, infoAppID != "$(ADKIT_ADMOB_APP_ID)" else {
            configurationValid = false
            configurationDetail = "GADApplicationIdentifier is missing from Info.plist."
            initialization = .failed("Missing GADApplicationIdentifier")
            return
        }
        guard configuration.isTestMode || configuration.environment.isProduction == false || infoAppID == resolved.applicationID else {
            configurationValid = false
            configurationDetail = "GADApplicationIdentifier does not match the configured application ID."
            initialization = .failed("AdMob application ID mismatch")
            return
        }

        configurationValid = true
        configurationDetail = configuration.isTestMode ? "Test advertisements (official Google demo IDs)" : "Production configuration"

        guard !didStartSDK else {
            initialization = .ready
            return
        }

        initialization = .initializing
        #if canImport(GoogleMobileAds) && os(iOS)
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            MobileAds.shared.start { _ in
                continuation.resume()
            }
        }
        didStartSDK = true
        initialization = .ready
        #else
        initialization = .unavailable("Google Mobile Ads supports iOS only")
        #endif
    }

    private func cancelOnMain(requestID: UUID) async {
        #if canImport(GoogleMobileAds) && os(iOS)
        cancelledRequests.insert(requestID)
        for (id, pending) in pendingNative where pending.request.id == requestID {
            pendingNative.removeValue(forKey: id)
            nativeByLoader.removeValue(forKey: ObjectIdentifier(pending.loader))
            pending.continuation.resume(throwing: AKAdError.cancelled)
        }
        for (id, pending) in pendingBanner where pending.request.id == requestID {
            pendingBanner.removeValue(forKey: id)
            bannerByView.removeValue(forKey: ObjectIdentifier(pending.banner))
            pending.banner.delegate = nil
            pending.continuation.resume(throwing: AKAdError.cancelled)
        }
        #endif
    }

    private func clearCacheOnMain() {
        #if canImport(GoogleMobileAds) && os(iOS)
        loadedNativeAds.removeAll()
        loadedBanners.removeAll()
        loadedInterstitials.removeAll()
        loadedRewarded.removeAll()
        nativeResponseIDByAd.removeAll()
        fullScreenResponseIDByAd.removeAll()
        presentationCallbacks.removeAll()
        rewardedEarned.removeAll()
        #endif
    }

    private func loadOnMain(_ request: AKAdRequest) async throws -> AKAdResponse {
        guard Self.isPlatformSupported else {
            throw AKAdError.providerUnavailable("Google Mobile Ads supports iOS only")
        }
        guard initialization.isReady else {
            if case .failed(let reason) = initialization {
                throw AKAdError.configurationInvalid(reason)
            }
            throw AKAdError.providerNotInitialized(displayName)
        }
        guard capabilities.supportedAdTypes.contains(request.adType) else {
            throw AKAdError.providerDoesNotSupportFormat(displayName, request.adType)
        }
        guard let unitID = effectiveIdentifiers.unitID(for: request.adType), !unitID.isEmpty else {
            throw AKAdError.configurationInvalid("No AdMob unit ID is configured for \(request.adType.displayName).")
        }

        #if canImport(GoogleMobileAds) && os(iOS)
        if cancelledRequests.remove(request.id) != nil {
            throw AKAdError.cancelled
        }
        let started = Date()
        let responseID = UUID()
        switch request.adType {
        case .native:
            return try await loadNative(request: request, unitID: unitID, responseID: responseID, started: started)
        case .banner:
            return try await loadBanner(request: request, unitID: unitID, responseID: responseID, started: started)
        case .rewarded:
            return try await loadRewarded(request: request, unitID: unitID, responseID: responseID, started: started)
        case .interstitial:
            return try await loadInterstitial(request: request, unitID: unitID, responseID: responseID, started: started)
        default:
            throw AKAdError.providerDoesNotSupportFormat(displayName, request.adType)
        }
        #else
        throw AKAdError.providerUnavailable("Google Mobile Ads supports iOS only")
        #endif
    }

    // MARK: - iOS AdMob loading

    #if canImport(GoogleMobileAds) && os(iOS)
    /// Builds a Google request that forces non-personalized ads unless the
    /// host explicitly allowed personalization and the request allows it.
    private func makeRequest(for request: AKAdRequest) -> Request {
        let adRequest = Request()
        let allowPersonalized = configuration?.allowPersonalizedAds ?? false
        if request.context.nonPersonalized || !allowPersonalized {
            let extras = Extras()
            extras.additionalParameters = ["npa": "1"]
            adRequest.register(extras)
        }
        return adRequest
    }

    private func loadNative(
        request: AKAdRequest,
        unitID: String,
        responseID: UUID,
        started: Date
    ) async throws -> AKAdResponse {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<AKAdResponse, Error>) in
            let loader = AdLoader(
                adUnitID: unitID,
                rootViewController: Self.topViewController(),
                adTypes: [.native],
                options: nil
            )
            loader.delegate = self
            let pendingID = UUID()
            pendingNative[pendingID] = PendingNativeLoad(
                loader: loader,
                request: request,
                responseID: responseID,
                continuation: continuation
            )
            nativeByLoader[ObjectIdentifier(loader)] = pendingID
            loader.load(makeRequest(for: request))
        }
    }

    private func loadBanner(
        request: AKAdRequest,
        unitID: String,
        responseID: UUID,
        started: Date
    ) async throws -> AKAdResponse {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<AKAdResponse, Error>) in
            let width = Self.bannerWidth()
            let adSize = largeAnchoredAdaptiveBanner(width: width)
            let banner = BannerView(adSize: adSize)
            banner.adUnitID = unitID
            banner.rootViewController = Self.topViewController()
            banner.delegate = self
            let pendingID = UUID()
            pendingBanner[pendingID] = PendingBannerLoad(
                banner: banner,
                request: request,
                responseID: responseID,
                continuation: continuation
            )
            bannerByView[ObjectIdentifier(banner)] = pendingID
            banner.load(makeRequest(for: request))
        }
    }

    private func loadInterstitial(
        request: AKAdRequest,
        unitID: String,
        responseID: UUID,
        started: Date
    ) async throws -> AKAdResponse {
        do {
            let ad = try await InterstitialAd.load(with: unitID, request: makeRequest(for: request))
            if cancelledRequests.remove(request.id) != nil {
                throw AKAdError.cancelled
            }
            ad.fullScreenContentDelegate = self
            let key = responseID.uuidString
            loadedInterstitials[key] = ad
            fullScreenResponseIDByAd[ObjectIdentifier(ad)] = responseID
            let now = Date()
            return makeResponse(
                request: request,
                responseID: responseID,
                creative: makeCreative(
                    request: request,
                    responseID: responseID,
                    headline: "Advertisement",
                    body: nil,
                    callToAction: nil,
                    duration: nil
                ),
                started: started,
                loadedAt: now
            )
        } catch let error as AKAdError {
            throw error
        } catch {
            lastError = error.localizedDescription
            throw AKAdError.loadFailed(error.localizedDescription)
        }
    }

    private func loadRewarded(
        request: AKAdRequest,
        unitID: String,
        responseID: UUID,
        started: Date
    ) async throws -> AKAdResponse {
        do {
            let ad = try await RewardedAd.load(with: unitID, request: makeRequest(for: request))
            if cancelledRequests.remove(request.id) != nil {
                throw AKAdError.cancelled
            }
            ad.fullScreenContentDelegate = self
            let key = responseID.uuidString
            loadedRewarded[key] = ad
            fullScreenResponseIDByAd[ObjectIdentifier(ad)] = responseID
            let now = Date()
            return makeResponse(
                request: request,
                responseID: responseID,
                creative: makeCreative(
                    request: request,
                    responseID: responseID,
                    headline: "Rewarded Advertisement",
                    body: "Watch the advertisement to receive your reward.",
                    callToAction: ad.adReward.type,
                    duration: nil
                ),
                started: started,
                loadedAt: now
            )
        } catch let error as AKAdError {
            throw error
        } catch {
            lastError = error.localizedDescription
            throw AKAdError.loadFailed(error.localizedDescription)
        }
    }

    private func makeCreative(
        request: AKAdRequest,
        responseID: UUID,
        headline: String,
        body: String?,
        callToAction: String?,
        duration: Double?
    ) -> AKAdCreative {
        AKAdCreative(
            advertiserName: "Google AdMob",
            headline: headline,
            body: body,
            callToAction: callToAction,
            disclosure: .advertisement,
            durationSeconds: duration,
            campaignID: nil,
            isTest: configuration?.isTestMode ?? true,
            providerCreativeID: responseID.uuidString,
            metadata: [
                "provider": identifier,
                "format": request.adType.rawValue,
                "test": (configuration?.isTestMode ?? true) ? "true" : "false",
            ]
        )
    }

    private func makeResponse(
        request: AKAdRequest,
        responseID: UUID,
        creative: AKAdCreative,
        started: Date,
        loadedAt: Date
    ) -> AKAdResponse {
        lastError = nil
        return AKAdResponse(
            id: responseID,
            requestID: request.id,
            providerID: identifier,
            placement: request.placement,
            adType: request.adType,
            creative: creative,
            loadedAt: loadedAt,
            expiresAt: loadedAt.addingTimeInterval(3600),
            loadDuration: max(0, loadedAt.timeIntervalSince(started)),
            isTestAd: configuration?.isTestMode ?? true,
            isDebugTest: request.context.isDebugTest
        )
    }

    private func finishNativeLoad(pendingID: UUID, result: Result<NativeAd, Error>) {
        guard let pending = pendingNative.removeValue(forKey: pendingID) else { return }
        nativeByLoader.removeValue(forKey: ObjectIdentifier(pending.loader))
        switch result {
        case .success(let nativeAd):
            nativeAd.delegate = self
            let key = pending.responseID.uuidString
            loadedNativeAds[key] = nativeAd
            nativeResponseIDByAd[ObjectIdentifier(nativeAd)] = pending.responseID
            let now = Date()
            let creative = makeCreative(
                request: pending.request,
                responseID: pending.responseID,
                headline: nativeAd.headline ?? "Advertisement",
                body: nativeAd.body,
                callToAction: nativeAd.callToAction,
                duration: nil
            )
            pending.continuation.resume(returning: makeResponse(
                request: pending.request,
                responseID: pending.responseID,
                creative: creative,
                started: now,
                loadedAt: now
            ))
        case .failure(let error):
            lastError = error.localizedDescription
            pending.continuation.resume(throwing: error as? AKAdError ?? AKAdError.loadFailed(error.localizedDescription))
        }
    }

    private func finishBannerLoad(pendingID: UUID, result: Result<BannerView, Error>) {
        guard let pending = pendingBanner.removeValue(forKey: pendingID) else { return }
        bannerByView.removeValue(forKey: ObjectIdentifier(pending.banner))
        switch result {
        case .success(let banner):
            let key = pending.responseID.uuidString
            loadedBanners[key] = banner
            let now = Date()
            let creative = makeCreative(
                request: pending.request,
                responseID: pending.responseID,
                headline: "Advertisement",
                body: nil,
                callToAction: nil,
                duration: nil
            )
            pending.continuation.resume(returning: makeResponse(
                request: pending.request,
                responseID: pending.responseID,
                creative: creative,
                started: now,
                loadedAt: now
            ))
        case .failure(let error):
            pending.banner.delegate = nil
            lastError = error.localizedDescription
            pending.continuation.resume(throwing: error as? AKAdError ?? AKAdError.loadFailed(error.localizedDescription))
        }
    }

    private func reported(_ event: AKAdProviderReportedEvent) {
        onReportedEvent?(event)
    }

    private static func bannerWidth() -> CGFloat {
        let width = UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .flatMap(\.windows)
            .first(where: \.isKeyWindow)?
            .bounds.width ?? 375
        return max(320, width)
    }

    private static func topViewController() -> UIViewController? {
        let scene = UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .first(where: { $0.activationState == .foregroundActive })
            ?? UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
        var top = scene?.windows.first(where: \.isKeyWindow)?.rootViewController ?? scene?.windows.first?.rootViewController
        while let presented = top?.presentedViewController {
            top = presented
        }
        if let navigation = top as? UINavigationController {
            return navigation.visibleViewController ?? navigation
        }
        if let tab = top as? UITabBarController {
            return tab.selectedViewController ?? tab
        }
        return top
    }

    private static func mapConsentStatus() -> AKAdConsentStatus {
        #if canImport(GoogleMobileAds) && os(iOS) && canImport(UserMessagingPlatform)
        if ConsentInformation.shared.canRequestAds {
            return .granted
        }
        switch ConsentInformation.shared.consentStatus {
        case .required:
            return .requiredNotGranted
        case .notRequired:
            return .notRequired
        case .obtained:
            return .granted
        default:
            return .unknown
        }
        #else
        return .unknown
        #endif
    }

    private func refreshConsentOnMain() async -> AKAdConsentStatus {
        #if canImport(GoogleMobileAds) && os(iOS) && canImport(UserMessagingPlatform)
        let parameters = RequestParameters()
        _ = await withCheckedContinuation { (continuation: CheckedContinuation<Error?, Never>) in
            ConsentInformation.shared.requestConsentInfoUpdate(with: parameters) { error in
                continuation.resume(returning: error)
            }
        }
        return Self.mapConsentStatus()
        #else
        return .unknown
        #endif
    }
    #endif

    private static var isPlatformSupported: Bool {
        #if canImport(GoogleMobileAds) && os(iOS)
        return true
        #else
        return false
        #endif
    }

    // MARK: - AdMob views and full-screen presentation

    #if canImport(GoogleMobileAds) && os(iOS)
    /// Returns the loaded AdMob banner view for a response so SwiftUI can
    /// embed it without importing Google Mobile Ads.
    public func makeBannerView(for response: AKAdResponse) -> UIView? {
        guard let key = response.creative.providerCreativeID else { return nil }
        return loadedBanners[key]
    }

    /// Builds a `NativeAdView` with Google's required asset bindings.
    public func makeNativeAdView(for response: AKAdResponse) -> UIView? {
        guard let key = response.creative.providerCreativeID,
              let nativeAd = loadedNativeAds[key] else { return nil }

        let nativeView = NativeAdView()
        nativeView.translatesAutoresizingMaskIntoConstraints = false

        let headlineLabel = UILabel()
        headlineLabel.font = .preferredFont(forTextStyle: .headline)
        headlineLabel.numberOfLines = 2
        headlineLabel.text = nativeAd.headline

        let advertiserLabel = UILabel()
        advertiserLabel.font = .preferredFont(forTextStyle: .caption1)
        advertiserLabel.textColor = .secondaryLabel
        advertiserLabel.text = nativeAd.advertiser

        let bodyLabel = UILabel()
        bodyLabel.font = .preferredFont(forTextStyle: .subheadline)
        bodyLabel.numberOfLines = 3
        bodyLabel.text = nativeAd.body

        let ctaLabel = UILabel()
        ctaLabel.font = .preferredFont(forTextStyle: .caption1)
        ctaLabel.textColor = nativeView.tintColor
        ctaLabel.text = nativeAd.callToAction

        let mediaView = MediaView()
        mediaView.translatesAutoresizingMaskIntoConstraints = false
        mediaView.mediaContent = nativeAd.mediaContent

        let adChoices = AdChoicesView()
        adChoices.translatesAutoresizingMaskIntoConstraints = false

        let textStack = UIStackView(arrangedSubviews: [advertiserLabel, headlineLabel, bodyLabel, ctaLabel])
        textStack.axis = .vertical
        textStack.spacing = 4
        textStack.translatesAutoresizingMaskIntoConstraints = false

        nativeView.addSubview(textStack)
        nativeView.addSubview(mediaView)
        nativeView.addSubview(adChoices)

        NSLayoutConstraint.activate([
            textStack.leadingAnchor.constraint(equalTo: nativeView.leadingAnchor, constant: 12),
            textStack.trailingAnchor.constraint(equalTo: nativeView.trailingAnchor, constant: -12),
            textStack.topAnchor.constraint(equalTo: nativeView.topAnchor, constant: 12),
            mediaView.leadingAnchor.constraint(equalTo: nativeView.leadingAnchor),
            mediaView.trailingAnchor.constraint(equalTo: nativeView.trailingAnchor),
            mediaView.topAnchor.constraint(equalTo: textStack.bottomAnchor, constant: 8),
            mediaView.heightAnchor.constraint(equalToConstant: 120),
            mediaView.bottomAnchor.constraint(equalTo: nativeView.bottomAnchor),
            adChoices.topAnchor.constraint(equalTo: nativeView.topAnchor, constant: 4),
            adChoices.trailingAnchor.constraint(equalTo: nativeView.trailingAnchor, constant: -4),
        ])

        nativeView.headlineView = headlineLabel
        nativeView.bodyView = bodyLabel
        nativeView.callToActionView = ctaLabel
        nativeView.advertiserView = advertiserLabel
        nativeView.mediaView = mediaView
        nativeView.adChoicesView = adChoices
        nativeView.nativeAd = nativeAd
        return nativeView
    }

    /// Presents a loaded rewarded or interstitial ad. Returns false when the
    /// ad is not available, so `AKAdPresentationCoordinator` can fall back to
    /// its SwiftUI presentation path.
    public func presentFullScreen(
        response: AKAdResponse,
        from viewController: UIViewController?,
        onEvent: @escaping @MainActor @Sendable (AKAdPresentationEvent) -> Void
    ) -> Bool {
        guard let presenter = viewController ?? Self.topViewController() else { return false }
        let presenterID = response.id
        let key = presenterID.uuidString
        if let interstitial = loadedInterstitials[key] {
            presentationCallbacks[presenterID] = onEvent
            interstitial.present(from: presenter)
            return true
        }
        if let rewarded = loadedRewarded[key] {
            presentationCallbacks[presenterID] = onEvent
            rewarded.present(from: presenter) { [weak self] in
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    self.rewardedEarned.insert(presenterID)
                    self.presentationCallbacks[presenterID]?(.completed)
                    self.reported(.rewarded(responseID: presenterID))
                }
            }
            return true
        }
        return false
    }
    #endif
}

#if canImport(GoogleMobileAds) && os(iOS)
extension AKGoogleAdMobProvider: NativeAdLoaderDelegate, NativeAdDelegate, BannerViewDelegate, FullScreenContentDelegate {
    nonisolated public func adLoader(_ adLoader: AdLoader, didReceive nativeAd: NativeAd) {
        MainActor.assumeIsolated {
            guard let pendingID = self.nativeByLoader[ObjectIdentifier(adLoader)] else { return }
            self.finishNativeLoad(pendingID: pendingID, result: .success(nativeAd))
        }
    }

    nonisolated public func adLoader(_ adLoader: AdLoader, didFailToReceiveAdWithError error: any Error) {
        MainActor.assumeIsolated {
            guard let pendingID = self.nativeByLoader[ObjectIdentifier(adLoader)] else { return }
            self.finishNativeLoad(pendingID: pendingID, result: .failure(error))
        }
    }

    nonisolated public func nativeAdDidRecordImpression(_ nativeAd: NativeAd) {
        MainActor.assumeIsolated {
            guard let responseID = self.nativeResponseIDByAd[ObjectIdentifier(nativeAd)] else { return }
            self.reported(.impression(responseID: responseID))
        }
    }

    nonisolated public func nativeAdDidRecordClick(_ nativeAd: NativeAd) {
        MainActor.assumeIsolated {
            guard let responseID = self.nativeResponseIDByAd[ObjectIdentifier(nativeAd)] else { return }
            self.reported(.click(responseID: responseID))
        }
    }

    nonisolated public func bannerViewDidReceiveAd(_ bannerView: BannerView) {
        MainActor.assumeIsolated {
            guard let pendingID = self.bannerByView[ObjectIdentifier(bannerView)] else { return }
            self.finishBannerLoad(pendingID: pendingID, result: .success(bannerView))
        }
    }

    nonisolated public func bannerView(_ bannerView: BannerView, didFailToReceiveAdWithError error: any Error) {
        MainActor.assumeIsolated {
            guard let pendingID = self.bannerByView[ObjectIdentifier(bannerView)] else { return }
            self.finishBannerLoad(pendingID: pendingID, result: .failure(error))
        }
    }

    nonisolated public func bannerViewDidRecordImpression(_ bannerView: BannerView) {
        MainActor.assumeIsolated {
            if let key = self.loadedBanners.first(where: { $0.value === bannerView })?.key,
               let responseID = UUID(uuidString: key) {
                self.reported(.impression(responseID: responseID))
            }
        }
    }

    nonisolated public func bannerViewDidRecordClick(_ bannerView: BannerView) {
        MainActor.assumeIsolated {
            if let key = self.loadedBanners.first(where: { $0.value === bannerView })?.key,
               let responseID = UUID(uuidString: key) {
                self.reported(.click(responseID: responseID))
            }
        }
    }

    nonisolated public func adDidRecordImpression(_ ad: FullScreenPresentingAd) {
        MainActor.assumeIsolated {
            guard let responseID = self.fullScreenResponseIDByAd[ObjectIdentifier(ad as AnyObject)] else { return }
            self.reported(.impression(responseID: responseID))
        }
    }

    nonisolated public func adDidRecordClick(_ ad: FullScreenPresentingAd) {
        MainActor.assumeIsolated {
            guard let responseID = self.fullScreenResponseIDByAd[ObjectIdentifier(ad as AnyObject)] else { return }
            self.reported(.click(responseID: responseID))
        }
    }

    nonisolated public func adWillPresentFullScreenContent(_ ad: FullScreenPresentingAd) {
        MainActor.assumeIsolated {
            guard let responseID = self.fullScreenResponseIDByAd[ObjectIdentifier(ad as AnyObject)] else { return }
            self.presentationCallbacks[responseID]?(.displayed)
            self.reported(.presented(responseID: responseID))
        }
    }

    nonisolated public func adDidDismissFullScreenContent(_ ad: FullScreenPresentingAd) {
        MainActor.assumeIsolated {
            let identifier = ObjectIdentifier(ad as AnyObject)
            guard let responseID = self.fullScreenResponseIDByAd[identifier] else { return }
            let key = responseID.uuidString
            self.loadedInterstitials.removeValue(forKey: key)
            self.loadedRewarded.removeValue(forKey: key)
            self.fullScreenResponseIDByAd.removeValue(forKey: identifier)
            let callback = self.presentationCallbacks.removeValue(forKey: responseID)
            callback?(.dismissed)
            self.reported(.dismissed(responseID: responseID))
        }
    }

    nonisolated public func ad(_ ad: FullScreenPresentingAd, didFailToPresentFullScreenContentWithError error: any Error) {
        MainActor.assumeIsolated {
            guard let responseID = self.fullScreenResponseIDByAd[ObjectIdentifier(ad as AnyObject)] else { return }
            let callback = self.presentationCallbacks.removeValue(forKey: responseID)
            self.lastError = error.localizedDescription
            callback?(.failed)
            self.reported(.failed(responseID: responseID, message: error.localizedDescription))
        }
    }
}
#endif
