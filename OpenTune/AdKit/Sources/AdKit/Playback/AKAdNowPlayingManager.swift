import Foundation
#if canImport(MediaPlayer) && (os(iOS) || os(macOS))
import MediaPlayer
#endif

/// Publishes Lock Screen and Control Center metadata while an audio
/// advertisement plays. Music metadata is republished by the host when the ad
/// ends.
@MainActor
public final class AKAdNowPlayingManager {
    private var isAdvertising = false

    public init() {}

    public func begin(creative: AKAdCreative, duration: TimeInterval) {
        isAdvertising = true
        update(elapsed: 0, duration: duration, isPlaying: true)
        #if canImport(MediaPlayer) && (os(iOS) || os(macOS))
        MPNowPlayingInfoCenter.default().playbackState = .playing
        #endif
    }

    public func update(elapsed: TimeInterval, duration: TimeInterval, isPlaying: Bool) {
        guard isAdvertising else { return }
        #if canImport(MediaPlayer) && (os(iOS) || os(macOS))
        var info: [String: Any] = [
            MPMediaItemPropertyTitle: currentTitle,
            MPMediaItemPropertyArtist: currentArtist,
            MPMediaItemPropertyPlaybackDuration: max(0, duration),
            MPNowPlayingInfoPropertyElapsedPlaybackTime: max(0, elapsed),
            MPNowPlayingInfoPropertyPlaybackRate: isPlaying ? 1.0 : 0.0,
            MPNowPlayingInfoPropertyDefaultPlaybackRate: 1.0,
        ]
        info[MPNowPlayingInfoPropertyIsLiveStream] = false
        MPNowPlayingInfoCenter.default().nowPlayingInfo = info
        MPNowPlayingInfoCenter.default().playbackState = isPlaying ? .playing : .paused
        #endif
    }

    public func end() {
        guard isAdvertising else { return }
        isAdvertising = false
        #if canImport(MediaPlayer) && (os(iOS) || os(macOS))
        MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
        MPNowPlayingInfoCenter.default().playbackState = .stopped
        #endif
    }

    private var currentTitle = "Advertisement"
    private var currentArtist = "Advertisement"

    public func setMetadata(creative: AKAdCreative) {
        currentTitle = creative.headline.isEmpty ? "Advertisement" : creative.headline
        currentArtist = "\(creative.disclosure.accessibilityLabel) — \(creative.advertiserName)"
    }
}
