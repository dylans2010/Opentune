import Foundation
import Observation
#if canImport(SwiftUI)
import SwiftUI
#endif
#if canImport(UIKit)
import UIKit
#endif

/// Lightweight identity for a full-screen mock advertisement presentation.
public final class AKAdFullScreenPresentation: Identifiable {
    public let id = UUID()
    public let response: AKAdResponse
    public let presentedAt: Date

    public init(response: AKAdResponse, presentedAt: Date = Date()) {
        self.response = response
        self.presentedAt = presentedAt
    }
}

/// Coordinates full-screen, inline and overlay advertisement presentation.
/// Disabling advertisements dismisses mock surfaces and restores audio
/// playback; SDK-provided full-screen ads dismiss themselves when disabled
/// where the provider supports it.
@MainActor
@Observable
public final class AKAdPresentationCoordinator {
    public static let shared = AKAdPresentationCoordinator()

    public private(set) var fullScreenPresentation: AKAdFullScreenPresentation?
    public private(set) var visibleInlineResponseIDs: Set<UUID> = []

    @ObservationIgnored private var rewardHandler: (() -> Void)?
    @ObservationIgnored private var dismissHandler: (() -> Void)?
    @ObservationIgnored private var rewardedPresentationIDs: Set<UUID> = []

    public init() {}

    public var isAnyAdVisible: Bool {
        fullScreenPresentation != nil || !visibleInlineResponseIDs.isEmpty
    }

    /// Presents a rewarded or interstitial advertisement. Google AdMob ads are
    /// presented through the isolated provider adapter; mock and other
    /// providers use the SwiftUI host. Returns false when advertising is not
    /// allowed or no surface could be presented.
    @discardableResult
    public func presentFullScreen(
        response: AKAdResponse,
        onReward: (() -> Void)? = nil,
        onDismiss: (() -> Void)? = nil,
        from viewController: AnyObject? = nil
    ) async -> Bool {
        let manager = AKAdManager.shared
        guard manager.isPresentationAllowed else { return false }
        guard response.adType == .rewarded || response.adType == .interstitial else { return false }

        #if canImport(UIKit) && canImport(GoogleMobileAds) && os(iOS)
        if response.providerID == AKAdProviderIdentifier.googleAdMob,
           let provider = await manager.providerInstance(for: response.providerID) as? AKGoogleAdMobProvider {
            rewardHandler = onReward
            dismissHandler = onDismiss
            let presented = provider.presentFullScreen(
                response: response,
                from: viewController as? UIViewController,
                onEvent: { [weak self] event in
                    guard let self else { return }
                    switch event {
                    case .displayed, .impression:
                        Task { @MainActor in await manager.recordDisplayed(response) }
                    case .completed:
                        self.rewardHandler?()
                    case .dismissed:
                        self.rewardHandler = nil
                        self.dismissHandler?()
                        self.dismissHandler = nil
                    case .failed:
                        self.rewardHandler = nil
                        self.dismissHandler = nil
                        Task { @MainActor in
                            await manager.recordFailedPresentation(response: response, message: "The advertisement could not be presented.")
                        }
                    default:
                        break
                    }
                }
            )
            if presented {
                Task { @MainActor in await manager.recordDisplayed(response) }
                return true
            }
        }
        #endif

        rewardHandler = onReward
        dismissHandler = onDismiss
        fullScreenPresentation = AKAdFullScreenPresentation(response: response)
        Task { @MainActor in
            await manager.recordDisplayed(response)
        }
        return true
    }

    /// Marks the current rewarded presentation as earned before dismissal.
    public func completeReward() {
        guard let presentation = fullScreenPresentation else { return }
        rewardedPresentationIDs.insert(presentation.id)
        rewardHandler?()
        rewardHandler = nil
    }

