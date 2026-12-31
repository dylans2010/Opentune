import GlassIntroKit
import OpenTuneCore
import SwiftUI

@MainActor
enum OnLaunchBoardState {
    static let storage = GlassIntroStorage(
        defaults: .standard,
        key: "opentune.onboarding.hasSeenWelcome"
    )

    static var hasSeenOnboarding: Bool {
        if ProcessInfo.processInfo.arguments.contains("-WSESkipOnboarding") { return true }
        return storage.hasSeenWelcome
    }
}

struct OnLaunchBoard<Content: View>: View {
    @Binding private var isPresented: Bool
    private let content: Content

    init(
        isPresented: Binding<Bool>,
        @ViewBuilder content: () -> Content
    ) {
        self._isPresented = isPresented
        self.content = content()
    }

    var body: some View {
        content
            .glassIntro(Self.makeIntro(accent: AppTheme.accent), isPresented: $isPresented)
    }

    static func makeIntro(accent: Color) -> GlassIntro {
        var intro = GlassIntro(
            appName: Branding.appName,
            mark: .symbol("music.note", color: accent),
            pages: [
                .greeting(
                    "Welcome to Listenify",
                    message: "Your music, your library, and a Liquid Glass player built to feel effortless."
                ),
                .symbols(
                    "Stream & Listen Offline",
                    message: "Stream instantly, download favorites for offline listening, and shape your sound with EQ and smooth transitions.",
                    symbols: [
                        "music.note",
                        "arrow.down.circle.fill",
                        "headphones",
                        "waveform",
                        "slider.horizontal.3",
                        "heart.fill",
                        "square.stack.fill",
                        "sparkles"
                    ],
                    center: "headphones"
                ),
                .scene(
                    "Synced Lyrics & Sing",
                    message: "Follow time-synced lyrics, translate on device, or lower the vocals with Sing mode.",
                    scene: GlassIntroScene(
                        shape: .ring,
                        color: accent,
                        motion: .float,
                        revealsRendering: true,
                        isDraggable: true
                    )
                ),
                .graph(
                    "DJ & Smart Discovery",
                    message: "Let your personal DJ mix sessions, spin up mood stations, and rediscover tracks from your Music Memory.",
                    graph: .diamond(
                        "sparkles",
                        through: ["waveform", "wand.and.stars", "heart.fill"],
                        into: "music.note.list"
                    )
                ),
                .icon(
                    "Bring Your Playlists",
                    message: "Import, export, sync, and merge playlists from links or files with Open Share — no account required.",
                    symbol: "arrow.left.arrow.right",
                    badge: "checkmark"
                )
            ],
            finale: ["Welcome", "to", Branding.appName],
            startTitle: Text("Ready to Listen"),
            startButton: Text("Start Listening"),
            continueButton: Text("Continue"),
            showsSkipButton: true,
            skipButton: Text("Skip"),
            tint: accent,
            welcome: .firstLaunchOnly,
            opening: .mark,
            playsLaunchAnimation: false,
            storage: OnLaunchBoardState.storage
        )
        intro.onEvent = { event in
            OnboardingSoundDirector.shared.handle(event)
            if case .ended(.finished) = event {
                NotificationCenter.default.post(name: .openTuneShowRecommendationPicker, object: nil)
            }
        }
        return intro
    }
}
