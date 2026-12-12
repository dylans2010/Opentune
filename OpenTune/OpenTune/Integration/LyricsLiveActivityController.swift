import Combine
import Foundation
import OpenTuneCore
import UIKit
#if canImport(ActivityKit)
import ActivityKit
#endif

@MainActor
final class LyricsLiveActivityController {
    static let shared = LyricsLiveActivityController()

    private var cancellables: Set<AnyCancellable> = []
    private weak var player: Player?
    private var lastSignature: String?
    private var lastSentPosition: Double = -1
    private var activityStorage: Any?
    private var defaultsObserver: NSObjectProtocol?
    private var appStateObservers: [NSObjectProtocol] = []
    /// True while the app is backgrounded — the Live Activity freezes with
    /// the app and resumes on foregrounding.
    private var appSuspended = false
    private var serialTask: Task<Void, Never>?
    private var artworkColors: [String: LiveActivityRGB] = [:]
    private var artworkInFlight: Set<String> = []

    private init() {}

    private func enqueueActivityOperation(_ op: @Sendable @escaping () async -> Void) {
        let previous = serialTask
        serialTask = Task {
            _ = await previous?.value
            await op()
        }
    }

    func attach(player: Player) {
        self.player = player
        cancellables.removeAll()
        if defaultsObserver == nil {
            defaultsObserver = NotificationCenter.default.addObserver(
                forName: UserDefaults.didChangeNotification,
                object: nil, queue: .main
            ) { [weak self] _ in MainActor.assumeIsolated { self?.sync() } }
        }
        #if canImport(ActivityKit)
        if #available(iOS 16.1, *) {
            let existing = Activity<LyricsActivityAttributes>.activities
            activityStorage = existing.first
            for stale in existing.dropFirst() {
                let id = stale.id
                enqueueActivityOperation { await Self.endActivity(id: id) }
            }
        }
        #endif
        player.objectWillChange
            .debounce(for: .milliseconds(250), scheduler: RunLoop.main)
            .sink { [weak self] _ in self?.sync() }
            .store(in: &cancellables)
        // Position ticks live on `player.progress`, not on `Player` itself —
        // this is what lets the lyric line advance while the app is open.
        player.progress.$position
            .throttle(for: .milliseconds(500), scheduler: RunLoop.main, latest: true)
            .sink { [weak self] _ in self?.sync() }
            .store(in: &cancellables)
        player.$lyrics
            .sink { [weak self] _ in self?.sync() }
            .store(in: &cancellables)
        if appStateObservers.isEmpty {
            appStateObservers.append(NotificationCenter.default.addObserver(
                forName: UIApplication.didEnterBackgroundNotification,
                object: nil, queue: .main
            ) { [weak self] _ in MainActor.assumeIsolated { self?.suspend() } })
            appStateObservers.append(NotificationCenter.default.addObserver(
                forName: UIApplication.willEnterForegroundNotification,
                object: nil, queue: .main
            ) { [weak self] _ in MainActor.assumeIsolated { self?.resume() } })
        }
        sync()
    }

    private func suspend() {
        guard !appSuspended else { return }
        appSuspended = true
        pushSuspendedState()
    }

    private func resume() {
        guard appSuspended else { return }
        appSuspended = false
        lastSignature = nil
        lastSentPosition = -1
        sync()
    }

    /// Sends one last update telling the widget to freeze — after this the
    /// app stops pushing until `resume()`.
    private func pushSuspendedState() {
        #if canImport(ActivityKit)
        guard #available(iOS 16.1, *), let player, let activity,
              let song = player.current else { return }
        let settings = LyricsLiveActivitySettings.load()
        var currentLine: String?
        var nextLine: String?
        if case let .synced(lines, _) = player.lyrics {
            let index = lines.activeIndex(Int64(player.position * 1000))
            if index >= 0, index < lines.count {
                currentLine = lines[index].text.components(separatedBy: .newlines).first
            }
            if index + 1 < lines.count {
                nextLine = lines[index + 1].text.components(separatedBy: .newlines).first
            }
        }
        let fileName = LiveActivityArtworkCache.fileName(for: song.videoId)
        let state = LyricsActivityAttributes.ContentState(
            title: song.title,
            artist: song.artist,
            videoId: song.videoId,
            isPlaying: player.isPlaying,
            positionSeconds: player.position,
            durationSeconds: player.duration,
            positionUpdatedAt: Date(),
            currentLine: currentLine,
            nextLine: nextLine,
            artworkFile: LiveActivityAppGroup.fileURL(named: fileName) != nil ? fileName : nil,
            artworkRGB: artworkColors[song.videoId],
            appSuspended: true,
            settings: settings
        )
        let content = ActivityContent(state: state, staleDate: Date().addingTimeInterval(30))
        let id = activity.id
        enqueueActivityOperation { await Self.updateActivity(id: id, content: content) }
        #endif
    }

    #if canImport(ActivityKit)
    @available(iOS 16.1, *)
    private var activity: Activity<LyricsActivityAttributes>? {
        get { activityStorage as? Activity<LyricsActivityAttributes> }
        set { activityStorage = newValue }
    }
    #endif

    private func sync() {
        #if canImport(ActivityKit)
        guard #available(iOS 16.1, *), let player, !appSuspended else { return }
        let settings = LyricsLiveActivitySettings.load()
        guard settings.enabled, let song = player.current, !song.isVideo else {
            end()
            return
        }

        let fileName = LiveActivityArtworkCache.fileName(for: song.videoId)
        let artworkFile = LiveActivityAppGroup.fileURL(named: fileName) != nil ? fileName : nil
        if artworkFile == nil {
            fetchArtwork(for: song, fileName: fileName)
        }

        var currentLine: String?
        var nextLine: String?
        if case let .synced(lines, _) = player.lyrics {
            let positionMs = Int64(player.position * 1000)
            let index = lines.activeIndex(positionMs)
            if index >= 0, index < lines.count {
                currentLine = lines[index].text.components(separatedBy: .newlines).first
            }
            if index + 1 < lines.count {
                nextLine = lines[index + 1].text.components(separatedBy: .newlines).first
            }
        }

        let signature = [
            song.videoId,
            currentLine ?? "-",
            nextLine ?? "-",
            player.isPlaying ? "1" : "0",
            artworkFile ?? "-",
            settingsSignature(settings),
        ].joined(separator: "|")
        let positionDrift = abs(player.position - lastSentPosition) > 3
        guard signature != lastSignature || positionDrift else { return }

        let state = LyricsActivityAttributes.ContentState(
            title: song.title,
            artist: song.artist,
            videoId: song.videoId,
            isPlaying: player.isPlaying,
            positionSeconds: player.position,
            durationSeconds: player.duration,
            positionUpdatedAt: Date(),
            currentLine: currentLine,
            nextLine: nextLine,
            artworkFile: artworkFile,
            artworkRGB: artworkColors[song.videoId],
            appSuspended: false,
            settings: settings
        )
        lastSignature = signature
        lastSentPosition = player.position
        let content = ActivityContent(state: state, staleDate: Date().addingTimeInterval(120))

        if let activity, activity.activityState == .active || activity.activityState == .stale {
            let id = activity.id
            enqueueActivityOperation { await Self.updateActivity(id: id, content: content) }
            return
        }
        guard ActivityAuthorizationInfo().areActivitiesEnabled else { return }
        do {
            activity = try Activity.request(
                attributes: LyricsActivityAttributes(),
                content: content,
                pushType: nil
            )
        } catch {
            activity = nil
        }
        #endif
    }

    private func settingsSignature(_ settings: LyricsLiveActivitySettings) -> String {
        [
            settings.showArtwork ? "a" : "",
            settings.showTitle ? "t" : "",
            settings.showArtist ? "r" : "",
            settings.showLyrics ? "l" : "",
            settings.showProgressBar ? "p" : "",
            settings.transition.rawValue,
            settings.alignment.rawValue,
            String(format: "%.2f", settings.textSize),
            settings.useArtworkColor ? "art" : "custom",
            settings.customColor.map { "\($0.red),\($0.green),\($0.blue)" } ?? "-",
        ].joined(separator: ",")
    }

    private func fetchArtwork(for song: Song, fileName: String) {
        guard !artworkInFlight.contains(song.videoId) else { return }
        artworkInFlight.insert(song.videoId)
        Task {
            defer { artworkInFlight.remove(song.videoId) }
            guard let urlString = song.thumbnailUrl,
                  let url = URL(string: urlString),
                  let image = await ArtworkCache.shared.image(for: url, maxPixelSize: 160, priority: .backgroundRefresh),
                  let png = image.pngData(),
                  let dir = LiveActivityAppGroup.filesURL else { return }
            try? png.write(to: dir.appendingPathComponent(fileName), options: .atomic)
            if let color = await ArtworkColorExtractor.shared.dominantColor(for: image, cacheKey: urlString + "|liveactivity") {
                var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
                if UIColor(color).getRed(&r, green: &g, blue: &b, alpha: &a) {
                    artworkColors[song.videoId] = LiveActivityRGB(red: Double(r), green: Double(g), blue: Double(b))
                }
            }
            sync()
        }
    }

    private func end() {
        #if canImport(ActivityKit)
        guard #available(iOS 16.1, *), let activity else { lastSignature = nil; return }
        self.activity = nil
        lastSignature = nil
        let id = activity.id
        enqueueActivityOperation { await Self.endActivity(id: id) }
        #else
        lastSignature = nil
        #endif
    }

    #if canImport(ActivityKit)
    @available(iOS 16.1, *)
    nonisolated private static func updateActivity(
        id: String,
        content: ActivityContent<LyricsActivityAttributes.ContentState>
    ) async {
        guard let activity = Activity<LyricsActivityAttributes>.activities.first(where: { $0.id == id }) else { return }
        await activity.update(content)
    }

    @available(iOS 16.1, *)
    nonisolated private static func endActivity(id: String) async {
        guard let activity = Activity<LyricsActivityAttributes>.activities.first(where: { $0.id == id }) else { return }
        await activity.end(nil, dismissalPolicy: .immediate)
    }
    #endif
}
