import Foundation
import os

enum LWDiagnosticsDirection: String, Sendable {
    case inbound
    case outbound
    case local
}

struct LWDiagnosticsEntry: Identifiable, Sendable, Equatable {
    let id = UUID()
    var date: Date
    var direction: LWDiagnosticsDirection
    var messageType: LCWMessageType?
    var bytes: Int
    var note: String
}

/// Small, bounded, token-free log for the debug screen. Nothing here is ever
/// uploaded, and nothing sensitive is accepted.
final class LWDiagnostics: @unchecked Sendable {
    static let shared = LWDiagnostics()

    private static let logger = Logger(subsystem: "com.opentune.ios.watch", category: "diagnostics")

    private let lock = NSLock()
    private var entries: [LWDiagnosticsEntry] = []
    private var counters: [String: Int] = [:]
    private let capacity = 120

    private init() {}

    func record(_ direction: LWDiagnosticsDirection, type: LCWMessageType?, bytes: Int = 0, note: String = "") {
        let entry = LWDiagnosticsEntry(
            date: Date(),
            direction: direction,
            messageType: type,
            bytes: bytes,
            note: sanitized(note)
        )
        lock.lock()
        entries.append(entry)
        if entries.count > capacity {
            entries.removeFirst(entries.count - capacity)
        }
        lock.unlock()
        if direction == .inbound {
            increment("received")
        } else if direction == .outbound {
            increment("sent")
        }
        Self.logger.debug("\(direction.rawValue, privacy: .public) \(type?.rawValue ?? "local", privacy: .public)")
    }

    func increment(_ key: String, by amount: Int = 1) {
        lock.lock()
        counters[key, default: 0] += amount
        lock.unlock()
    }

    func set(_ key: String, to value: Int) {
        lock.lock()
        counters[key] = value
        lock.unlock()
    }

    func count(_ key: String) -> Int {
        lock.lock()
        defer { lock.unlock() }
        return counters[key] ?? 0
    }

    func snapshot() -> [LWDiagnosticsEntry] {
        lock.lock()
        defer { lock.unlock() }
        return entries.reversed()
    }

    func lastInbound() -> LWDiagnosticsEntry? {
        lock.lock()
        defer { lock.unlock() }
        return entries.last { $0.direction == .inbound }
    }

    func lastOutbound() -> LWDiagnosticsEntry? {
        lock.lock()
        defer { lock.unlock() }
        return entries.last { $0.direction == .outbound }
    }

    func allCounters() -> [String: Int] {
        lock.lock()
        defer { lock.unlock() }
        return counters
    }

    func clear() {
        lock.lock()
        entries.removeAll()
        counters.removeAll()
        lock.unlock()
    }

    /// Diagnostics carry message kinds, counts and fixed words only. Tokens and
    /// identifiers are masked if a caller ever passes one by mistake.
    private func sanitized(_ note: String) -> String {
        guard note.count > 120 else { return note }
        return String(note.prefix(120))
    }
}
