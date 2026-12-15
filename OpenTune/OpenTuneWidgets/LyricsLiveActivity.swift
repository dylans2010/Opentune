import ActivityKit
import SwiftUI
import WidgetKit

@available(iOS 16.2, *)
struct LyricsLiveActivityWidget: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: LyricsActivityAttributes.self) { context in
            let state = context.state
            let presentation = LyricsActivityPresentation(settings: state.settings, artworkRGB: state.artworkRGB)
            LyricsActivityCard(state: state)
                .padding(14)
                .activityBackgroundTint(presentation.accent.opacity(0.24))
                .activitySystemActionForegroundColor(presentation.accent)
                .widgetURL(OpenTuneDeepLink.nowPlaying.url)
        } dynamicIsland: { context in
            let state = context.state
            let presentation = LyricsActivityPresentation(settings: state.settings, artworkRGB: state.artworkRGB)
            return DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    if state.settings.showArtwork {
                        LiveActivityArtworkView(fileName: state.artworkFile, size: 44, cornerRadius: 10, accent: presentation.accent)
                    }
                }
                DynamicIslandExpandedRegion(.trailing) {
                    if state.settings.showProgressBar {
                        LyricsActivityClock(state: state)
                            .font(.caption.monospacedDigit().weight(.semibold))
                            .foregroundStyle(presentation.accent)
                    }
                }
                DynamicIslandExpandedRegion(.center) {
                    VStack(spacing: 1) {
                        if state.settings.showTitle {
                            Text(state.title ?? "Listenify")
                                .font(.headline)
                                .lineLimit(1)
                        }
                        if state.settings.showArtist, let artist = state.artist {
                            Text(artist)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                    }
                }
                DynamicIslandExpandedRegion(.bottom) {
                    if state.settings.showLyrics {
                        VStack(alignment: presentation.horizontalAlignment, spacing: 3) {
                            if let line = state.currentLine, !line.isEmpty {
                                Text(line)
                                    .font(.system(size: max(11, presentation.lyricFontSize - 1), weight: .bold))
                                    .foregroundStyle(presentation.accent)
                                    .multilineTextAlignment(presentation.textAlignment)
                                    .lineLimit(1)
                                    .id(line)
                                    .transition(state.appSuspended ? .identity : .opacity)
                            }
                            if let next = state.nextLine, !next.isEmpty {
                                Text(next)
                                    .font(.system(size: max(10, presentation.nextLineFontSize - 1), weight: .medium))
                                    .foregroundStyle(.secondary)
                                    .multilineTextAlignment(presentation.textAlignment)
                                    .lineLimit(1)
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: presentation.frameAlignment)
                    } else if state.settings.showProgressBar {
                        LyricsActivityProgressBar(state: state, accent: presentation.accent)
                    }
                }
            } compactLeading: {
                if state.settings.showArtwork {
                    LiveActivityArtworkView(fileName: state.artworkFile, size: 22, cornerRadius: 5, accent: presentation.accent)
                } else {
                    Image(systemName: "music.note")
                        .foregroundStyle(presentation.accent)
                }
            } compactTrailing: {
                if state.settings.showLyrics, let line = state.currentLine, !line.isEmpty {
                    Text(line)
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(presentation.accent)
                        .lineLimit(1)
                        .frame(maxWidth: 72)
                } else {
                    Image(systemName: "quote.bubble.fill")
                        .foregroundStyle(presentation.accent)
                }
            } minimal: {
                Image(systemName: "music.note")
                    .foregroundStyle(presentation.accent)
            }
            .widgetURL(OpenTuneDeepLink.nowPlaying.url)
            .keylineTint(presentation.accent)
        }
    }
}

private struct LyricsActivityClock: View {
    let state: LyricsActivityAttributes.ContentState

    private var interval: ClosedRange<Date>? {
        guard state.durationSeconds > 0 else { return nil }
        let start = state.positionUpdatedAt.addingTimeInterval(-state.positionSeconds)
        return start...start.addingTimeInterval(state.durationSeconds)
    }

    var body: some View {
        if state.isPlaying, !state.appSuspended, let interval {
            Text(timerInterval: interval, countsDown: false, showsHours: false)
        } else {
            Text(verbatim: Self.format(state.positionSeconds))
        }
    }

    private static func format(_ seconds: Double) -> String {
        let total = Int(max(0, seconds))
        return String(format: "%d:%02d", total / 60, total % 60)
    }
}
