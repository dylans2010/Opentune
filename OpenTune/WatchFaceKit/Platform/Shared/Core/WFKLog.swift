import Foundation
import WatchFaceKitCore
import os

/// Structured logging for WatchFaceKit. Messages contain counts, identifiers
/// and error classifications only — never song titles, account ids, tokens or
/// file paths.
enum WFKLog {
    private static let subsystem = "com.opentune.ios"

    static let general = Logger(subsystem: subsystem, category: "watchface")
    static let storage = Logger(subsystem: subsystem, category: "watchface.storage")
    static let sync = Logger(subsystem: subsystem, category: "watchface.sync")
    static let artwork = Logger(subsystem: subsystem, category: "watchface.artwork")
    static let timeline = Logger(subsystem: subsystem, category: "watchface.timeline")
    static let install = Logger(subsystem: subsystem, category: "watchface.install")
}