    /// Dismisses the current SwiftUI full-screen advertisement. Completion and
    /// skip statistics are derived from whether a reward was earned.
    public func dismissFullScreen(skipped: Bool) {
        guard let presentation = fullScreenPresentation else { return }
        let wasRewarded = rewardedPresentationIDs.remove(presentation.id) != nil
        fullScreenPresentation = nil
        rewardHandler = nil
        let handler = dismissHandler
        dismissHandler = nil
        let response = presentation.response
        let effectiveSkipped = skipped && !wasRewarded
        Task { @MainActor in
            if response.adType == .rewarded && !wasRewarded {
                await AKAdManager.shared.recordSkipped(response)
            } else {
                await AKAdManager.shared.recordCompleted(response, skipped: effectiveSkipped)
            }
        }
        handler?()
    }

    /// Called when the system dismisses the full-screen cover.
    public func handleSystemDismiss() {
        guard fullScreenPresentation != nil else { return }
        dismissFullScreen(skipped: true)
    }

    public func noteInlineVisible(responseID: UUID) {
        visibleInlineResponseIDs.insert(responseID)
    }

    public func noteInlineHidden(responseID: UUID) {
        visibleInlineResponseIDs.remove(responseID)
    }

    /// Safely removes visible mock advertisements when advertising is disabled.
    public func dismissAllVisibleAds() {
        if fullScreenPresentation != nil {
            dismissFullScreen(skipped: true)
        } else {
            rewardHandler = nil
            dismissHandler?()
            dismissHandler = nil
        }
        rewardedPresentationIDs.removeAll()
        visibleInlineResponseIDs.removeAll()
    }
}

#if canImport(SwiftUI)
/// Attach once at the root of the app. Presents mock full-screen ads and the
/// compact audio advertisement overlay without covering lyrics or controls.
public struct AKAdPresentationHostModifier: ViewModifier {
    @State private var presentation = AKAdPresentationCoordinator.shared
    @State private var playback = AKAdPlaybackCoordinator.shared

    public init() {}

    private var fullScreenBinding: Binding<AKAdFullScreenPresentation?> {
        Binding(
            get: { presentation.fullScreenPresentation },
            set: { newValue in
                if newValue == nil {
                    presentation.handleSystemDismiss()
                }
            }
        )
    }

    @ViewBuilder
    public func body(content: Content) -> some View {
        #if os(iOS) || os(tvOS) || os(visionOS)
        adOverlay(content: content.fullScreenCover(item: fullScreenBinding) { item in
            fullScreenContent(for: item)
        })
        #else
        // macOS has no fullScreenCover; a sheet keeps mock full-screen tests usable.
        adOverlay(content: content.sheet(item: fullScreenBinding) { item in
            fullScreenContent(for: item)
        })
        #endif
    }

    private func adOverlay<Base: View>(content: Base) -> some View {
        content.overlay(alignment: .top) {
            if playback.isPlayingAd {
                AKAudioAdView()
                    .padding(.horizontal, 12)
                    .padding(.top, 6)
                    .transition(.move(edge: .top).combined(with: .opacity))
            }
        }
    }

    @ViewBuilder
    private func fullScreenContent(for item: AKAdFullScreenPresentation) -> some View {
        let adContent = Group {
            if item.response.adType == .rewarded {
                AKRewardedAdView(
                    response: item.response,
                    onReward: { presentation.completeReward() },
                    onClose: {
                        presentation.dismissFullScreen(skipped: true)
                    }
                )
            } else {
                AKInterstitialAdView(
                    response: item.response,
                    onClose: {
                        presentation.dismissFullScreen(skipped: false)
                    }
                )
            }
        }
        #if os(iOS) || os(tvOS) || os(visionOS)
        adContent.interactiveDismissDisabled(item.response.adType == .rewarded)
        #else
        adContent
        #endif
    }
}

public extension View {
    /// Installs AdKit's presentation host for mock full-screen ads and audio
    /// advertisement overlays. Does not alter navigation or accessibility.
    func akAdPresentationHost() -> some View {
        modifier(AKAdPresentationHostModifier())
    }
}
#endif
