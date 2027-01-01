import Foundation
import OpenTuneCore

/// Temporary on-disk cache for streamed (not downloaded) audio.
///
/// Streams are kept as a byte prefix from offset 0. The resource loader serves
/// any cached range without network, and both the loader and the queue
/// prefetcher append new bytes in order. This lets the next songs in the queue
/// start instantly while still keeping the cache temporary and disposable.
final class StreamAudioCache: @unchecked Sendable {
    static let shared = StreamAudioCache()

    private let lock = NSLock()
    private let directory: URL
    private let maxBytes: Int64 = 180 * 1024 * 1024
    private let maxEntries = 20
    // 256 KB chunks cut the time until the first bytes are ready while
    // keeping the number of range requests low for long songs.
    private let chunkSize: Int64 = 256 * 1024

    private var lengths: [String: Int64] = [:]
    private var expectedLengths: [String: Int64] = [:]
    private var lastAccess: [String: Date] = [:]
    private var activePrefetch: Set<String> = []
    private var pinned: Set<String> = []

    private init() {
        let base = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
        directory = base.appendingPathComponent("OpenTuneStreamCache", isDirectory: true)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        loadIndex()
        purgeOld(olderThan: 12 * 60 * 60)
        trimToBudget()
    }

    // MARK: Paths and index

    private func safeId(_ videoId: String) -> String {
        let allowed = Set("abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789_-")
        return String(videoId.map { allowed.contains($0) ? $0 : "_" })
    }

    private func audioURL(_ videoId: String) -> URL {
        directory.appendingPathComponent("\(safeId(videoId)).stream")
    }

    private func lengthURL(_ videoId: String) -> URL {
        directory.appendingPathComponent("\(safeId(videoId)).length")
    }

    private func pinsURL() -> URL {
        directory.appendingPathComponent("pins.txt")
    }

    private func savePinsLocked() {
        try? pinned.sorted().joined(separator: "\n").write(to: pinsURL(), atomically: true, encoding: .utf8)
    }

