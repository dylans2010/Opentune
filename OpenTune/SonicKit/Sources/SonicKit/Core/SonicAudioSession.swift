import AVFoundation
#if os(macOS)
import CoreAudio
#endif

public enum SonicSessionGrant: Sendable, Equatable {
    case exclusive
    case mixedWithPlayback
    case denied
}

@MainActor
public protocol SonicAudioSessionCoordinating: AnyObject {
    func beginSonicPlayback() -> SonicSessionGrant
    func endSonicPlayback()
}

@MainActor
public final class SonicAudioSession {
    public weak var coordinator: (any SonicAudioSessionCoordinating)?

    var onInterruption: (() -> Void)?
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

    public var isOutputMuted: Bool {
        #if os(macOS)
        false
        #else
        AVAudioSession.sharedInstance().outputVolume <= 0
        #endif
    }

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
