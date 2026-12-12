#if canImport(ActivityKit)
import ActivityKit
#endif
import Combine
import OpenTuneCore
import SwiftUI
import UIKit

struct LyricsLiveActivitySettingsView: View {
    @State private var settings = LyricsLiveActivitySettings.load()
    @State private var pickedColor = Color(red: 1.0, green: 0.353, blue: 0.396)

    private func save() {
        settings.save()
    }

    private var customColorBinding: Binding<Color> {
        Binding(
            get: {
                settings.customColor.map { Color(red: $0.red, green: $0.green, blue: $0.blue) } ?? pickedColor
            },
            set: { color in
                pickedColor = color
                var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
                if UIColor(color).getRed(&r, green: &g, blue: &b, alpha: &a) {
                    settings.customColor = LiveActivityRGB(red: Double(r), green: Double(g), blue: Double(b))
                }
                save()
            }
        )
    }

    var body: some View {
        Form {
            Section {
                Toggle("Lyrics Live Activity", isOn: Binding(
                    get: { settings.enabled },
                    set: { settings.enabled = $0; save() }
                ))
            } footer: {
                Text("Shows the current lyric on the Lock Screen and in the Dynamic Island while a song plays.")
            }

            #if canImport(ActivityKit)
            Section {
                LyricsLiveActivityPreview(settings: settings)
                    .listRowInsets(EdgeInsets(top: 10, leading: 12, bottom: 10, trailing: 12))
            } header: {
                Text("Preview")
            }
            #endif

            Section("Show") {
                toggle("Artwork", \.showArtwork)
                toggle("Song Title", \.showTitle)
                toggle("Artist", \.showArtist)
                toggle("Lyrics", \.showLyrics)
                toggle("Progress Bar", \.showProgressBar)
            }

            Section("Appearance") {
                Picker("Transition", selection: Binding(
                    get: { settings.transition },
                    set: { settings.transition = $0; save() }
                )) {
                    Text("Fade").tag(LyricsLiveActivityTransition.fade)
                    Text("Slide").tag(LyricsLiveActivityTransition.slide)
                    Text("None").tag(LyricsLiveActivityTransition.none)
                }

                Picker("Alignment", selection: Binding(
                    get: { settings.alignment },
                    set: { settings.alignment = $0; save() }
                )) {
                    Text("Leading").tag(LyricsLiveActivityAlignment.leading)
                    Text("Center").tag(LyricsLiveActivityAlignment.center)
                    Text("Trailing").tag(LyricsLiveActivityAlignment.trailing)
                }

                VStack(alignment: .leading, spacing: 4) {
                    Text("Text Size")
                    Slider(value: Binding(
                        get: { settings.textSize },
                        set: { settings.textSize = $0; save() }
                    ), in: 0.7...1.6)
                }
            }

            Section("Colors") {
                Toggle("Use artwork colors", isOn: Binding(
                    get: { settings.useArtworkColor },
                    set: { settings.useArtworkColor = $0; save() }
                ))
                ColorPicker("Accent color", selection: customColorBinding, supportsOpacity: false)
                    .disabled(settings.useArtworkColor)
            }
        }
        .navigationTitle("Live Activity")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            if let rgb = settings.customColor {
                pickedColor = Color(red: rgb.red, green: rgb.green, blue: rgb.blue)
            }
        }
    }

    private func toggle(_ title: String, _ keyPath: WritableKeyPath<LyricsLiveActivitySettings, Bool>) -> some View {
        Toggle(title, isOn: Binding(
            get: { settings[keyPath: keyPath] },
            set: { settings[keyPath: keyPath] = $0; save() }
        ))
    }
}

#if canImport(ActivityKit)
@available(iOS 16.1, *)
struct LyricsLiveActivityPreview: View {
    let settings: LyricsLiveActivitySettings

    @State private var lineIndex = 0
    private let timer = Timer.publish(every: 2.4, on: .main, in: .common).autoconnect()

    private static let previewLines = [
        "Big wooden wheel, where should I go?",
        "Johnny Manziel with hits that I throw",
        "College Station nights you used to know",
    ]

    private var state: LyricsActivityAttributes.ContentState {
        LyricsActivityAttributes.ContentState(
            title: "Solar Eclipse",
            artist: "Drake & Don Toliver",
            videoId: "preview",
            isPlaying: true,
            positionSeconds: 44,
            durationSeconds: 216,
            positionUpdatedAt: Date(),
            currentLine: Self.previewLines[lineIndex],
            nextLine: Self.previewLines[(lineIndex + 1) % Self.previewLines.count],
            artworkFile: nil,
            artworkRGB: LiveActivityRGB(red: 1.0, green: 0.62, blue: 0.24),
            settings: settings
        )
    }

    var body: some View {
        VStack(spacing: 14) {
            // Lock Screen banner
            LyricsActivityCard(state: state)
                .padding(14)
                .background(Color.black.opacity(0.85), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                .animation(.easeInOut(duration: 0.35), value: lineIndex)

            // Dynamic Island
            HStack(spacing: 10) {
                if settings.showArtwork {
                    LiveActivityArtworkView(fileName: nil, size: 22, cornerRadius: 5, accent: previewAccent)
                }
                Spacer()
                if settings.showLyrics {
                    Text(state.currentLine ?? "")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(previewAccent)
                        .lineLimit(1)
                        .frame(maxWidth: 120)
                } else {
                    Image(systemName: "music.note")
                        .font(.caption)
                        .foregroundStyle(previewAccent)
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            .background(Color.black, in: Capsule())
            .frame(width: 230)
        }
        .frame(maxWidth: .infinity)
        .onReceive(timer) { _ in
            lineIndex = (lineIndex + 1) % Self.previewLines.count
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Live Activity preview")
    }

    private var previewAccent: Color {
        LyricsActivityPresentation(settings: settings, artworkRGB: state.artworkRGB).accent
    }
}
#endif
