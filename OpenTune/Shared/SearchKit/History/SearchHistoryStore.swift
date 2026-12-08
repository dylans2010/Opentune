import Combine
import Foundation
import OpenTuneCore

@MainActor
final class SearchHistoryStore: ObservableObject {
    static let shared = SearchHistoryStore()
    static let recordingEnabledKey = "search.history.isRecordingEnabled"
    static let saveDelay = Duration.milliseconds(500)

    @Published private(set) var entries: [SearchHistoryEntry] = []
    @Published var isRecordingEnabled: Bool {
        didSet {
            guard isRecordingEnabled != oldValue else { return }
            defaults.set(isRecordingEnabled, forKey: Self.recordingEnabledKey)
        }
    }

    private let configuration: SearchConfiguration
    private let defaults: UserDefaults
    private let persistence: SearchHistoryPersistence
    private var isLoaded = false
    private var needsSave = false
    private var removedWhileLoading: Set<String> = []
    private var clearedWhileLoading = false
    private var loadTask: Task<Void, Never>?
    private var saveTask: Task<Void, Never>?

    init(
        configuration: SearchConfiguration = .standard,
        fileURL: URL? = nil,
        defaults: UserDefaults = .standard
    ) {
        self.configuration = configuration
        self.defaults = defaults
        persistence = SearchHistoryPersistence(fileURL: fileURL ?? SearchStorageLocations.historyFileURL)
        isRecordingEnabled = defaults.object(forKey: Self.recordingEnabledKey) as? Bool ?? true
        loadTask = Task { [weak self, persistence] in
            let stored = await persistence.load()
            await self?.finishLoading(stored)
        }
    }

    func recordQuery(_ text: String) {
        guard isRecordingEnabled, let entry = SearchHistoryEntry(query: text) else { return }
        record(entry)
    }

    func recordSelection(_ entity: SearchEntity) {
        guard isRecordingEnabled else { return }
        record(SearchHistoryEntry(entity: entity))
    }

    func remove(_ entry: SearchHistoryEntry) {
        if !isLoaded { removedWhileLoading.insert(entry.id) }
        guard entries.contains(where: { $0.id == entry.id }) else { return }
        entries.removeAll { $0.id == entry.id }
        scheduleSave()
    }

    func clear() {
        if !isLoaded { clearedWhileLoading = true }
        if !entries.isEmpty { entries = [] }
        scheduleSave()
    }

    func matching(_ input: String, limit: Int) -> [SearchHistoryEntry] {
        guard limit > 0 else { return [] }
        let needle = SearchText.normalizedKey(input)
        guard !needle.isEmpty else { return Array(entries.prefix(limit)) }
        let boundary = " " + needle
        var matches: [SearchHistoryEntry] = []
        for entry in entries {
            let title = SearchText.normalizedKey(entry.title)
            guard title.hasPrefix(needle) || title.contains(boundary) else { continue }
            matches.append(entry)
            if matches.count == limit { break }
        }
        return matches
    }

    func selectionCounts() -> [String: Int] {
        var counts: [String: Int] = [:]
        for entry in entries {
            guard let entity = entry.entity else { continue }
            counts[entity.id] = entry.selectionCount
        }
        return counts
    }

    func flush() async {
        await loadTask?.value
        saveTask?.cancel()
        saveTask = nil
        guard needsSave else { return }
        await persist()
    }

    private func record(_ entry: SearchHistoryEntry) {
        var entry = entry
        if let index = entries.firstIndex(where: { $0.id == entry.id }) {
            entry.selectionCount = entries[index].selectionCount + 1
            entries.remove(at: index)
        }
        var next = entries
        next.insert(entry, at: 0)
        entries = pruned(next, now: entry.date)
        scheduleSave()
    }

    private func pruned(_ list: [SearchHistoryEntry], now: Date) -> [SearchHistoryEntry] {
        let cutoff = now.addingTimeInterval(-configuration.historyRetention)
        var queries = 0
        var selections = 0
        var seen = Set<String>()
        var kept: [SearchHistoryEntry] = []
        kept.reserveCapacity(list.count)
        for entry in list where entry.date >= cutoff && seen.insert(entry.id).inserted {
            if entry.isQuery {
                guard queries < configuration.historyQueryLimit else { continue }
                queries += 1
            } else {
                guard selections < configuration.historyResultLimit else { continue }
                selections += 1
            }
            kept.append(entry)
        }
        return kept
    }

    private func finishLoading(_ stored: [SearchHistoryEntry]) async {
        let now = Date()
        var merged = entries
        var positions: [String: Int] = [:]
        for (index, entry) in merged.enumerated() { positions[entry.id] = index }
        let loaded = clearedWhileLoading ? [] : stored.filter { !removedWhileLoading.contains($0.id) }
        for entry in loaded {
            if let position = positions[entry.id] {
                merged[position].selectionCount += entry.selectionCount
            } else {
                positions[entry.id] = merged.count
                merged.append(entry)
            }
        }
        let hasLegacy = SearchHistoryMigration.hasLegacyData(in: defaults)
        var migrated = 0
        if hasLegacy {
            for entry in SearchHistoryMigration.legacyEntries(in: defaults, now: now) where positions[entry.id] == nil {
                var entry = entry
                if let oldest = merged.last?.date, entry.date > oldest {
                    entry.date = oldest.addingTimeInterval(-Double(migrated + 1))
                }
                positions[entry.id] = merged.count
                merged.append(entry)
                migrated += 1
            }
        }
        let result = pruned(merged, now: now)
        let changedOnDisk = result != stored
        if result != entries { entries = result }
        isLoaded = true
        removedWhileLoading.removeAll()
        clearedWhileLoading = false
        loadTask = nil
        if hasLegacy {
            saveTask?.cancel()
            saveTask = nil
            if await persist() {
                SearchHistoryMigration.removeLegacyData(from: defaults)
            }
        } else if changedOnDisk || needsSave {
            scheduleSave()
        }
    }

    private func scheduleSave() {
        needsSave = true
        guard isLoaded else { return }
        saveTask?.cancel()
        saveTask = Task { [weak self] in
            try? await Task.sleep(for: Self.saveDelay)
            guard !Task.isCancelled else { return }
            await self?.persist()
        }
    }

    @discardableResult
    private func persist() async -> Bool {
        needsSave = false
        let snapshot = entries
        let saved = await persistence.save(snapshot)
        if !saved { needsSave = true }
        return saved
    }
}
