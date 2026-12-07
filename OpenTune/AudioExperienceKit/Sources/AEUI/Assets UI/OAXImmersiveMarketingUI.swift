#if canImport(SwiftUI)
import SwiftUI
import AEFoundation

/// The Audio Experience capability showcase.
///
/// The type name is mandated internally; the public identity is always **Audio Experience**. When a
/// live telemetry snapshot is supplied the mini meter shows those measured values, otherwise it is
/// explicitly labelled as an illustration. It never presents art as live measured audio.
public struct OAXImmersiveMarketingUI: View {
    public enum Variant: Sendable {
        case compactCard
        case expandedSheet
        case onboardingFlow
    }

    /// The mandated presentation cases, also used by the host's navigation.
    public enum Presentation: String, Sendable, CaseIterable {
        case compactCard
        case expandedSheet
        case onboardingFlow
    }

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dismiss) private var dismiss

    private let variant: Variant
    private let telemetry: AERealtimeTelemetry?
    private let signalPath: AESignalPathReport?

    public init(
        variant: Variant = .compactCard,
        telemetry: AERealtimeTelemetry? = nil,
        signalPath: AESignalPathReport? = nil
    ) {
        self.variant = variant
        self.telemetry = telemetry
        self.signalPath = signalPath
    }

    public init(
        presentation: Presentation,
        telemetry: AERealtimeTelemetry? = nil,
        signalPath: AESignalPathReport? = nil
    ) {
        switch presentation {
        case .compactCard: self.init(variant: .compactCard, telemetry: telemetry, signalPath: signalPath)
        case .expandedSheet: self.init(variant: .expandedSheet, telemetry: telemetry, signalPath: signalPath)
        case .onboardingFlow: self.init(variant: .onboardingFlow, telemetry: telemetry, signalPath: signalPath)
        }
    }

    public var body: some View {
        Group {
            switch variant {
            case .compactCard: compactCard
            case .expandedSheet: expanded
            case .onboardingFlow: onboarding
            }
        }
        .tint(.accentColor)
    }

    // MARK: Variants

    private var compactCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            header(compact: true)
            Text("Lossless, immersive and adaptive audio engineering that stays on this device.")
                .font(.subheadline)
                .foregroundStyle(.secondary)
            featureChips
        }
        .padding(18)
        .aeGlassSurface()
        .accessibilityElement(children: .contain)
    }

    private var expanded: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                header(compact: false)
                heroGraphic
                VStack(alignment: .leading, spacing: 10) {
                    Text("What it does")
                        .font(.headline)
                    ForEach(Self.features, id: \.title) { feature in
                        featureRow(feature)
                    }
                }
                VStack(alignment: .leading, spacing: 8) {
                    Text("What it does not claim")
                        .font(.headline)
                    Text(
                        "Audio Experience never says a lossy download became lossless, that stereo up-mixing "
                            + "created studio objects, or that Bluetooth output is bit-perfect. Every claim in the "
                            + "signal path comes from what actually ran."
                    )
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                }
                if let signalPath {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Current path")
                            .font(.headline)
                        Text(signalPath.chainDescription)
                            .font(.caption.monospaced())
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .padding(22)
        }
    }

    private var onboarding: some View {
        TabView {
            ForEach(Array(Self.features.enumerated()), id: \.offset) { _, feature in
                VStack(spacing: 20) {
                    Image(systemName: feature.symbol)
                        .font(.system(size: 54))
                        .foregroundStyle(.tint)
                    Text(feature.title)
                        .font(.title2.bold())
                    Text(feature.detail)
                        .font(.body)
                        .multilineTextAlignment(.center)
                        .foregroundStyle(.secondary)
                    Spacer(minLength: 0)
                }
                .padding(28)
            }
        }
        #if os(iOS)
        .tabViewStyle(.page)
        #endif
    }

    // MARK: Pieces

    private func header(compact: Bool) -> some View {
        HStack(alignment: .firstTextBaseline) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Audio Experience")
                    .font(compact ? .title3.bold() : .largeTitle.bold())
                Text("Built into OpenTune · local-first")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            if !compact, variant == .expandedSheet {
                Button {
                    dismiss()
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.title3)
                        .foregroundStyle(.secondary)
                }
                .accessibilityLabel("Close")
            }
        }
    }

    private var heroGraphic: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 26, style: .continuous)
                .fill(
                    LinearGradient(
                        colors: [.accentColor.opacity(0.35), .accentColor.opacity(0.05)],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )
            VStack(spacing: 8) {
                Image(systemName: "waveform.path.ecg.rectangle")
                    .font(.system(size: 46))
                Text(telemetryCaption)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .frame(height: 150)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(telemetry == nil ? "Illustration of immersive audio" : "Live playback telemetry")
    }

    private var telemetryCaption: String {
        guard let telemetry else { return "Illustrative graphic · no live audio" }
        return String(format: "Live · %.0f%% render budget · %d underruns", telemetry.cpuFraction * 100, telemetry.underrunCount)
    }

    private var featureChips: some View {
        HStack(spacing: 8) {
            ForEach(Self.features.prefix(4), id: \.title) { feature in
                Label(feature.title, systemImage: feature.symbol)
                    .font(.caption2)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 5)
                    .background(.quaternary.opacity(0.5), in: Capsule())
            }
        }
    }

    private func featureRow(_ feature: Feature) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: feature.symbol)
                .frame(width: 24)
                .foregroundStyle(.tint)
            VStack(alignment: .leading, spacing: 2) {
                Text(feature.title).font(.subheadline.weight(.semibold))
                Text(feature.detail).font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    // MARK: Content

    struct Feature {
        var title: String
        var symbol: String
        var detail: String
    }

    static let features: [Feature] = [
        Feature(
            title: "Immersive Listening",
            symbol: "person.wave.2",
            detail: "Higher-order ambisonics with a headphone binaural decoder. Stereo up-mixes are labelled as derived from stereo."
        ),
        Feature(
            title: "Original Audio",
            symbol: "checkmark.seal",
            detail: "A verified bypass that keeps decoded samples bit-identical to the source."
        ),
        Feature(
            title: "Adaptive Sound",
            symbol: "slider.horizontal.3",
            detail: "A 32-band dynamic EQ, ISO 226 loudness contour and optional crossfeed built on your device."
        ),
        Feature(
            title: "Musical Intelligence",
            symbol: "waveform.badge.magnifyingglass",
            detail: "Tempo, key, structure and loudness analysis computed locally and cached by content."
        ),
        Feature(
            title: "Interactive Studio",
            symbol: "music.note.list",
            detail: "Artist stems when they exist, clearly-labelled estimated stems otherwise."
        ),
        Feature(
            title: "Supported Hardware",
            symbol: "hifispeaker.2",
            detail: "Reports the real output route and never calls a wireless path bit-perfect."
        ),
        Feature(
            title: "Automatic Optimization",
            symbol: "bolt.badge.clock",
            detail: "Background analysis with a verified badge that appears only after every required check passes."
        ),
    ]
}
#endif
