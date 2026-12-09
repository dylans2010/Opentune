import AppIntents
import Foundation
import OpenTuneCore

/// Central orchestration for Listenify's Siri and App Intents integration.
///
/// Every App Intent resolves its work here, and every method delegates to the same player,
/// library and feature managers the app's own screens use. Nothing in this type duplicates
/// playback, persistence or recommendation logic. It validates input and feature availability,
/// reports accurate outcomes, records value-free diagnostics and keeps the app UI consistent.
@MainActor
final class SiriManager: PlaybackControlling {
    let player: Player
    let library: Library
    let bridge: AppPlaybackBridge
    let resolver: SiriEntityResolver
    let diagnostics = SiriDiagnosticsManager.shared
    let navigator = SiriNavigator.shared

    weak var social: SocialCenter?

    /// The manager the app registered at launch, for view code that annotates onscreen entities.
    private(set) static weak var current: SiriManager?

    private var inFlight: Set<String> = []

    init(player: Player, library: Library, bridge: AppPlaybackBridge = .shared) {
        self.player = player
        self.library = library
        self.bridge = bridge
        self.resolver = SiriEntityResolver(library: library, player: player)
        PlaybackControlRegistry.controller = self
        Self.current = self
        SiriSpotlightManager.shared.attach(self)
        SiriDonationManager.shared.attach(self)
    }

    // MARK: Execution

    /// Runs one intent's work on the main actor with diagnostics, cancellation and duplicate protection.
    /// `exclusive` actions (long generation work) refuse a second concurrent request instead of doubling it.
    func run<T: Sendable>(
        _ action: String,
        exclusive: Bool = false,
        _ body: @MainActor (SiriManager) async throws -> T
    ) async throws -> T {
        let clock = ContinuousClock()
        let start = clock.now
        guard FeatureFlags.isEnabled(FeatureFlags.appIntents) else {
            diagnostics.record(action: action, outcome: .unavailable, errorCode: "appIntentsFlag", duration: .zero)
            throw SiriError.featureUnavailable(String(localized: "Siri integration"))
        }
        if exclusive {
            guard inFlight.insert(action).inserted else {
                diagnostics.record(action: action, outcome: .duplicate, duration: .zero)
                throw SiriError.duplicateRequest
            }
        }
        defer { if exclusive { inFlight.remove(action) } }
        SiriDonationManager.shared.noteIntentExecution()
        do {
            try Task.checkCancellation()
            let value = try await body(self)
            diagnostics.record(action: action, outcome: .succeeded, duration: clock.now - start)
            return value
        } catch is CancellationError {
            diagnostics.record(action: action, outcome: .cancelled, duration: clock.now - start)
            throw CancellationError()
        } catch let error as SiriError {
            let outcome: SiriDiagnosticsManager.Outcome
            if case .featureUnavailable = error { outcome = .unavailable } else { outcome = .failed }
            diagnostics.record(action: action, outcome: outcome, errorCode: error.diagnosticCode, duration: clock.now - start)
            throw error
        } catch {
            diagnostics.record(action: action, outcome: .failed, errorCode: String(describing: type(of: error)), duration: clock.now - start)
            throw error
        }
    }

    func require(_ flag: String, _ name: LocalizedStringResource) throws {
        guard FeatureFlags.isEnabled(flag) else { throw SiriError.featureUnavailable(String(localized: name)) }
    }

    var isOffline: Bool { ConnectionStatusMonitor.shared.isOffline }

    func persist() {
        player.saveSession()
        library.flushPersistence()
    }

    // MARK: Transport (PlaybackControlling, used by the legacy transport intents and widgets)

    func togglePlayback() -> Bool { performPlayback { bridge.togglePlayback() } }
    func pausePlayback() -> Bool { performPlayback { bridge.pausePlayback() } }
    func resumePlayback() -> Bool { performPlayback { bridge.resumePlayback() } }
    func nextTrack() -> Bool { performPlayback { bridge.nextTrack() } }
    func previousTrack() -> Bool { performPlayback { bridge.previousTrack() } }

    private func performPlayback(_ action: () -> Bool) -> Bool {
        guard player.current != nil, action() else { return false }
        persist()
        return true
    }

    // MARK: Legacy intent support (iOS 26 App Shortcuts)

    func playFavorites() throws {
        guard !library.liked.isEmpty else { throw SiriError.emptyFavorites }
        guard bridge.playFavorites() else { throw SiriError.playbackUnavailable }
        persist()
    }

    func shuffleLibrary() throws {
        guard bridge.startShuffle() else { throw SiriError.emptyLibrary }
        persist()
    }

    func playPlaylist(id: String, shuffle: Bool) throws {
        guard let playlist = library.playlist(id) else { throw SiriError.playlistMissing }
        guard !playlist.songs.isEmpty else { throw SiriError.emptyPlaylist }
        guard bridge.playPlaylist(id: id, shuffle: shuffle) else { throw SiriError.playbackUnavailable }
        persist()
    }

    func playSong(id: String) throws {
        // Resolve saved identifiers again; stale shortcuts must not fabricate a deleted local track.
        guard bridge.findSong(videoId: id) != nil else { throw SiriError.songMissing }
        guard bridge.playSong(videoId: id) else { throw SiriError.playbackUnavailable }
        persist()
    }

    func startRadio(songID: String?) async throws -> String {
        if let songID { try playSong(id: songID) }
        guard let song = player.current else { throw SiriError.nothingPlaying }
        guard await bridge.startRadioFromCurrent() else { throw SiriError.radioUnavailable }
        persist()
        return song.title
    }

    func setSleepTimer(minutes: Int) throws {
        guard minutes >= 0 else { throw SiriError.invalidMinutes }
        if minutes > 0, player.current == nil { throw SiriError.nothingPlaying }
        player.sleep(inMinutes: minutes == 0 ? nil : minutes)
    }

    func playbackDescription() -> String {
        if let station = RadioPlaybackManager.shared.station {
            return String(localized: "\(station.name) radio is \(RadioPlaybackManager.shared.isPlaying ? "playing" : "paused") in Listenify.")
        }
        guard let song = player.current else {
            return String(localized: "Nothing is playing in Listenify.")
        }
        if player.isPlaying {
            return String(localized: "Playing \(song.title) by \(song.artistLine) in Listenify.")
        }
        return String(localized: "Paused on \(song.title) by \(song.artistLine) in Listenify.")
    }

    func sleepTimerDescription() -> String {
        if player.sleepAtSongEnd {
            return String(localized: "Listenify will stop at the end of the current song.")
        }
        guard let deadline = player.sleepAt, deadline > .now else {
            return String(localized: "Listenify's sleep timer is off.")
        }
        let minutes = Int(ceil(deadline.timeIntervalSinceNow / 60))
        return String(localized: "Listenify will stop in about \(minutes) minutes.")
    }
}
