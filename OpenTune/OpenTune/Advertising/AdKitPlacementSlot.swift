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
        guard manager.isEnabled,
              manager.isAdTypeEnabled(adType),
              placement.allows(adType),
              !placement.isProhibitedSurface else {
            response = nil
            return
        }
        await AdKitListenifyBridge.shared.refreshHostContext()
        guard !Task.isCancelled else { return }
        let loaded = await manager.requestAd(placement: placement, type: adType)
        guard !Task.isCancelled, manager.isEnabled, manager.isAdTypeEnabled(adType) else { return }
        response = loaded
    }
}
