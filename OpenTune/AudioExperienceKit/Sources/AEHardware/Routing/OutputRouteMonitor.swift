import Foundation
import AEFoundation

#if os(macOS)
import CoreAudio
#endif
#if os(iOS) || os(tvOS)
import AVFoundation
#endif

/// Watches the platform output route and publishes truthful `AEHardwareRoute` snapshots.
///
/// The monitor never changes the audio session category; activation is the host's decision.
public final class OutputRouteMonitor: @unchecked Sendable {
    private let lock = NSLock()
    private let controller = AudioDeviceController()
    private var continuation: AsyncStream<AEHardwareRoute?>.Continuation?
    private var observers: [NSObjectProtocol] = []
    private var started = false
    #if os(macOS)
    private var coreAudioListener: AudioObjectPropertyListenerBlock?
    #endif

    public init() {}

    deinit {
        stop()
    }

    /// A stream of route snapshots. The current route is yielded immediately.
    public func routeChanges() -> AsyncStream<AEHardwareRoute?> {
        AsyncStream(bufferingPolicy: .bufferingNewest(8)) { continuation in
            lock.lock()
            self.continuation = continuation
            lock.unlock()
            continuation.yield(controller.currentRoute())
            continuation.onTermination = { [weak self] _ in
                self?.lock.lock()
                self?.continuation = nil
                self?.lock.unlock()
            }
        }
    }

    public func currentRoute() -> AEHardwareRoute? {
        controller.currentRoute()
    }

    public func availableRoutes() -> [AEHardwareRoute] {
        controller.availableRoutes()
    }

    public func start() {
        lock.lock()
        if started {
            lock.unlock()
            return
        }
        started = true
        lock.unlock()

        #if os(iOS) || os(tvOS)
        let center = NotificationCenter.default
        observers.append(
            center.addObserver(forName: AVAudioSession.routeChangeNotification, object: nil, queue: nil) { [weak self] _ in
                self?.publish()
            }
        )
        observers.append(
            center.addObserver(forName: AVAudioSession.mediaServicesWereResetNotification, object: nil, queue: nil) { [weak self] _ in
                self?.publish()
            }
        )
        #elseif os(macOS)
        var address = AudioDeviceController.address(kAudioHardwarePropertyDefaultOutputDevice)
        let listener: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
            self?.publish()
        }
        let status = AudioObjectAddPropertyListenerBlock(
            AudioObjectID(kAudioObjectSystemObject),
            &address,
            DispatchQueue.main,
            listener
        )
        if status == noErr {
            coreAudioListener = listener
        }
        #endif
    }

    public func stop() {
        lock.lock()
        guard started else {
            lock.unlock()
            return
        }
        started = false
        let observers = self.observers
        self.observers = []
        let continuation = self.continuation
        self.continuation = nil
        #if os(macOS)
        let listener = coreAudioListener
        coreAudioListener = nil
        #endif
        lock.unlock()

        for observer in observers { NotificationCenter.default.removeObserver(observer) }
        #if os(macOS)
        if let listener {
            var address = AudioDeviceController.address(kAudioHardwarePropertyDefaultOutputDevice)
            AudioObjectRemovePropertyListenerBlock(
                AudioObjectID(kAudioObjectSystemObject),
                &address,
                DispatchQueue.main,
                listener
            )
        }
        #endif
        continuation?.finish()
    }

    private func publish() {
        let route = controller.currentRoute()
        lock.lock()
        let continuation = self.continuation
        lock.unlock()
        continuation?.yield(route)
    }
}
