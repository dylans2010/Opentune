import AdKit
import SwiftUI

/// Reusable inline advertisement placement. It renders nothing until an
/// eligible advertisement is loaded, never affects navigation or accessibility,
/// and clears itself when advertisements are disabled or configuration changes.
struct AdKitPlacementSlot: View {
    let placement: AKAdPlacement
    let adType: AKAdType
    @State private var manager = AKAdManager.shared
    @State private var response: AKAdResponse?

    var body: some View {
        Group {
            if manager.isEnabled, manager.isAdTypeEnabled(adType), let response {
                slotView(for: response)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 6)
            }
        }
        .task(id: loadKey) {
            await loadAd()
        }
        .onChange(of: manager.isEnabled) { _, enabled in
            if !enabled { response = nil }
        }
        .accessibilityElement(children: .contain)
    }

    private var loadKey: String {
        "\(placement.rawValue)|\(adType.rawValue)|\(manager.configurationRevision)|\(manager.isEnabled)|\(manager.isAdTypeEnabled(adType))"
    }

    @ViewBuilder
    private func slotView(for response: AKAdResponse) -> some View {
        switch response.adType {
        case .banner:
            AKBannerAdView(response: response)
        case .native:
            AKNativeAdView(response: response)
        case .sponsoredPlaylist:
            AKSponsoredPlaylistView(response: response)
        case .sponsoredRecommendation, .firstPartyPromotional, .customCampaign:
            AKSponsoredCardView(response: response)
        default:
            EmptyView()
        }
    }

    private func loadAd() async {
        response = nil
        guard placement.allows(adType), !placement.isProhibitedSurface else { return }
        while !Task.isCancelled {
            guard manager.isEnabled, manager.isAdTypeEnabled(adType) else { return }
            await AdKitListenifyBridge.shared.refreshHostContext()
            guard !Task.isCancelled else { return }
            let loaded = await manager.requestAd(placement: placement, type: adType)
            guard !Task.isCancelled, manager.isEnabled, manager.isAdTypeEnabled(adType) else { return }
            if let loaded {
                response = loaded
                return
            }
            // The request can be suppressed for a while (launch grace period,
            // per-placement interval or probability). Check again soon so the
            // slot fills without the user leaving and returning.
            let delay = await retryDelay()
            guard !Task.isCancelled else { return }
            try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
        }
    }

    private func retryDelay() async -> TimeInterval {
        if let next = await manager.nextEligibleDelay(placement: placement, type: adType), next > 0 {
            return min(max(next, 5), 30)
        }
        return 15
    }
}
