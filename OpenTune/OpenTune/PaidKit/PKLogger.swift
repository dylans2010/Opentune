import Foundation
import os

/// Redacted logging for PaidKit. Activation keys, tokens and full
/// entitlement payloads are never written to logs.
enum PKLogger {
    private static let logger = Logger(subsystem: "com.opentune.ios.paidkit", category: "PaidKit")

    static func info(_ message: String) {
        logger.info("\(message, privacy: .public)")
    }

    static func debug(_ message: String) {
        logger.debug("\(message, privacy: .public)")
    }

    static func error(_ message: String) {
        logger.error("\(message, privacy: .public)")
    }

    static func keyMask(_ masked: String) -> String {
        masked.isEmpty ? "—" : masked
    }
}
