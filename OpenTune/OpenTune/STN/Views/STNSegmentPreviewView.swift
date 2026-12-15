import AVFoundation
import OpenTuneCore
import SwiftUI

/// A separate, bounded item never seeks the main player or changes its queue,
/// audio session, transport state or Now Playing metadata.
@MainActor @Observable
private final class STNPreviewPlayer {
    var progress = 0.0
    var playing = false
    var unavailable = false
    private var player: AVPlayer?
    private var task: Task<Void, Never>?

    func stop(reset: Bool = true) {
        task?.cancel()
        task = nil
        player?.pause()
        player = nil
        playing = false
        if reset { progress = 0 }
    }

    func play(_ pick: STNRecommendation, local: URL?, observe: @escaping @MainActor (STNInteraction) -> Void) {
        stop(reset: false)
        unavailable = false
        playing = true
        let clip = pick.segment
        task = Task {
            let asset: AVURLAsset
            if let local {
                asset = AVURLAsset(url: local)
            } else if let stream = await Innertube.shared.cachedStream(pick.id) {
                asset = AVURLAsset(url: stream.url, options: ["AVURLAssetHTTPHeaderFieldsKey": stream.headers])
            } else {
                guard !Task.isCancelled else { return }
                unavailable = true
                stop()
                return
            }
            guard !Task.isCancelled else { return }
            let item = AVPlayerItem(asset: asset)
            item.forwardPlaybackEndTime = CMTime(seconds: clip.end, preferredTimescale: 1000)
            let preview = AVPlayer(playerItem: item)
            preview.allowsExternalPlayback = false
            player = preview
            let start = CMTime(seconds: clip.start + progress * clip.length, preferredTimescale: 1000)
            let ready = await preview.seek(to: start, toleranceBefore: .zero, toleranceAfter: .zero)
            guard !Task.isCancelled else { return }
            guard ready, FeatureFlags.isEnabled(FeatureFlags.songToNote) else {
                unavailable = true
                stop()
                return
            }
            preview.play()
            if progress == 0 { observe(.preview) }
            var stalls = 0
            while !Task.isCancelled && FeatureFlags.isEnabled(FeatureFlags.songToNote) {
                try? await Task.sleep(for: .milliseconds(80))
                guard !Task.isCancelled else { return }
                let position = preview.currentTime().seconds
                if item.status == .failed || stalls > 125 {
                    unavailable = true
                    break
                }
                guard position.isFinite else { stalls += 1; continue }
                let next = max(0, (position - clip.start) / clip.length)
                stalls = next == progress ? stalls + 1 : 0
                progress = next
                if position >= clip.end - 0.02 { observe(.completed); break }
            }
            if !Task.isCancelled { stop() }
        }
    }
}

struct STNSegmentPreviewView: View {
    let pick: STNRecommendation
    @EnvironmentObject private var library: Library
    @EnvironmentObject private var status: NowPlayingStatus
    @Environment(\.scenePhase) private var phase
    @State private var preview = STNPreviewPlayer()
    @State private var resume = false

    private func play() {
        guard !status.isPlaying else { return }
        let store = library.intelligenceStore
        preview.play(pick, local: library.offline(pick.id)?.url) { action in
            STNCoordinator.shared.mutate(.observe(action, pick), store: store)
        }
    }

    var body: some View {
        let clip = pick.segment
        VStack(spacing: 8) {
            HStack(spacing: 16) {
                Button {
                    if preview.playing { preview.stop(reset: false) }
                    else { play() }
                } label: {
                    Image(systemName: preview.playing ? "pause.fill" : "play.fill")
                        .font(.title3)
                        .frame(width: 46, height: 46)
                        .foregroundStyle(pick.color.ink)
                        .background(pick.color.tint, in: .circle)
                }
                .disabled(status.isPlaying)
                .accessibilityLabel(preview.playing ? String(localized: "Pause preview") : String(localized: "Play preview"))
                VStack(spacing: 2) {
                    GeometryReader { proxy in
                        Canvas { context, size in
                            let samples = clip.waveform
                            let width = size.width / CGFloat(max(1, samples.count))
                            if samples.isEmpty {
                                let bar = CGRect(x: 0, y: size.height / 2 - 2, width: size.width, height: 4)
                                context.fill(Path(roundedRect: bar, cornerRadius: 2), with: .color(.secondary.opacity(0.4)))
                                context.fill(Path(CGRect(x: bar.minX, y: bar.minY, width: size.width * preview.progress, height: 4)),
                                             with: .color(pick.color.tint))
                            } else {
                                let peak = max(0.001, samples.max() ?? 0)
                                for (i, level) in samples.enumerated() {
                                    let height = max(2, CGFloat(level / peak) * size.height)
                                    let x = CGFloat(i) * width
                                    let bar = CGRect(x: x, y: (size.height - height) / 2, width: max(1, width - 1.6), height: height)
                                    let color = x < size.width * preview.progress ? pick.color.tint : Color.primary.opacity(0.55)
                                    context.fill(Path(roundedRect: bar, cornerRadius: 2), with: .color(color))
                                }
                            }
                        }
                        .overlay(alignment: .leading) {
                            Capsule().frame(width: 2).offset(x: proxy.size.width * preview.progress)
                        }
                        .contentShape(.rect)
                        .gesture(DragGesture(minimumDistance: 0).onChanged { value in
                            if preview.playing { resume = true; preview.stop(reset: false) }
                            preview.progress = min(0.999, max(0, value.location.x / max(1, proxy.size.width)))
                        }.onEnded { _ in
                            if resume { play(); resume = false }
                        })
                    }
                    .frame(height: 38)
                    .accessibilityElement()
                    .accessibilityLabel("Preview position")
                    .accessibilityValue(STNSongSegment.time(clip.start + preview.progress * clip.length))
                    .accessibilityAdjustableAction { direction in
                        preview.stop(reset: false)
                        preview.progress = min(0.999, max(0, preview.progress + (direction == .increment ? 0.1 : -0.1)))
                    }
                    HStack {
                        Text(verbatim: STNSongSegment.time(clip.start + preview.progress * clip.length))
                        Spacer()
                        Text(verbatim: STNSongSegment.time(clip.end))
                    }
                    .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                }
            }
            if status.isPlaying {
                Text("Pause your music to preview this clip.").font(.footnote)
            } else if preview.unavailable {
                Text("Download this song to preview the clip.").font(.footnote)
            }
        }
        .onChange(of: STNCoordinator.shared.previewRequest, initial: true) { _, request in
            if request != nil {
                STNCoordinator.shared.previewRequest = nil
                play()
            }
        }
        .onChange(of: status.isPlaying) { if status.isPlaying { preview.stop() } }
        .onChange(of: phase) { if phase != .active { preview.stop() } }
        .onDisappear {
            if preview.playing && preview.progress > 0 && preview.progress < 0.2 {
                STNCoordinator.shared.mutate(.observe(.skipped, pick), store: library.intelligenceStore)
            }
            preview.stop()
        }
    }
}
