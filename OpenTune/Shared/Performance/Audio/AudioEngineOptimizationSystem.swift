import Foundation
#if os(iOS) || os(tvOS) || os(visionOS)
import AVFAudio
#endif

struct AudioEventCounters: Equatable, Sendable {
    var interruptionsBegan = 0
    var interruptionsEnded = 0
    var routeChanges = 0
    var mediaServicesResets = 0
    var engineRecoveries = 0
    var engineRecoveryFailures = 0
    var playbackStarts = 0
    var abandonedStarts = 0
}

@MainActor
final class AudioEngineOptimizationSystem {
    private let coordinator: PerformanceCoordinator
    private let monitor: PerformanceMonitor
    private var observers: [NSObjectProtocol] = []
    private var pendingStart: PerformanceInterval?
    private var startHoldTask: Task<Void, Never>?
    private(set) var counters = AudioEventCounters()
    var onEvent: (@MainActor (_ message: String) -> Void)?

    init(coordinator: PerformanceCoordinator, monitor: PerformanceMonitor) {
        self.coordinator = coordinator
        self.monitor = monitor
    }

    func start() {
        #if os(iOS) || os(tvOS) || os(visionOS)
        guard observers.isEmpty else { return }
        let center = NotificationCenter.default
        observers.append(center.addObserver(forName: AVAudioSession.interruptionNotification, object: nil, queue: .main) { [weak self] note in
            let raw = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt
            MainActor.assumeIsolated {
                guard let self, let raw, let type = AVAudioSession.InterruptionType(rawValue: raw) else { return }
                self.noteInterruption(began: type == .began)
            }
        })
        observers.append(center.addObserver(forName: AVAudioSession.routeChangeNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.counters.routeChanges += 1 }
        })
        observers.append(center.addObserver(forName: AVAudioSession.mediaServicesWereResetNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.noteMediaServicesReset() }
        })
        #endif
    }

    func noteInterruption(began: Bool) {
        if began {
            counters.interruptionsBegan += 1
            abandonPendingStart()
        } else {
            counters.interruptionsEnded += 1
        }
        onEvent?(began ? "interruption began" : "interruption ended")
    }

    func noteMediaServicesReset() {
        counters.mediaServicesResets += 1
        abandonPendingStart()
        onEvent?("media services reset")
    }

    func noteEngineRecovery(succeeded: Bool) {
        if succeeded { counters.engineRecoveries += 1 } else { counters.engineRecoveryFailures += 1 }
        onEvent?(succeeded ? "engine recovered" : "engine recovery failed")
    }

    func playbackStartRequested() {
        if pendingStart != nil { counters.abandonedStarts += 1 }
        pendingStart = monitor.begin(.playbackStartup)
        coordinator.update { $0.isPlaybackStarting = true }
        startHoldTask?.cancel()
        let hold = coordinator.configuration.playbackStartHold
        startHoldTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(hold))
            guard !Task.isCancelled else { return }
            self?.releaseStartHold()
        }
    }

    func playbackStateChanged(isPlaying: Bool) {
        if isPlaying, let interval = pendingStart {
            pendingStart = nil
            counters.playbackStarts += 1
            monitor.end(interval)
        }
        coordinator.update {
            $0.isPlaying = isPlaying
            if isPlaying { $0.isPlaybackStarting = false }
        }
        if isPlaying {
            startHoldTask?.cancel()
            startHoldTask = nil
        }
    }

    func playbackStartAbandoned() {
        abandonPendingStart()
        releaseStartHold()
    }

    private func abandonPendingStart() {
        guard pendingStart != nil else { return }
        pendingStart = nil
        counters.abandonedStarts += 1
    }

    private func releaseStartHold() {
        startHoldTask?.cancel()
        startHoldTask = nil
        if coordinator.state.isPlaybackStarting { coordinator.update { $0.isPlaybackStarting = false } }
    }
}
