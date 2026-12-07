import Foundation
import AEFoundation

#if os(iOS) || os(tvOS)
import AVFoundation
#endif
#if canImport(UIKit)
import UIKit
#endif
#if os(macOS)
import AppKit
#endif

public enum AEInterruptionReason: String, Sendable, Hashable {
    case phoneCall
    case siri
    case other

    public var displayName: String {
        switch self {
        case .phoneCall: "Phone Call"
        case .siri: "Siri"
        case .other: "Another App"
        }
    }
}

/// Typed lifecycle events the playback host must react to.
public enum AEAudioInterruptionEvent: Sendable, Hashable {
    case began(reason: AEInterruptionReason)
    case ended(shouldResume: Bool)
    case routeChanged(AEHardwareRoute?)
    case mediaServicesReset
    case willSleep
    case didWake
    case enteredBackground
    case enteredForeground
}

/// Bridges platform audio interruptions, route changes, media-services resets and sleep/wake into one
/// event stream. It never resumes playback on its own; the host decides.
public final class AudioInterruptionController: @unchecked Sendable {
    private let lock = NSLock()
    private let monitor = OutputRouteMonitor()
    private var continuation: AsyncStream<AEAudioInterruptionEvent>.Continuation?
    private var observers: [NSObjectProtocol] = []
    private var started = false

    public init() {}

    deinit {
        stop()
    }

    public func events() -> AsyncStream<AEAudioInterruptionEvent> {
        AsyncStream(bufferingPolicy: .bufferingNewest(16)) { continuation in
            lock.lock()
            self.continuation = continuation
            lock.unlock()
            continuation.onTermination = { [weak self] _ in
                self?.lock.lock()
                self?.continuation = nil
                self?.lock.unlock()
            }
        }
    }

    public func start() {
        lock.lock()
        if started {
            lock.unlock()
            return
        }
        started = true
        lock.unlock()

        let center = NotificationCenter.default

        #if os(iOS) || os(tvOS)
        observers.append(
            center.addObserver(forName: AVAudioSession.interruptionNotification, object: nil, queue: nil) { [weak self] notification in
                self?.handleInterruption(notification)
            }
        )
        observers.append(
            center.addObserver(forName: AVAudioSession.routeChangeNotification, object: nil, queue: nil) { [weak self] _ in
                self?.emit(.routeChanged(self?.monitor.currentRoute()))
            }
        )
        observers.append(
            center.addObserver(forName: AVAudioSession.mediaServicesWereResetNotification, object: nil, queue: nil) { [weak self] _ in
                self?.emit(.mediaServicesReset)
            }
        )
        #endif

        #if canImport(UIKit)
        observers.append(
            center.addObserver(forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: nil) { [weak self] _ in
                self?.emit(.enteredBackground)
            }
        )
        observers.append(
            center.addObserver(forName: UIApplication.willEnterForegroundNotification, object: nil, queue: nil) { [weak self] _ in
                self?.emit(.enteredForeground)
            }
        )
        #endif

        #if os(macOS)
        let workspaceCenter = NSWorkspace.shared.notificationCenter
        observers.append(
            workspaceCenter.addObserver(forName: NSWorkspace.willSleepNotification, object: nil, queue: nil) { [weak self] _ in
                self?.emit(.willSleep)
            }
        )
        observers.append(
            workspaceCenter.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: nil) { [weak self] _ in
                self?.emit(.didWake)
            }
        )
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
        lock.unlock()

        for observer in observers {
            NotificationCenter.default.removeObserver(observer)
            #if os(macOS)
            NSWorkspace.shared.notificationCenter.removeObserver(observer)
            #endif
        }
        continuation?.finish()
    }

    private func emit(_ event: AEAudioInterruptionEvent) {
        lock.lock()
        let continuation = self.continuation
        lock.unlock()
        continuation?.yield(event)
    }

    #if os(iOS) || os(tvOS)
    private func handleInterruption(_ notification: Notification) {
        guard let userInfo = notification.userInfo,
              let rawType = userInfo[AVAudioSessionInterruptionTypeKey] as? UInt,
              let type = AVAudioSession.InterruptionType(rawValue: rawType)
        else { return }

        switch type {
        case .began:
            let reason = interruptionReason(userInfo)
            emit(.began(reason: reason))
        case .ended:
            let optionsRaw = userInfo[AVAudioSessionInterruptionOptionKey] as? UInt ?? 0
            let options = AVAudioSession.InterruptionOptions(rawValue: optionsRaw)
            emit(.ended(shouldResume: options.contains(.shouldResume)))
        @unknown default:
            emit(.began(reason: .other))
        }
    }

    private func interruptionReason(_ userInfo: [AnyHashable: Any]) -> AEInterruptionReason {
        guard let raw = userInfo[AVAudioSessionInterruptionReasonKey] as? UInt,
              let reason = AVAudioSession.InterruptionReason(rawValue: raw)
        else { return .other }
        switch reason {
        case .default: return .other
        case .appWasSuspended: return .other
        case .builtInMicMuted: return .other
        case .routeDisconnected: return .other
        @unknown default: return .other
        }
    }
    #endif
}
