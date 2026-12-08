import AVFoundation
#if os(macOS)
import CoreAudio
#endif

/// What the app's audio session owner allows a sound to do.
public enum SonicSessionGrant: Sendable, Equatable {
    /// Nothing else of the app's is playing: play at full level.
    case exclusive
    /// The app's music is playing: play quietly underneath it and leave it alone.
    case mixedWithPlayback
    /// Stay silent.
    case denied
}

/// Implemented by whoever owns the app's shared audio session.
///
/// SonicKit never configures or activates `AVAudioSession` itself. Before the
/// first sound of a session it asks the owner, which makes any change it sees
/// fit and says how to play; after the last sound it tells the owner, which
/// puts back whatever it changed.
///
/// `beginSonicPlayback()` can be called again before `endSonicPlayback()`, when
/// an experience restarts; a second call must not stack a second change.
@MainActor
public protocol SonicAudioSessionCoordinating: AnyObject {
    func beginSonicPlayback() -> SonicSessionGrant
    func endSonicPlayback()
}

/// SonicKit's view of the system's audio state: the owner's permission, the
/// hardware rate to synthesize at, and the interruptions and route losses that
/// should silence it.
@MainActor
public final class SonicAudioSession {
    /// The app's audio session owner. Without one, sounds play in whatever
    /// session the app already has.
    public weak var coordinator: (any SonicAudioSessionCoordinating)?

    /// Another app or a call took the audio: stop at once.
    var onInterruption: (() -> Void)?
    /// The output the sound was playing through went away.
    var onOutputLost: (() -> Void)?

    private var observers: [any NSObjectProtocol] = []
    private var isActive = false

    public init(coordinator: (any SonicAudioSessionCoordinating)? = nil) {
        self.coordinator = coordinator
    }

    func begin() -> SonicSessionGrant {
        let grant = coordinator?.beginSonicPlayback() ?? .exclusive
        guard grant != .denied else { return .denied }
        isActive = true
        observe()
        return grant
    }

    func end() {
        guard isActive else { return }
        isActive = false
        observers.forEach(NotificationCenter.default.removeObserver)
        observers = []
        coordinator?.endSonicPlayback()
    }

    /// Whether the system volume is all the way down, where it can be known.
    public var isOutputMuted: Bool {
        #if os(macOS)
        false
        #else
        AVAudioSession.sharedInstance().outputVolume <= 0
        #endif
    }

    /// The rate the output hardware runs at, read without changing anything.
    public var hardwareSampleRate: Double {
        #if os(macOS)
        var device = AudioDeviceID(0)
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultOutputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, &device) == noErr else {
            return 0
        }
        var rate = Float64(0)
        size = UInt32(MemoryLayout<Float64>.size)
        address.mSelector = kAudioDevicePropertyNominalSampleRate
        return AudioObjectGetPropertyData(device, &address, 0, nil, &size, &rate) == noErr ? rate : 0
        #else
        AVAudioSession.sharedInstance().sampleRate
        #endif
    }

    private func observe() {
        #if !os(macOS)
        guard observers.isEmpty else { return }
        let center = NotificationCenter.default
        observers.append(center.addObserver(
            forName: AVAudioSession.interruptionNotification, object: nil, queue: .main
        ) { [weak self] note in
            let raw = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt
            MainActor.assumeIsolated {
                guard raw == AVAudioSession.InterruptionType.began.rawValue else { return }
                self?.onInterruption?()
            }
        })
        observers.append(center.addObserver(
            forName: AVAudioSession.routeChangeNotification, object: nil, queue: .main
        ) { [weak self] note in
            let raw = note.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt
            MainActor.assumeIsolated {
                guard raw == AVAudioSession.RouteChangeReason.oldDeviceUnavailable.rawValue else { return }
                self?.onOutputLost?()
            }
        })
        observers.append(center.addObserver(
            forName: AVAudioSession.mediaServicesWereResetNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.onInterruption?()
            }
        })
        #endif
    }
}
