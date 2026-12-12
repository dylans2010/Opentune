import SwiftUI
#if canImport(ActivityKit)
import ActivityKit
#endif
#if canImport(UIKit)
import UIKit
#endif

extension LiveActivityRGB {
    var color: Color { Color(red: red, green: green, blue: blue) }
}

struct LyricsActivityPresentation {
    let settings: LyricsLiveActivitySettings
    let artworkRGB: LiveActivityRGB?

    var accent: Color {
        if settings.useArtworkColor, let artworkRGB {
            return artworkRGB.color
        }
        return (settings.customColor ?? artworkRGB ?? .fallback).color
    }

    var lyricFontSize: CGFloat { 15 * max(0.6, min(settings.textSize, 1.8)) }
    var titleFontSize: CGFloat { 14 * max(0.6, min(settings.textSize, 1.8)) }
    var artistFontSize: CGFloat { 12 * max(0.6, min(settings.textSize, 1.8)) }
    var nextLineFontSize: CGFloat { 12 * max(0.6, min(settings.textSize, 1.8)) }

    var horizontalAlignment: HorizontalAlignment {
        switch settings.alignment {
        case .leading: return .leading
        case .center: return .center
        case .trailing: return .trailing
        }
    }

    var textAlignment: TextAlignment {
        switch settings.alignment {
        case .leading: return .leading
        case .center: return .center
        case .trailing: return .trailing
        }
    }

    var frameAlignment: Alignment {
        switch settings.alignment {
        case .leading: return .leading
        case .center: return .center
        case .trailing: return .trailing
        }
    }
}

struct LiveActivityArtworkView: View {
    let fileName: String?
    var size: CGFloat
    var cornerRadius: CGFloat = 10
    var accent: Color = LiveActivityRGB.fallback.color

    var body: some View {
        Group {
            #if canImport(UIKit)
            if let url = LiveActivityAppGroup.fileURL(named: fileName),
               let image = UIImage(contentsOfFile: url.path) {
                Image(uiImage: image)
                    .resizable()
                    .aspectRatio(contentMode: .fill)
            } else {
                placeholder
            }
            #else
            placeholder
            #endif
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
    }

    private var placeholder: some View {
        ZStack {
            accent.opacity(0.2)
            Image(systemName: "music.note")
                .font(.system(size: size * 0.4, weight: .semibold))
                .foregroundStyle(accent)
        }
    }
}

struct LyricsActivityLineText: View {
    let text: String
    let presentation: LyricsActivityPresentation
    var secondary = false
    /// When false the line renders without transitions — the app is
    /// suspended so nothing is animating anyway.
    var animated = true

    var body: some View {
        Text(text)
            .font(.system(size: secondary ? presentation.nextLineFontSize : presentation.lyricFontSize,
                          weight: secondary ? .medium : .bold))
            .foregroundStyle(secondary ? Color.secondary : presentation.accent)
            .multilineTextAlignment(presentation.textAlignment)
            .lineLimit(2)
            .frame(maxWidth: .infinity, alignment: presentation.frameAlignment)
            .id(text + (secondary ? "-next" : "-current"))
            .modifier(LyricsActivityLineTransition(transition: animated ? presentation.settings.transition : .none))
    }
}

private struct LyricsActivityLineTransition: ViewModifier {
    let transition: LyricsLiveActivityTransition

    func body(content: Content) -> some View {
        switch transition {
        case .fade:
            content.transition(.opacity)
        case .slide:
            content.transition(.asymmetric(insertion: .push(from: .bottom), removal: .opacity))
        case .none:
            content
        }
    }
}

struct LyricsActivityProgressBar: View {
    let state: LyricsActivityAttributes.ContentState
    let accent: Color

    private var progressInterval: ClosedRange<Date>? {
        guard state.durationSeconds > 0 else { return nil }
        let start = state.positionUpdatedAt.addingTimeInterval(-state.positionSeconds)
        return start...start.addingTimeInterval(state.durationSeconds)
    }

    var body: some View {
        if state.isPlaying, !state.appSuspended, let interval = progressInterval {
            ProgressView(timerInterval: interval, countsDown: false)
                .tint(accent)
                .labelsHidden()
        } else {
            ProgressView(value: state.durationSeconds > 0 ? min(max(state.positionSeconds / state.durationSeconds, 0), 1) : 0)
                .tint(accent)
                .labelsHidden()
        }
    }
}

@available(iOS 16.1, *)
struct LyricsActivityCard: View {
    let state: LyricsActivityAttributes.ContentState

    var presentation: LyricsActivityPresentation {
        LyricsActivityPresentation(settings: state.settings, artworkRGB: state.artworkRGB)
    }

    var body: some View {
        let p = presentation
        VStack(alignment: p.horizontalAlignment, spacing: 8) {
            HStack(alignment: .center, spacing: 12) {
                if p.settings.showArtwork {
                    LiveActivityArtworkView(fileName: state.artworkFile, size: 48, cornerRadius: 10, accent: p.accent)
                }
                if p.settings.showTitle || p.settings.showArtist {
                    VStack(alignment: .leading, spacing: 2) {
                        if p.settings.showTitle {
                            Text(state.title ?? "Unknown Song")
                                .font(.system(size: p.titleFontSize, weight: .semibold))
                                .lineLimit(1)
                        }
                        if p.settings.showArtist, let artist = state.artist, !artist.isEmpty {
                            Text(artist)
                                .font(.system(size: p.artistFontSize))
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }

            if p.settings.showLyrics {
                if let line = state.currentLine, !line.isEmpty {
                    LyricsActivityLineText(text: line, presentation: p, animated: !state.appSuspended)
                } else if !p.settings.showTitle && !p.settings.showArtist {
                    Text(state.title ?? "")
                        .font(.system(size: p.lyricFontSize, weight: .bold))
                        .frame(maxWidth: .infinity, alignment: p.frameAlignment)
                }
                if let next = state.nextLine, !next.isEmpty {
                    LyricsActivityLineText(text: next, presentation: p, secondary: true, animated: !state.appSuspended)
                }
            }

            if p.settings.showProgressBar {
                LyricsActivityProgressBar(state: state, accent: p.accent)
            }
        }
    }
}
