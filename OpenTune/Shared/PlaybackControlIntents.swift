import AppIntents
import Foundation

@MainActor
protocol PlaybackControlling: AnyObject {
    func togglePlayback() -> Bool
    func pausePlayback() -> Bool
    func resumePlayback() -> Bool
    func nextTrack() -> Bool
    func previousTrack() -> Bool
}

@MainActor
enum PlaybackControlRegistry {
    static weak var controller: (any PlaybackControlling)?

    static func perform(_ action: (any PlaybackControlling) -> Bool) -> Bool {
        guard let controller else { return false }
        return action(controller)
    }

    /// App Intents can be instantiated before the application scene finishes
    /// registering its playback controller. Waiting briefly closes that race;
    /// sleeping cooperatively keeps the main actor free for registration.
    static func performWhenAvailable(_ action: (any PlaybackControlling) -> Bool) async -> Bool {
        for _ in 0..<40 {
            if perform(action) { return true }
            try? await Task.sleep(for: .milliseconds(75))
        }
        return perform(action)
    }
}

enum PlaybackControlIntentError: LocalizedError {
    case unavailable

    var errorDescription: String? {
        String(localized: "Listenify playback isn't ready yet. Open Listenify once, then try again.")
    }
}

@available(iOS 16.0, *)
struct PlayPauseIntent: AppIntent {
    static let title: LocalizedStringResource = "Play or Pause"
    static let description: IntentDescription? = IntentDescription("Toggles music playback in Listenify.")

    @MainActor
    func perform() async throws -> some IntentResult {
        guard await PlaybackControlRegistry.performWhenAvailable({ $0.togglePlayback() }) else { throw PlaybackControlIntentError.unavailable }
        return .result()
    }
}

@available(iOS 16.0, *)
struct PausePlaybackIntent: AppIntent {
    static let title: LocalizedStringResource = "Pause Playback"
    static let description: IntentDescription? = IntentDescription("Pauses the currently playing track in Listenify.")

    @MainActor
    func perform() async throws -> some IntentResult {
        guard await PlaybackControlRegistry.performWhenAvailable({ $0.pausePlayback() }) else { throw PlaybackControlIntentError.unavailable }
        return .result()
    }
}

@available(iOS 16.0, *)
struct ResumePlaybackIntent: AppIntent {
    static let title: LocalizedStringResource = "Resume Playback"
    static let description: IntentDescription? = IntentDescription("Resumes playback in Listenify.")

    @MainActor
    func perform() async throws -> some IntentResult {
        guard await PlaybackControlRegistry.performWhenAvailable({ $0.resumePlayback() }) else { throw PlaybackControlIntentError.unavailable }
        return .result()
    }
}

@available(iOS 16.0, *)
struct NextTrackIntent: AppIntent {
    static let title: LocalizedStringResource = "Next Track"
    static let description: IntentDescription? = IntentDescription("Skips to the next track in the Listenify queue.")

    @MainActor
    func perform() async throws -> some IntentResult {
        guard await PlaybackControlRegistry.performWhenAvailable({ $0.nextTrack() }) else { throw PlaybackControlIntentError.unavailable }
        return .result()
    }
}

@available(iOS 16.0, *)
struct PreviousTrackIntent: AppIntent {
    static let title: LocalizedStringResource = "Previous Track"
    static let description: IntentDescription? = IntentDescription("Returns to the previous track in Listenify.")

    @MainActor
    func perform() async throws -> some IntentResult {
        guard await PlaybackControlRegistry.performWhenAvailable({ $0.previousTrack() }) else { throw PlaybackControlIntentError.unavailable }
        return .result()
    }
}

@available(iOS 17.0, *)
extension PlayPauseIntent: AudioPlaybackIntent {}
@available(iOS 17.0, *)
extension PausePlaybackIntent: AudioPlaybackIntent {}
@available(iOS 17.0, *)
extension ResumePlaybackIntent: AudioPlaybackIntent {}
@available(iOS 17.0, *)
extension NextTrackIntent: AudioPlaybackIntent {}
@available(iOS 17.0, *)
extension PreviousTrackIntent: AudioPlaybackIntent {}