    private func loadIndex() {
        let files = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: [.contentModificationDateKey, .fileSizeKey])) ?? []
        let dateFormatter = ISO8601DateFormatter()
        for file in files where file.pathExtension == "stream" {
            let id = file.deletingPathExtension().lastPathComponent
            let size = Int64((try? file.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
            let date = (try? file.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? Date()
            guard size > 0 else {
                try? FileManager.default.removeItem(at: file)
                continue
            }
            lengths[id] = size
            lastAccess[id] = date
            if let raw = try? String(contentsOf: lengthURL(id), encoding: .utf8),
               let expected = Int64(raw.trimmingCharacters(in: .whitespacesAndNewlines)), expected > 0 {
                expectedLengths[id] = expected
            }
        }
        if let raw = try? String(contentsOf: pinsURL(), encoding: .utf8) {
            pinned = Set(raw.split(whereSeparator: \.isNewline).map(String.init).filter { !$0.isEmpty })
        }
        _ = dateFormatter
    }

    /// Pins keep a song in the cache for offline playback (songs added through
    /// "Add to Queue"). Pinned songs are not purged or evicted automatically.
    func pin(_ videoId: String) {
        guard !videoId.isEmpty else { return }
        lock.lock()
        defer { lock.unlock() }
        if pinned.insert(videoId).inserted { savePinsLocked() }
    }

    func unpin(_ videoId: String) {
        guard !videoId.isEmpty else { return }
        lock.lock()
        defer { lock.unlock() }
        if pinned.remove(videoId) != nil { savePinsLocked() }
    }

    private func purgeOld(olderThan seconds: TimeInterval) {
        let cutoff = Date().addingTimeInterval(-seconds)
        for (id, date) in lastAccess where date < cutoff && !pinned.contains(id) {
            deleteLocked(id)
        }
    }

    // MARK: Queries

    func cachedLength(for videoId: String) -> Int64 {
        lock.lock()
        defer { lock.unlock() }
        return currentLengthLocked(videoId)
    }

    func expectedLength(for videoId: String) -> Int64? {
        lock.lock()
        defer { lock.unlock() }
        return expectedLengths[videoId]
    }

    func isComplete(_ videoId: String) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        guard let expected = expectedLengths[videoId], expected > 0 else { return false }
        return currentLengthLocked(videoId) >= expected
    }

    func contains(_ videoId: String) -> Bool {
        cachedLength(for: videoId) > 0
    }

    func touch(_ videoId: String) {
        lock.lock()
        lastAccess[videoId] = Date()
        lock.unlock()
    }

    // MARK: Reads and writes

    /// Reads up to `length` cached bytes starting at `offset`. Returns an empty
    /// value when that range is not cached yet.
    func read(videoId: String, offset: Int64, length: Int64) -> Data {
        guard offset >= 0, length > 0 else { return Data() }
        lock.lock()
        defer { lock.unlock() }
        let available = currentLengthLocked(videoId)
        guard offset < available else { return Data() }
        let count = Int(min(length, available - offset))
        let url = audioURL(videoId)
        guard let handle = try? FileHandle(forReadingFrom: url) else { return Data() }
        defer { try? handle.close() }
        do {
            try handle.seek(toOffset: UInt64(offset))
            let data = try handle.read(upToCount: count) ?? Data()
            if !data.isEmpty { lastAccess[videoId] = Date() }
            return data
        } catch {
            return Data()
        }
    }

    func setExpectedLength(_ videoId: String, _ length: Int64) {
        guard length > 0 else { return }
        lock.lock()
        defer { lock.unlock() }
        if expectedLengths[videoId] != length {
            expectedLengths[videoId] = length
            try? String(length).write(to: lengthURL(videoId), atomically: true, encoding: .utf8)
        }
    }

    /// Appends bytes only when they continue the cached prefix. Duplicate or
    /// out-of-order bytes are dropped, so the loader and prefetcher can race
    /// safely.
    @discardableResult
    func store(videoId: String, offset: Int64, data: Data, expectedLength: Int64? = nil) -> Bool {
        guard offset >= 0, !data.isEmpty else { return true }
        lock.lock()
        defer { lock.unlock() }
        if let expectedLength, expectedLength > 0, expectedLengths[videoId] != expectedLength {
            expectedLengths[videoId] = expectedLength
            try? String(expectedLength).write(to: lengthURL(videoId), atomically: true, encoding: .utf8)
        }
        let current = currentLengthLocked(videoId)
        guard offset == current else { return false }
        let url = audioURL(videoId)
        do {
            if !FileManager.default.fileExists(atPath: url.path) {
                FileManager.default.createFile(atPath: url.path, contents: nil)
            }
            let handle = try FileHandle(forWritingTo: url)
            defer { try? handle.close() }
            try handle.seekToEnd()
            try handle.write(contentsOf: data)
            lengths[videoId] = current + Int64(data.count)
            lastAccess[videoId] = Date()
            return true
        } catch {
            return false
        }
    }

    @discardableResult
    func remove(_ videoId: String) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        guard !pinned.contains(videoId) else { return false }
        guard currentLengthLocked(videoId) > 0 || expectedLengths[videoId] != nil else { return false }
        deleteLocked(videoId)
        return true
    }

    private func deleteLocked(_ videoId: String) {
        try? FileManager.default.removeItem(at: audioURL(videoId))
        try? FileManager.default.removeItem(at: lengthURL(videoId))
        lengths.removeValue(forKey: videoId)
        expectedLengths.removeValue(forKey: videoId)
        lastAccess.removeValue(forKey: videoId)
    }

    private func currentLengthLocked(_ videoId: String) -> Int64 {
        if let known = lengths[videoId] { return known }
        let size = Int64((try? audioURL(videoId).resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
        if size > 0 {
            lengths[videoId] = size
            if lastAccess[videoId] == nil { lastAccess[videoId] = Date() }
        }
        return size
    }

    // MARK: Prefetch

    /// Downloads the full stream to the temporary cache. Playback can read the
    /// growing prefix at any time, so the song starts after the first chunks
    /// arrive while the rest keeps downloading.
    func prefetch(videoId: String, url: URL, headers: [String: String], contentLength: Int64?, maxBytes: Int64? = nil) async {
        guard !videoId.isEmpty else { return }
        guard beginPrefetch(videoId) else { return }
        defer { endPrefetch(videoId) }
        if let contentLength, contentLength > 0 {
            setExpectedLength(videoId, contentLength)
        }
        var offset = cachedLength(for: videoId)
        var consecutiveFailures = 0
        while !Task.isCancelled {
            if let maxBytes, offset >= maxBytes { break }
            let total = expectedLength(for: videoId)
            if let total, offset >= total { break }
            var step: Int64 = if let total {
                min(chunkSize, max(1, total - offset))
            } else {
                chunkSize
            }
            if let maxBytes {
                step = min(step, max(1, maxBytes - offset))
            }
            var req = URLRequest(url: url, timeoutInterval: 30)
            for (key, value) in headers { req.setValue(value, forHTTPHeaderField: key) }
            req.setValue("bytes=\(offset)-\(offset + step - 1)", forHTTPHeaderField: "Range")
            do {
                let (raw, response) = try await OpenTuneNetwork.mediaSession.data(for: req)
                guard !Task.isCancelled else { return }
                guard let http = response as? HTTPURLResponse else { return }
                if http.statusCode == 416 {
                    if offset > 0 { setExpectedLength(videoId, offset) }
                    break
                }
                guard (200..<300).contains(http.statusCode) else {
                    consecutiveFailures += 1
                    if consecutiveFailures >= 2 { return }
                    try? await Task.sleep(for: .seconds(1))
                    continue
                }
                consecutiveFailures = 0
                var payload = raw
                if let range = http.value(forHTTPHeaderField: "Content-Range"),
                   let totalPart = range.split(separator: "/").last.flatMap({ Int64($0) }), totalPart > 0 {
                    setExpectedLength(videoId, totalPart)
                } else if http.statusCode == 200 {
                    let total = Int64(raw.count)
                    if offset > 0 {
                        let start = Int(min(offset, total))
                        payload = raw.subdata(in: start..<raw.count)
                    } else {
                        setExpectedLength(videoId, total)
                    }
                }
                guard !payload.isEmpty else { break }
                let stored = store(videoId: videoId, offset: offset, data: payload)
                guard stored else { break }
                offset += Int64(payload.count)
                if let total = expectedLength(for: videoId) {
                    if offset >= total { break }
                } else if Int64(payload.count) < step {
                    // Server returned less than the requested range at EOF.
                    setExpectedLength(videoId, offset)
                    break
                }
                if http.statusCode == 200 { break }
            } catch is CancellationError {
                return
            } catch {
                if Task.isCancelled { return }
                consecutiveFailures += 1
                if consecutiveFailures >= 2 { return }
                try? await Task.sleep(for: .milliseconds(800))
            }
        }
        trimToBudget()
    }

    private func beginPrefetch(_ videoId: String) -> Bool {
        lock.withLock {
            if activePrefetch.contains(videoId) { return false }
            if let expected = expectedLengths[videoId], currentLengthLocked(videoId) >= expected {
                lastAccess[videoId] = Date()
                return false
            }
            activePrefetch.insert(videoId)
            return true
        }
    }

    private func endPrefetch(_ videoId: String) {
        lock.withLock { _ = activePrefetch.remove(videoId) }
    }

    // MARK: Eviction

    /// Keeps the cache under its size and entry limits by dropping the least
    /// recently used songs first.
    func trimToBudget() {
        lock.lock()
        defer { lock.unlock() }
        var entries: [(id: String, size: Int64, date: Date)] = lengths.compactMap { id, size in
            guard size > 0, !activePrefetch.contains(id), !pinned.contains(id) else { return nil }
            return (id, size, lastAccess[id] ?? .distantPast)
        }
        var total = entries.reduce(Int64(0)) { $0 + $1.size }
        entries.sort { $0.date < $1.date }
        var count = lengths.count
        var index = 0
        while (total > maxBytes || count > maxEntries), index < entries.count {
            let entry = entries[index]
            deleteLocked(entry.id)
            total -= entry.size
            count -= 1
            index += 1
        }
    }

    func removeAll() {
        lock.lock()
        defer { lock.unlock() }
        for id in Array(lengths.keys) + Array(expectedLengths.keys) {
            try? FileManager.default.removeItem(at: audioURL(id))
            try? FileManager.default.removeItem(at: lengthURL(id))
        }
        lengths.removeAll()
        expectedLengths.removeAll()
        lastAccess.removeAll()
        pinned.removeAll()
        savePinsLocked()
    }
}
