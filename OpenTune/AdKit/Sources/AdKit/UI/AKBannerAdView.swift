#if canImport(SwiftUI)
import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

/// Banner advertisement view. Google-rendered banners use an isolated AdMob
/// container; mock and other providers render a provider-independent card.
public struct AKBannerAdView: View {
    public let response: AKAdResponse
    @State private var manager = AKAdManager.shared

    public init(response: AKAdResponse) {
        self.response = response
    }

    public var body: some View {
        Group {
            #if canImport(UIKit) && canImport(GoogleMobileAds) && os(iOS)
            if response.providerID == AKAdProviderIdentifier.googleAdMob {
                AKGoogleBannerContainer(response: response)
                    .frame(height: 60)
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            } else {
                creativeBanner
            }
            #else
            creativeBanner
            #endif
        }
        .task(id: response.id) {
            await manager.recordDisplayed(response)
            AKAdPresentationCoordinator.shared.noteInlineVisible(responseID: response.id)
        }
        .onDisappear {
            AKAdPresentationCoordinator.shared.noteInlineHidden(responseID: response.id)
        }
    }

    private var creativeBanner: some View {
        HStack(spacing: 10) {
            AKAdDisclosureView(kind: response.creative.disclosure, compact: true)
            VStack(alignment: .leading, spacing: 1) {
                Text(response.creative.headline)
                    .font(.footnote.weight(.semibold))
                    .lineLimit(1)
                Text(response.creative.advertiserName)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 0)
            if let cta = response.creative.callToAction, !cta.isEmpty {
                Text(cta)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.tint)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity, minHeight: 52, alignment: .leading)
        .background(.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .contentShape(Rectangle())
        .onTapGesture {
            Task { await manager.recordClicked(response) }
            #if canImport(UIKit)
            if let url = response.creative.clickThroughURL {
                UIApplication.shared.open(url)
            }
            #endif
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(response.creative.disclosure.accessibilityLabel). \(response.creative.headline). \(response.creative.advertiserName).")
    }
}

#if canImport(UIKit) && canImport(GoogleMobileAds) && os(iOS)
private struct AKGoogleBannerContainer: UIViewRepresentable {
    let response: AKAdResponse

    final class Coordinator {
        var loaded = false
    }

    func makeCoordinator() -> Coordinator {
        Coordinator()
    }

    func makeUIView(context: Context) -> UIView {
        let container = UIView()
        container.clipsToBounds = true
        return container
    }

    func updateUIView(_ uiView: UIView, context: Context) {
        guard !context.coordinator.loaded else { return }
        context.coordinator.loaded = true
        Task { @MainActor in
            guard let provider = await AKAdManager.shared.providerInstance(for: response.providerID) as? AKGoogleAdMobProvider,
                  let banner = provider.makeBannerView(for: response) else { return }
            banner.removeFromSuperview()
            banner.translatesAutoresizingMaskIntoConstraints = false
            uiView.addSubview(banner)
            NSLayoutConstraint.activate([
                banner.leadingAnchor.constraint(equalTo: uiView.leadingAnchor),
                banner.trailingAnchor.constraint(equalTo: uiView.trailingAnchor),
                banner.topAnchor.constraint(equalTo: uiView.topAnchor),
                banner.bottomAnchor.constraint(equalTo: uiView.bottomAnchor),
            ])
        }
    }
}
#endif
#endif
