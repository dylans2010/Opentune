import Foundation
#if canImport(AVFoundation) && (os(iOS) || os(tvOS) || os(watchOS) || os(visionOS))
import AVFoundation
#endif

/// Coordinates the system audio session while an audio advertisement plays.
/// It keeps the playback category for background playback and reports
/// interruptions so the ad can pause and resume without touching music state.
@MainActor
public final class AKAdAudioSessionManager {
    public var onInterruptionBegan: (@MainActor @Sendable () -> Void)?
    public var onInterruptionEnded: (@MainActor @Sendable (Bool) -> Void)?

    public private(set) var isActive = false
    private var interruptionObserver: NSObjectProtocol?

    public init() {}

    @discardableResult
    public func activate() -> Bool {
        #if canImport(AVFoundation) && (os(iOS) || os(tvOS) || os(watchOS) || os(visionOS))
        let session = AVAudioSession.sharedInstance()
        do {
            if session.category != .playback {
                try session.setCategory(.playback, mode: .default, policy: .longFormAudio)
            }
            try session.setActive(true)
            isActive = true
            observeInterruptionsIfNeeded()
            return true
        } catch {
            isActive = false
            return false
        }
        #else
        isActive = true
        return true
        #endif
    }

    public func deactivate() {
        #if canImport(AVFoundation) && (os(iOS) || os(tvOS) || os(watchOS) || os(visionOS))
        // Leave the session active when background audio may continue; just
        // stop observing interruptions here.
        if let interruptionObserver {
            NotificationCenter.default.removeObserver(interruptionObserver)
            self.interruptionObserver = nil
        }
        #endif
        isActive = false
    }

    private func observeInterruptionsIfNeeded() {
        #if canImport(AVFoundation) && (os(iOS) || os(tvOS) || os(watchOS) || os(visionOS))
        guard interruptionObserver == nil else { return }
        interruptionObserver = NotificationCenter.default.addObserver(
            forName: AVAudioSession.interruptionNotification,
            object: nil,
            queue: .main
        ) { [weak self] note in
            guard let raw = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt,
                  let type = AVAudioSession.InterruptionType(rawValue: raw) else { return }
            let optionsRaw = note.userInfo?[AVAudioSessionInterruptionOptionKey] as? UInt
            let options = optionsRaw.map { AVAudioSession.InterruptionOptions(rawValue: $0) } ?? []
            MainActor.assumeIsolated {
                guard let self else { return }
                switch type {
                case .began:
                    self.onInterruptionBegan?()
                case .ended:
                    self.onInterruptionEnded?(options.contains(.shouldResume))
                @unknown default:
                    break
                }
            }
        }
        #endif
    }

    /// Releases observer resources when the coordinator is torn down.
    public func invalidate() {
        #if canImport(AVFoundation) && (os(iOS) || os(tvOS) || os(watchOS) || os(visionOS))
        if let interruptionObserver {
            NotificationCenter.default.removeObserver(interruptionObserver)
            self.interruptionObserver = nil
        }
        #endif
        isActive = false
    }
}
