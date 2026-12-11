import Combine
import Foundation
import OpenTuneCore

@MainActor
final class ListenifyVoiceService: ObservableObject {
    static let shared = ListenifyVoiceService()

    @Published private(set) var voices: [ListenifyVoice] = ListenifyVoiceCatalog.fallbackVoices
    @Published private(set) var isLoading = false

    private var refreshTask: Task<Void, Never>?
    private var lastRefreshAt: Date?

    private static let refreshInterval: TimeInterval = 6 * 3_600
    private nonisolated static let pageSize = 100
    private nonisolated static let maxPages = 8

    private init() {
        if let cached = Self.loadCached() {
            voices = Self.merged(cached)
        }
    }

    var catalog: [ListenifyVoice] { voices }

    func voice(for id: String) -> ListenifyVoice? {
        voices.first { $0.id == id } ?? ListenifyVoiceCatalog.entry(for: id)
    }

    func displayName(for id: String) -> String {
        voice(for: id)?.title ?? id
    }

    func refreshIfNeeded() {
        if let last = lastRefreshAt, Date().timeIntervalSince(last) < Self.refreshInterval { return }
        refresh()
    }

    func refresh() {
        guard refreshTask == nil else { return }
        isLoading = true
        refreshTask = Task { [weak self] in
            defer {
                self?.refreshTask = nil
                self?.isLoading = false
            }
            guard let fetched = await Self.fetchVoices(), !Task.isCancelled else { return }
            self?.lastRefreshAt = Date()
            self?.voices = Self.merged(fetched)
            Self.store(fetched)
        }
    }

    private static func merged(_ fetched: [ListenifyVoice]) -> [ListenifyVoice] {
        var seen = Set<String>()
        var merged: [ListenifyVoice] = [ListenifyVoiceCatalog.defaultVoice]
        seen.insert(ListenifyVoiceCatalog.defaultVoiceId)
        let sorted = fetched.sorted { $0.taskCount > $1.taskCount }
        merged += sorted.filter { seen.insert($0.id).inserted }
        return merged
    }

    private nonisolated static func fetchVoices() async -> [ListenifyVoice]? {
        guard let base = ListenifyVoiceCredentials.catalogEndpoint else { return nil }
        var all: [ListenifyVoice] = []
        var fetchedAny = false
        for page in 1...maxPages {
            var components = URLComponents(url: base, resolvingAgainstBaseURL: false)
            components?.queryItems = [
                URLQueryItem(name: "licensed", value: "true"),
                URLQueryItem(name: "page_size", value: "\(pageSize)"),
                URLQueryItem(name: "page_number", value: "\(page)"),
                URLQueryItem(name: "sort_by", value: "task_count"),
            ]
            guard let url = components?.url else { break }
            var request = URLRequest(url: url)
            request.setValue("Bearer \(ListenifyVoiceCredentials.apiKey)", forHTTPHeaderField: "Authorization")
            request.timeoutInterval = 20
            guard let (data, response) = try? await URLSession.shared.data(for: request),
                  let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode),
                  let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let items = json["items"] as? [[String: Any]] else { break }
            fetchedAny = true
            for item in items {
                guard let id = item["_id"] as? String, !id.isEmpty else { continue }
                let title = (item["title"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
                all.append(ListenifyVoice(
                    id: ListenifyVoiceCatalog.voiceId(forReferenceId: id),
                    title: (title?.isEmpty == false ? title : nil) ?? id,
                    languages: (item["languages"] as? [String]) ?? [],
                    taskCount: item["task_count"] as? Int ?? 0
                ))
            }
            if items.count < pageSize { break }
        }
        return fetchedAny ? all : nil
    }

    private nonisolated static var storeURL: URL {
        FeatureCacheDirectory.url("ListenifyVoices").appendingPathComponent("voices.json")
    }

    private nonisolated static func store(_ voices: [ListenifyVoice]) {
        do {
            try FileManager.default.createDirectory(at: storeURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            let encoder = JSONEncoder()
            try encoder.encode(voices).write(to: storeURL, options: .atomic)
        } catch {
        }
    }

    private static func loadCached() -> [ListenifyVoice]? {
        guard let data = try? Data(contentsOf: storeURL),
              let voices = try? JSONDecoder().decode([ListenifyVoice].self, from: data),
              !voices.isEmpty else { return nil }
        return voices
    }
}
