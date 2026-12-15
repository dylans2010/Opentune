import Foundation
import os

public struct PersistenceWriteEvent: Sendable {
    public var store: String
    public var seconds: TimeInterval
    public var bytes: Int
    public var succeeded: Bool
    public var directory: URL?

    public init(store: String, seconds: TimeInterval, bytes: Int, succeeded: Bool, directory: URL? = nil) {
        self.store = store
        self.seconds = seconds
        self.bytes = bytes
        self.succeeded = succeeded
        self.directory = directory
    }
}

public enum CorePerformanceHooks {
    private static let persistenceObserver = OSAllocatedUnfairLock<(@Sendable (PersistenceWriteEvent) -> Void)?>(initialState: nil)

    public static func setPersistenceObserver(_ observer: (@Sendable (PersistenceWriteEvent) -> Void)?) {
        persistenceObserver.withLock { $0 = observer }
    }

    public static func reportPersistenceWrite(_ event: PersistenceWriteEvent) {
        let observer = persistenceObserver.withLock { $0 }
        observer?(event)
    }
}

public enum SaveCoalescing {
    public static let minimumDelay: TimeInterval = 0.08
    public static let maximumDelay: TimeInterval = 1.0
    public static let maximumPostponement: TimeInterval = 2.0

    public static func delay(lastWriteSeconds: TimeInterval?, pendingFor: TimeInterval) -> TimeInterval {
        var delay = minimumDelay
        if let lastWriteSeconds, lastWriteSeconds.isFinite, lastWriteSeconds > 0 {
            delay = min(maximumDelay, max(minimumDelay, lastWriteSeconds * 4))
        }
        let remaining = maximumPostponement - max(0, pendingFor)
        return max(0, min(delay, remaining))
    }
}
