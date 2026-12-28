import Foundation
import WatchKit
import os

/// Keeps the watch app running while a sync is on screen.
///
/// watchOS has no API that forces the display to stay on, but an extended
/// runtime session keeps the app itself alive after the wrist drops, so the
/// transfer and the verification keep going. It is started only while the sync
/// screen is visible and it is invalidated when that screen closes.
@MainActor
enum LWWakeKeeper {
    private static let logger = Logger(subsystem: "com.opentune.ios.watch", category: "wake")
    private static var session: WKExtendedRuntimeSession?

    static var isRunning: Bool { session?.state == .running || session?.state == .scheduled }

    /// Called when the sync screen appears.
    static func start() {
        guard session == nil else { return }
        let session = WKExtendedRuntimeSession()
        self.session = session
        session.start()
        logger.info("extended runtime session started")
    }

    /// Called when the sync screen closes or the sync finishes.
    static func stop() {
        guard let session else { return }
        session.invalidate()
        self.session = nil
        logger.info("extended runtime session stopped")
    }
}
