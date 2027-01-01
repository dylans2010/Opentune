import Combine
import Foundation
import MediaPlayer
import OpenTuneCore
import UIKit

/// Shows the current lyric line in the system Now Playing artist field.
///
/// The Lock Screen media player, Control Center now-playing card and CarPlay
/// all read `MPNowPlayingInfoCenter.default().nowPlayingInfo`. When this
/// manager is enabled, it replaces `MPMediaItemPropertyArtist` with the active
/// synced lyric line for the current track. It updates `Player`'s now-playing
/// artist provider and pushes the change immediately, then keeps the field in
/// sync as playback position advances.
///
/// Only documented MediaPlayer APIs are used. The manager never controls the
/// lock-screen appearance directly.
@MainActor
final class LockScreenLyricsManager: ObservableObject {
    static let shared = LockScreenLyricsManager()

    static let enabledDefaultsKey = "lyrics.lockScreen.enabled"

    @Published private(set) var isEnabled = false
    @Published private(set) var currentLine: String?

    private weak var player: Player?
    private weak var library: Library?
    private var cancellables: Set<AnyCancellable> = []
    private var lastAppliedLine: String?
    private var lastAppliedVideoID: String?
    private var defaultsObserver: NSObjectProtocol?
    private var isApplying = false

    private init() {}

    /// Starts observing playback and preference changes. Safe to call more
    /// than once; existing subscriptions are replaced.
    func attach(player: Player) {
        self.player = player
        library = player.library
        isEnabled = Self.isEnabledPreference
        player.setNowPlayingArtistProvider { [weak self] song in
            self?.artistOverride(for: song)
        }
        rebuildSubscriptions(player: player)
        installNotificationsIfNeeded()
        applyIfNeeded(force: true)
        if isEnabled && player.current != nil {
            player.updateNowPlaying()
        }
    }

    /// Changes the feature state from App Features. Persists the preference
    /// and immediately updates the system Now Playing metadata.
    func setEnabled(_ enabled: Bool) {
        guard Self.isEnabledPreference != enabled || !isEnabled else { return }
        Self.writePreference(enabled)
        isEnabled = enabled
        currentLine = enabled ? activeLine(for: player?.current, position: player?.position ?? 0) : nil
        lastAppliedLine = nil
        lastAppliedVideoID = nil
        if let player {
            player.setNowPlayingArtistProvider { [weak self] song in
                self?.artistOverride(for: song)
            }
            player.updateNowPlaying()
            applyIfNeeded(force: true)
        }
        objectWillChange.send()
    }

    static var isEnabledPreference: Bool {
        if let suite = UserDefaults(suiteName: "group.com.opentune.ios"),
           suite.object(forKey: enabledDefaultsKey) != nil {
            return suite.bool(forKey: enabledDefaultsKey)
        }
        return UserDefaults.standard.bool(forKey: enabledDefaultsKey)
    }

    static func writePreference(_ enabled: Bool) {
        UserDefaults.standard.set(enabled, forKey: enabledDefaultsKey)
        UserDefaults(suiteName: "group.com.opentune.ios")?.set(enabled, forKey: enabledDefaultsKey)
    }

    // MARK: Artist override

    /// Returns the lyric line that should replace the artist name in the
    /// system Now Playing metadata, or nil to keep the real artist.
    func artistOverride(for song: Song?) -> String? {
        guard isEnabled, let song, let player, player.current?.videoId == song.videoId else { return nil }
        return activeLine(for: song, position: player.position)
    }

    /// The literal active synced line at `position`, or nil when the song has
    /// no timestamped lyrics yet.
    func activeLine(for song: Song?, position: Double) -> String? {
        guard let song,
              !song.isVideo,
              let lyrics = lyricsFor(song) else { return nil }
        switch lyrics {
        case let .synced(lines, _):
            guard !lines.isEmpty else { return nil }
            let index = lines.activeIndex(Int64((position * 1_000).rounded()))
            guard lines.indices.contains(index) else { return nil }
            let text = clean(lines[index].text)
            return text.isEmpty ? nil : conciseLine(text)
        case let .plain(text, _):
            guard let first = clean(text).components(separatedBy: .newlines).first, !first.isEmpty else { return nil }
            return conciseLine(first)
        }
    }

    /// Lock Screen lines must stay on two short lines. Long synced lines
    /// are shortened by whole words without changing their timing.
    private func conciseLine(_ text: String, maxCharacters: Int = 42) -> String {
        let collapsed = text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        guard collapsed.count > maxCharacters else { return collapsed }
        var result = ""
        for word in collapsed.split(separator: " ") {
            let candidate = result.isEmpty ? String(word) : "\(result) \(word)"
            if candidate.count > maxCharacters { break }
            result = candidate
        }
        guard !result.isEmpty else { return String(collapsed.prefix(maxCharacters - 1)) + "…" }
        if result.count < collapsed.count {
            result = result.trimmingCharacters(in: .whitespacesAndNewlines) + "…"
        }
        return result
    }

