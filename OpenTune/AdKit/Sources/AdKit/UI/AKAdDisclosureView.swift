#if canImport(SwiftUI)
import SwiftUI

/// Clear disclosure label required on every advertisement or sponsored
/// surface. It never impersonates an ordinary music recommendation.
public struct AKAdDisclosureView: View {
    public let kind: AKAdDisclosureKind
    public var compact: Bool

    public init(kind: AKAdDisclosureKind, compact: Bool = false) {
        self.kind = kind
        self.compact = compact
    }

    public var body: some View {
        Text(kind.label)
            .font(compact ? .caption2.weight(.semibold) : .caption.weight(.semibold))
            .foregroundStyle(.secondary)
            .padding(.horizontal, 8)
            .padding(.vertical, compact ? 2 : 3)
            .background(.secondary.opacity(0.14), in: Capsule())
            .accessibilityLabel(kind.accessibilityLabel)
    }
}

public struct AKAdLoadingView: View {
    public let label: String

    public init(label: String = "Loading advertisement") {
        self.label = label
    }

    public var body: some View {
        HStack(spacing: 8) {
            ProgressView()
                .controlSize(.small)
            Text(label)
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .center)
        .padding(.vertical, 12)
        .accessibilityElement(children: .combine)
    }
}

/// Explains who sponsored an ad, why it appeared and how privacy is handled.
public struct AKAdInformationView: View {
    public let response: AKAdResponse

    public init(response: AKAdResponse) {
        self.response = response
    }

    public var body: some View {
        List {
            Section("Advertisement") {
                LabeledContent("Advertiser", value: response.creative.advertiserName)
                LabeledContent("Format", value: response.adType.displayName)
                LabeledContent("Placement", value: response.placement.displayName)
                LabeledContent("Disclosure", value: response.creative.disclosure.accessibilityLabel)
                if response.isTestAd {
                    LabeledContent("Type", value: "Test advertisement")
                }
            }
            Section("Why this ad") {
                Text("This placement is part of Listenify's app functionality. Advertisements are never shown over lyrics, critical playback controls, sign-in screens, permission dialogs or error recovery screens.")
                Text("Advertising is disabled by default and only runs when remote configuration, consent, licensing eligibility and provider readiness are all verified.")
            }
            Section("Privacy") {
                Text("Listenify does not share your listening history, personal playlists or account information with advertisers. Advertisement analytics are separate from music analytics. Apple Music content and access are never monetized with advertisements.")
            }
            if let campaignID = response.creative.campaignID {
                Section("Campaign") {
                    LabeledContent("Identifier", value: campaignID)
                }
            }
        }
        .navigationTitle("Ad Information")
        .navigationBarTitleDisplayMode(.inline)
    }
}
#endif
