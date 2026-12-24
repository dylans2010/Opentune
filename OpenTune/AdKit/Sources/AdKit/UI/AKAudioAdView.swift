#if canImport(SwiftUI)
import SwiftUI

/// Compact banner shown while an audio advertisement plays. It displays a
/// clear disclosure, progress and a skip control and never covers lyrics or
/// critical playback controls.
public struct AKAudioAdView: View {
    @State private var playback = AKAdPlaybackCoordinator.shared

    public init() {}

    public var body: some View {
        if let session = playback.currentSession, playback.isPlayingAd {
            let response = session.response
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 8) {
                    AKAdDisclosureView(kind: response.creative.disclosure, compact: true)
                    Text(response.creative.headline)
                        .font(.footnote.weight(.semibold))
                        .lineLimit(1)
                    Spacer(minLength: 0)
                    Button("Skip") {
                        Task { await playback.skipCurrentAd() }
                    }
                    .font(.caption.weight(.semibold))
                    .buttonStyle(.bordered)
                    .accessibilityLabel("Skip advertisement")
                }
                Text(response.creative.advertiserName)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                ProgressView(value: min(session.elapsedSeconds, max(session.durationSeconds, 0.1)), total: max(session.durationSeconds, 0.1))
                    .tint(.accentColor)
                Text("Audio advertisement • \(max(0, Int((session.durationSeconds - session.elapsedSeconds).rounded(.up))))s remaining")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .accessibilityLabel("Audio advertisement playing. \(max(0, Int((session.durationSeconds - session.elapsedSeconds).rounded(.up)))) seconds remaining.")
            }
            .padding(12)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .strokeBorder(.secondary.opacity(0.18), lineWidth: 0.5)
            )
        }
    }
}
#endif