    private func lyricsFor(_ song: Song) -> Lyrics? {
        guard let player, player.current?.videoId == song.videoId, let lyrics = player.lyrics else {
            return nil
        }
        return lyrics
    }

    private func clean(_ text: String) -> String {
        text
            .components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .first { !$0.isEmpty } ?? ""
    }

    // MARK: Playback observation

    private func rebuildSubscriptions(player: Player) {
        cancellables.removeAll()
        player.$lyrics
            .sink { [weak self] _ in self?.applyIfNeeded() }
            .store(in: &cancellables)
        player.$isPlaying
            .sink { [weak self] _ in self?.applyIfNeeded(force: true) }
            .store(in: &cancellables)
        player.progress.$position
            .throttle(for: .milliseconds(120), scheduler: RunLoop.main, latest: true)
            .sink { [weak self] _ in self?.applyIfNeeded() }
            .store(in: &cancellables)
        player.progress.$duration
            .sink { [weak self] _ in self?.applyIfNeeded() }
            .store(in: &cancellables)
        if let library {
            library.$allLibrarySongs
                .sink { [weak self] _ in self?.applyIfNeeded() }
                .store(in: &cancellables)
        }
    }

    private func installNotificationsIfNeeded() {
        guard defaultsObserver == nil else { return }
        defaultsObserver = NotificationCenter.default.addObserver(
            forName: UserDefaults.didChangeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.preferenceDidChange() }
        }
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(appDidEnterBackground),
            name: UIApplication.didEnterBackgroundNotification,
            object: nil
        )
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(appWillEnterForeground),
            name: UIApplication.willEnterForegroundNotification,
            object: nil
        )
    }

    private func preferenceDidChange() {
        let preference = Self.isEnabledPreference
        guard preference != isEnabled else { return }
        isEnabled = preference
        currentLine = preference ? activeLine(for: player?.current, position: player?.position ?? 0) : nil
        lastAppliedLine = nil
        lastAppliedVideoID = nil
        if let player {
            player.setNowPlayingArtistProvider { [weak self] song in
                self?.artistOverride(for: song)
            }
            player.updateNowPlaying()
        }
        objectWillChange.send()
    }

    /// Updates the Now Playing artist field when the active line changes.
    private func applyIfNeeded(force: Bool = false) {
        guard let player, let song = player.current else {
            if currentLine != nil {
                currentLine = nil
            }
            lastAppliedLine = nil
            lastAppliedVideoID = nil
            return
        }
        guard isEnabled else {
            if currentLine != nil { currentLine = nil }
            return
        }
        let line = activeLine(for: song, position: player.position)
        if currentLine != line {
            currentLine = line
        }
        let changedSong = lastAppliedVideoID != song.videoId
        let changedLine = lastAppliedLine != line
        guard force || changedSong || changedLine else { return }
        guard canWriteNowPlaying(), player.hasPublishedNowPlayingSession else { return }
        lastAppliedVideoID = song.videoId
        lastAppliedLine = line
        writeArtistToNowPlaying(line ?? song.artist, for: song, position: player.position)
    }

    private func canWriteNowPlaying() -> Bool {
        !RadioPlaybackManager.shared.isActive
    }


    private func writeArtistToNowPlaying(_ artist: String, for song: Song, position: Double) {
        guard !isApplying else { return }
        isApplying = true
        defer { isApplying = false }
        var info = MPNowPlayingInfoCenter.default().nowPlayingInfo ?? [:]
        if info[MPMediaItemPropertyTitle] == nil {
            info[MPMediaItemPropertyTitle] = song.title
        }
        info[MPMediaItemPropertyArtist] = artist
        if info[MPMediaItemPropertyPlaybackDuration] == nil {
            info[MPMediaItemPropertyPlaybackDuration] = player?.duration ?? 0
        }
        info[MPNowPlayingInfoPropertyElapsedPlaybackTime] = position
        if let player {
            let rate = player.isPlaying ? Double(player.speed) : 0.0
            info[MPNowPlayingInfoPropertyPlaybackRate] = rate
            info[MPNowPlayingInfoPropertyDefaultPlaybackRate] = Double(player.speed)
        }
        MPNowPlayingInfoCenter.default().nowPlayingInfo = info
        if let player {
            MPNowPlayingInfoCenter.default().playbackState = player.isPlaying ? .playing : .paused
        }
    }

    @objc private func appDidEnterBackground() {
        MainActor.assumeIsolated {
            applyIfNeeded(force: true)
        }
    }

    @objc private func appWillEnterForeground() {
        MainActor.assumeIsolated {
            applyIfNeeded(force: true)
        }
    }
}
