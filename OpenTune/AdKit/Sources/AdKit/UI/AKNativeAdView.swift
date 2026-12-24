#if canImport(SwiftUI)
import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

/// Native advertisement card. By default it renders the provider-independent
/// creative. Google-rendered native ads use an isolated AdMob container.
public struct AKNativeAdView: View {
    public let response: AKAdResponse
    @State private var manager = AKAdManager.shared

    public init(response: AKAdResponse) {
        self.response = response
    }

    public var body: some View {
        Group {
            #if canImport(UIKit) && canImport(GoogleMobileAds) && os(iOS)
            if response.providerID == AKAdProviderIdentifier.googleAdMob {
                AKGoogleNativeAdContainer(response: response)
                    .frame(height: 250)
                    .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
            } else {
                creativeCard
            }
            #else
            creativeCard
            #endif
        }
        .task(id: response.id) {
            await manager.recordDisplayed(response)
            AKAdPresentationCoordinator.shared.noteInlineVisible(responseID: response.id)
        }
        .onDisappear {
            AKAdPresentationCoordinator.shared.noteInlineHidden(responseID: response.id)
        }
        .accessibilityElement(children: .contain)
    }

    private var creativeCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top, spacing: 10) {
                ZStack {
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(.secondary.opacity(0.16))
                    Image(systemName: "megaphone.fill")
                        .foregroundStyle(.secondary)
                }
                .frame(width: 44, height: 44)

                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        AKAdDisclosureView(kind: response.creative.disclosure, compact: true)
                        Text(response.creative.advertiserName)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                    Text(response.creative.headline)
                        .font(.subheadline.weight(.semibold))
                        .lineLimit(2)
                }
                Spacer(minLength: 0)
            }
            if let body = response.creative.body, !body.isEmpty {
                Text(body)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .lineLimit(3)
            }
            if let cta = response.creative.callToAction, !cta.isEmpty {
                Text(cta)
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.tint)
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .contentShape(Rectangle())
        .onTapGesture {
            Task { await manager.recordClicked(response) }
            openClickThrough()
        }
    }

    private func openClickThrough() {
        #if canImport(UIKit)
        if let url = response.creative.clickThroughURL {
            UIApplication.shared.open(url)
        }
        #endif
    }
}

#if canImport(UIKit) && canImport(GoogleMobileAds) && os(iOS)
private struct AKGoogleNativeAdContainer: UIViewRepresentable {
    let response: AKAdResponse

    final class Coordinator {
        var loaded = false
    }

    func makeCoordinator() -> Coordinator {
        Coordinator()
    }

    func makeUIView(context: Context) -> UIView {
        let container = UIView()
        container.translatesAutoresizingMaskIntoConstraints = false
        return container
    }

    func updateUIView(_ uiView: UIView, context: Context) {
        guard !context.coordinator.loaded else { return }
        context.coordinator.loaded = true
        Task { @MainActor in
            guard let provider = await AKAdManager.shared.providerInstance(for: response.providerID) as? AKGoogleAdMobProvider,
                  let adView = provider.makeNativeAdView(for: response) else { return }
            adView.translatesAutoresizingMaskIntoConstraints = false
            uiView.addSubview(adView)
            NSLayoutConstraint.activate([
                adView.leadingAnchor.constraint(equalTo: uiView.leadingAnchor),
                adView.trailingAnchor.constraint(equalTo: uiView.trailingAnchor),
                adView.topAnchor.constraint(equalTo: uiView.topAnchor),
                adView.bottomAnchor.constraint(equalTo: uiView.bottomAnchor),
            ])
        }
    }
}
#endif

/// Sponsored card shown on eligible browse surfaces. It always displays a
/// sponsored label and never looks like an ordinary song or album card.
public struct AKSponsoredCardView: View {
    public let response: AKAdResponse
    @State private var manager = AKAdManager.shared

    public init(response: AKAdResponse) {
        self.response = response
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                AKAdDisclosureView(kind: response.creative.disclosure)
                Spacer(minLength: 0)
                Button {
                    // Information disclosure is provided by the host when
                    // presenting AKAdInformationView.
                } label: {
                    Image(systemName: "info.circle")
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Ad information")
                .accessibilityHidden(true)
            }
            HStack(spacing: 12) {
                ZStack {
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(.tint.opacity(0.14))
                    Image(systemName: "sparkles")
                        .font(.title3)
                        .foregroundStyle(.tint)
                }
                .frame(width: 56, height: 56)
                VStack(alignment: .leading, spacing: 3) {
                    Text(response.creative.headline)
                        .font(.headline)
                        .lineLimit(2)
                    if let body = response.creative.body, !body.isEmpty {
                        Text(body)
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                            .lineLimit(2)
                    }
                    Text(response.creative.advertiserName)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
            }
            if let cta = response.creative.callToAction, !cta.isEmpty {
                Text(cta)
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.tint)
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.background, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(.secondary.opacity(0.18), lineWidth: 0.5)
        )
        .contentShape(Rectangle())
        .onTapGesture {
            Task { await manager.recordClicked(response) }
        }
        .task(id: response.id) {
            await manager.recordDisplayed(response)
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(response.creative.disclosure.accessibilityLabel). \(response.creative.headline). \(response.creative.advertiserName).")
    }
}

/// Sponsored playlist card with a clear sponsored disclosure. It is a
/// distinct surface and never mixed into ordinary playlist recommendations.
public struct AKSponsoredPlaylistView: View {
    public let response: AKAdResponse
    @State private var manager = AKAdManager.shared

    public init(response: AKAdResponse) {
        self.response = response
    }

    public var body: some View {
        HStack(spacing: 12) {
            ZStack {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(
                        LinearGradient(
                            colors: [Color.accentColor.opacity(0.35), Color.accentColor.opacity(0.12)],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
                Image(systemName: "music.note.list")
                    .font(.title2)
                    .foregroundStyle(.tint)
            }
            .frame(width: 64, height: 64)

            VStack(alignment: .leading, spacing: 4) {
                AKAdDisclosureView(kind: .sponsored, compact: true)
                Text(response.creative.headline)
                    .font(.headline)
                    .lineLimit(2)
                if let body = response.creative.body, !body.isEmpty {
                    Text(body)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                }
                Text(response.creative.advertiserName)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .contentShape(Rectangle())
        .onTapGesture {
            Task { await manager.recordClicked(response) }
        }
        .task(id: response.id) {
            await manager.recordDisplayed(response)
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Sponsored playlist. \(response.creative.headline). \(response.creative.advertiserName).")
    }
}
#endif
