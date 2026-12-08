import Foundation
import os

struct PerformanceEvent: Codable, Equatable, Sendable {
    enum Category: String, Codable, Sendable {
        case policy
        case thermal
        case memory
        case energy
        case network
        case storage
        case startup
        case lifecycle
        case audio
        case scheduler
        case stability
        case regression
        case background
        case cache
    }

    var date: Date
    var category: Category
    var message: String
}

final class PerformanceDiagnosticsManager: Sendable {
    private struct Storage {
        var events: BoundedRingBuffer<PerformanceEvent>
        var counters: [PerformanceEvent.Category: Int] = [:]
        var isDirty = false
    }

    private let storage: OSAllocatedUnfairLock<Storage>
    private let logger = Logger(subsystem: PerformanceMonitor.subsystem, category: "performance")
    private let diskBudgetBytes: Int
    let fileURL: URL?

    init(configuration: PerformanceConfiguration = .standard, directory: URL? = PerformanceDiagnosticsManager.defaultDirectory()) {
        diskBudgetBytes = Int(configuration.diagnosticsDiskBudgetBytes)
        fileURL = directory?.appendingPathComponent("events.json")
        var buffer = BoundedRingBuffer<PerformanceEvent>(capacity: configuration.diagnosticsEventLimit)
        if let fileURL, let data = try? Data(contentsOf: fileURL),
           let saved = try? JSONDecoder().decode([PerformanceEvent].self, from: data) {
            for event in saved.suffix(configuration.diagnosticsEventLimit) { buffer.append(event) }
        }
        storage = OSAllocatedUnfairLock(initialState: Storage(events: buffer))
    }

    static func defaultDirectory() -> URL? {
        FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first?
            .appendingPathComponent("OpenTune", isDirectory: true)
            .appendingPathComponent("Performance", isDirectory: true)
    }

    func log(_ category: PerformanceEvent.Category, _ message: String, date: Date = Date()) {
        storage.withLock {
            $0.events.append(PerformanceEvent(date: date, category: category, message: message))
            $0.counters[category, default: 0] += 1
            $0.isDirty = true
        }
        logger.notice("[\(category.rawValue, privacy: .public)] \(message, privacy: .public)")
    }

    func events() -> [PerformanceEvent] {
        storage.withLock { $0.events.elements }
    }

    func counters() -> [PerformanceEvent.Category: Int] {
        storage.withLock { $0.counters }
    }

    func clear() {
        storage.withLock {
            $0.events.removeAll()
            $0.isDirty = false
        }
        if let fileURL { try? FileManager.default.removeItem(at: fileURL) }
    }

    @discardableResult
    func persistIfNeeded() -> Bool {
        guard let fileURL else { return false }
        let pending: [PerformanceEvent]? = storage.withLock {
            guard $0.isDirty else { return nil }
            $0.isDirty = false
            return $0.events.elements
        }
        guard var events = pending else { return false }
        let encoder = JSONEncoder()
        guard var data = try? encoder.encode(events) else { return false }
        while data.count > diskBudgetBytes, events.count > 1 {
            events.removeFirst(max(1, events.count / 4))
            guard let trimmed = try? encoder.encode(events) else { return false }
            data = trimmed
        }
        guard data.count <= diskBudgetBytes else { return false }
        do {
            try FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            try data.write(to: fileURL, options: .atomic)
            return true
        } catch {
            return false
        }
    }
}
