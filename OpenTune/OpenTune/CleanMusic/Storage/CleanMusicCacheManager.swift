import AVFoundation
import Foundation
import OpenTuneCore

private struct CleanMusicProcessedEntry: Codable, Hashable, Sendable {
    var key: String
    var fileName: String
    var sourceFingerprint: String
    var configurationFingerprint: String
    var analysisFingerprint: String
    var methods: [CleanMusicProcessingMethod]
    var duration: Double
    var frameCount: Int64
    var bytes: Int64
    var createdAt: Date
    var lastAccessedAt: Date
}

actor CleanMusicCacheManager: FeatureCacheParticipant {
    nonisolated let cacheID = "cleanMusic"
    nonisolated let cacheDisplayName = "Clean Music"

    static let shared = CleanMusicCacheManager()
    static let maxProcessedBytes: Int64 = 768 * 1_024 * 1_024
    static let maxStreamBytes: Int64 = 512 * 1_024 * 1_024
    static let processedMaxAge: TimeInterval = 21 * 24 * 60 * 60
    static let streamMaxAge: TimeInterval = 7 * 24 * 60 * 60

    private let root: URL
    private let analysisDirectory: URL
    private let processedDirectory: URL
    private let streamDirectory: URL
    private let manifestURL: URL
    private let statisticsURL: URL
    private var processedEntries: [String: CleanMusicProcessedEntry] = [:]
    private var statistics: CleanMusicStatistics
    private var statisticsSaveTask: Task<Void, Never>?
    private var sourceFingerprints: [String: String] = [:]

    init(root: URL? = nil) {
        let cacheRoot = root ?? FeatureCacheDirectory.url("CleanMusic")
        self.root = cacheRoot
        analysisDirectory = cacheRoot.appendingPathComponent("Analysis", isDirectory: true)
        processedDirectory = cacheRoot.appendingPathComponent("Processed", isDirectory: true)
        streamDirectory = cacheRoot.appendingPathComponent("Streams", isDirectory: true)
        manifestURL = cacheRoot.appendingPathComponent("processed-manifest.json")
        let persistent = OpenTuneCacheLocations.authoritativeRoot.appendingPathComponent("CleanMusic", isDirectory: true)
        try? FileManager.default.createDirectory(at: persistent, withIntermediateDirectories: true)
        statisticsURL = persistent.appendingPathComponent("statistics.json")
        for directory in [analysisDirectory, processedDirectory, streamDirectory] {
            try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        }
        var restoredEntries: [String: CleanMusicProcessedEntry] = [:]
        if let data = try? Data(contentsOf: manifestURL),
           let entries = try? JSONDecoder.cleanMusic.decode([String: CleanMusicProcessedEntry].self, from: data) {
            let processedDirectoryURL = processedDirectory
            restoredEntries = entries.filter { FileManager.default.fileExists(atPath: processedDirectoryURL.appendingPathComponent($0.value.fileName).path) }
        }
        processedEntries = restoredEntries
        if let data = try? Data(contentsOf: statisticsURL),
           let decoded = try? JSONDecoder.cleanMusic.decode(CleanMusicStatistics.self, from: data) {
            statistics = decoded
        } else {
            statistics = CleanMusicStatistics()
        }
    }

    func analysis(for track: Song, lyricsHash: String, audioVersionID: String, configuration: CleanMusicConfiguration) -> CleanMusicAnalysis? {
        let key = analysisKey(trackID: track.videoId, lyricsHash: lyricsHash, audioVersionID: audioVersionID, configuration: configuration)
        let url = analysisDirectory.appendingPathComponent(key + ".json")
        guard let data = try? Data(contentsOf: url),
              let analysis = try? JSONDecoder.cleanMusic.decode(CleanMusicAnalysis.self, from: data) else {
            statistics.cacheMisses += 1
            scheduleStatisticsSave()
            return nil
        }
        guard analysis.lyricsHash == lyricsHash,
              analysis.configurationFingerprint == configuration.analysisFingerprint,
              analysis.classifierVersion == CleanMusicClassifier.classifierVersion,
              analysis.lexiconVersion == CleanMusicLexicon.version,
              [CleanMusicLyricsAligner.alignmentVersion, CleanMusicLyricsAligner.alignmentVersion + CleanMusicTranscriber.transcriptionVersion].contains(analysis.alignmentVersion),
              analysis.processingVersion == CleanMusicAudioRenderer.processingVersion else {
            try? FileManager.default.removeItem(at: url)
            statistics.cacheMisses += 1
            scheduleStatisticsSave()
            return nil
        }
        statistics.cacheHits += 1
        scheduleStatisticsSave()
        return analysis
    }

    func storeAnalysis(_ analysis: CleanMusicAnalysis, configuration: CleanMusicConfiguration) {
        let key = analysisKey(trackID: analysis.trackID, lyricsHash: analysis.lyricsHash, audioVersionID: analysis.audioVersionID, configuration: configuration)
        let url = analysisDirectory.appendingPathComponent(key + ".json")
        guard let data = try? JSONEncoder.sortedCleanMusic.encode(analysis) else { return }
        try? data.write(to: url, options: .atomic)
        statistics.detectedSegments += analysis.segments.count
        statistics.lastUpdated = Date()
        scheduleStatisticsSave()
    }

    func removeAnalyses(for configuration: CleanMusicConfiguration? = nil) {
        guard let files = try? FileManager.default.contentsOfDirectory(atPath: analysisDirectory.path) else { return }
        for file in files where file.hasSuffix(".json") {
            let url = analysisDirectory.appendingPathComponent(file)
            guard let configuration else {
                try? FileManager.default.removeItem(at: url)
                continue
            }
            guard let data = try? Data(contentsOf: url),
                  let analysis = try? JSONDecoder.cleanMusic.decode(CleanMusicAnalysis.self, from: data),
                  analysis.configurationFingerprint != configuration.analysisFingerprint else { continue }
            try? FileManager.default.removeItem(at: url)
        }
    }

    func outputURL(for analysis: CleanMusicAnalysis, configuration: CleanMusicConfiguration) -> URL {
        processedDirectory.appendingPathComponent(processedKey(for: analysis, configuration: configuration) + ".wav")
    }

    func processedAsset(
        for analysis: CleanMusicAnalysis,
        sourceURL: URL,
        configuration: CleanMusicConfiguration
    ) -> CleanMusicRenderedAsset? {
        let key = processedKey(for: analysis, configuration: configuration)
        guard var entry = processedEntries[key] else { return nil }
        guard entry.configurationFingerprint == configuration.processingFingerprint else { return nil }
        guard let fingerprint = sourceFingerprint(for: sourceURL), fingerprint == entry.sourceFingerprint else { return nil }
        let url = processedDirectory.appendingPathComponent(entry.fileName)
        guard FileManager.default.fileExists(atPath: url.path),
              let audioFile = try? AVAudioFile(forReading: url),
              audioFile.length > 0,
              abs(audioFile.length - AVAudioFramePosition(entry.frameCount)) <= 2 else {
            try? FileManager.default.removeItem(at: url)
            processedEntries.removeValue(forKey: key)
            saveManifest()
            return nil
        }
        entry.lastAccessedAt = Date()
        processedEntries[key] = entry
        saveManifest()
        statistics.cacheHits += 1
        scheduleStatisticsSave()
        return CleanMusicRenderedAsset(
            url: url,
            duration: entry.duration,
            frameCount: AVAudioFramePosition(entry.frameCount),
            methodsUsed: entry.methods
        )
    }

    func registerProcessedAsset(
        _ asset: CleanMusicRenderedAsset,
        analysis: CleanMusicAnalysis,
        sourceURL: URL,
        configuration: CleanMusicConfiguration
    ) {
        guard let fingerprint = sourceFingerprint(for: sourceURL) else { return }
        let key = processedKey(for: analysis, configuration: configuration)
        let bytes = (try? FileManager.default.attributesOfItem(atPath: asset.url.path)[.size] as? NSNumber)?.int64Value ?? 0
        processedEntries[key] = CleanMusicProcessedEntry(
            key: key,
            fileName: asset.url.lastPathComponent,
            sourceFingerprint: fingerprint,
            configurationFingerprint: configuration.processingFingerprint,
            analysisFingerprint: analysisFingerprint(analysis),
            methods: asset.methodsUsed,
            duration: asset.duration,
            frameCount: Int64(asset.frameCount),
            bytes: bytes,
            createdAt: Date(),
            lastAccessedAt: Date()
        )
        saveManifest()
        statistics.songsProcessed += 1
        statistics.censoredSegments += analysis.segments.count
        statistics.filteredSeconds += analysis.segments.reduce(0) { $0 + max(0, $1.endTime - $1.startTime) }
        for segment in analysis.segments {
            statistics.categoryCounts[segment.category, default: 0] += 1
            for method in asset.methodsUsed {
                statistics.methodCounts[method, default: 0] += 1
            }
        }
        statistics.lastUpdated = Date()
        scheduleStatisticsSave()
        pruneIfNeeded()
    }

    func streamURL(for song: Song, stream: Innertube.Stream) -> URL {
        let length = SongDownloader.resolvedContentLength(for: stream).map(String.init) ?? "unknown"
        let ext = SongDownloader.fileExtension(for: stream.mimeType)
        let safe = SongDownloaderCacheSafety.clean(song.videoId)
        return streamDirectory.appendingPathComponent("\(safe)-\(length).\(ext)")
    }

    func validCachedStream(for song: Song) async -> URL? {
        let safe = SongDownloaderCacheSafety.clean(song.videoId)
        guard let files = try? FileManager.default.contentsOfDirectory(atPath: streamDirectory.path) else { return nil }
        for file in files.sorted() where file.hasPrefix(safe + "-") {
            let url = streamDirectory.appendingPathComponent(file)
            if await validateCachedStream(url) { return url }
        }
        return nil
    }

    func validateCachedStream(_ url: URL, expectedBytes: Int64? = nil) async -> Bool {
        guard FileManager.default.fileExists(atPath: url.path) else { return false }
        if case .success = await DownloadValidator.validateAudioFile(at: url, expectedBytes: expectedBytes) { return true }
        try? FileManager.default.removeItem(at: url)
        return false
    }

    func statisticsSnapshot() -> CleanMusicStatistics { statistics }

    func noteProcessedSong() {
        statistics.songsProcessed += 1
        statistics.lastUpdated = Date()
        scheduleStatisticsSave()
    }

    func notePlayed(song: Song, analysis: CleanMusicAnalysis?, censored: Bool) {
        statistics.songsPlayedEnabled += 1
        if !censored,
           let analysis,
           analysis.lyricsAvailable,
           analysis.alignmentMethod != .unavailable,
           !analysis.hasCensorship {
            statistics.verifiedCleanPlayed += 1
        }
        statistics.lastUpdated = Date()
        scheduleStatisticsSave()
    }

    func noteFailure() {
        statistics.processingFailures += 1
        statistics.lastUpdated = Date()
        scheduleStatisticsSave()
    }

    func noteUnsupported() {
        statistics.unsupportedTracks += 1
        statistics.lastUpdated = Date()
        scheduleStatisticsSave()
    }

    func resetStatistics() {
        statistics = CleanMusicStatistics()
        try? FileManager.default.removeItem(at: statisticsURL)
    }

    func cacheMetrics() async -> FeatureCacheMetrics {
        let usage = FeatureCacheDirectory.usage(of: root)
        return FeatureCacheMetrics(id: cacheID, displayName: cacheDisplayName, diskBytes: usage.bytes, diskEntries: usage.entries)
    }

    func purgeCacheMemory() async {}

    func clearCache() async {
        try? FileManager.default.removeItem(at: root)
        for directory in [root, analysisDirectory, processedDirectory, streamDirectory] {
            try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        }
        processedEntries.removeAll()
        saveManifest()
    }

    func pruneCache() async {
        pruneIfNeeded()
    }

    private func sourceFingerprint(for url: URL) -> String? {
        let attributes = try? FileManager.default.attributesOfItem(atPath: url.path)
        let size = (attributes?[.size] as? NSNumber)?.int64Value ?? 0
        let modified = (attributes?[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0
        let key = "\(url.path)|\(size)|\(modified)"
        if let cached = sourceFingerprints[key] { return cached }
        guard let fingerprint = SingSHA256.hashFile(at: url) else { return nil }
        if sourceFingerprints.count > 200 { sourceFingerprints.removeAll(keepingCapacity: true) }
        sourceFingerprints[key] = fingerprint
        return fingerprint
    }

    private func analysisKey(trackID: String, lyricsHash: String, audioVersionID: String, configuration: CleanMusicConfiguration) -> String {
        let seed = [trackID, lyricsHash, audioVersionID, configuration.analysisFingerprint, String(CleanMusicClassifier.classifierVersion), String(CleanMusicLexicon.version)].joined(separator: "|")
        return SingSHA256.hash(Data(seed.utf8))
    }

    private func processedKey(for analysis: CleanMusicAnalysis, configuration: CleanMusicConfiguration) -> String {
        let seed = [
            analysis.trackID,
            analysis.audioVersionID,
            analysis.lyricsHash,
            analysisFingerprint(analysis),
            configuration.processingFingerprint,
            configuration.censorshipMethod.rawValue,
            String(CleanMusicAudioRenderer.processingVersion),
        ].joined(separator: "|")
        return SingSHA256.hash(Data(seed.utf8))
    }

    private func analysisFingerprint(_ analysis: CleanMusicAnalysis) -> String {
        guard let data = try? JSONEncoder.sortedCleanMusic.encode(analysis.segments) else { return analysis.lyricsHash }
        return SingSHA256.hash(data)
    }

    private func saveManifest() {
        guard let data = try? JSONEncoder.sortedCleanMusic.encode(processedEntries) else { return }
        try? data.write(to: manifestURL, options: .atomic)
    }

    private func scheduleStatisticsSave() {
        statisticsSaveTask?.cancel()
        let url = statisticsURL
        let snapshot = statistics
        statisticsSaveTask = Task {
            try? await Task.sleep(for: .milliseconds(500))
            guard !Task.isCancelled else { return }
            guard let data = try? JSONEncoder.sortedCleanMusic.encode(snapshot) else { return }
            try? data.write(to: url, options: .atomic)
        }
    }

    private func pruneIfNeeded() {
        FeatureCacheDirectory.prune(streamDirectory, maxBytes: Self.maxStreamBytes, maxAge: Self.streamMaxAge)
        let registeredFileNames = Set(processedEntries.values.map(\.fileName))
        if let files = try? FileManager.default.contentsOfDirectory(atPath: processedDirectory.path) {
            let staleTemporaryCutoff = Date().addingTimeInterval(-3_600)
            for file in files where file.hasSuffix(".caf") || file.hasSuffix(".m4a") || file.hasSuffix(".wav") {
                let url = processedDirectory.appendingPathComponent(file)
                if file.hasPrefix(".rendering-") {
                    let modified = (try? FileManager.default.attributesOfItem(atPath: url.path)[.modificationDate] as? Date) ?? .distantPast
                    if modified < staleTemporaryCutoff { try? FileManager.default.removeItem(at: url) }
                } else if !file.hasPrefix(".") && !registeredFileNames.contains(file) {
                    try? FileManager.default.removeItem(at: url)
                }
            }
        }
        let now = Date()
        var entries = processedEntries.values.sorted { $0.lastAccessedAt < $1.lastAccessedAt }
        var total = entries.reduce(Int64(0)) { $0 + $1.bytes }
        for entry in entries {
            let expired = now.timeIntervalSince(entry.lastAccessedAt) > Self.processedMaxAge
            guard expired || total > Self.maxProcessedBytes else { break }
            try? FileManager.default.removeItem(at: processedDirectory.appendingPathComponent(entry.fileName))
            processedEntries.removeValue(forKey: entry.key)
            total -= entry.bytes
        }
        saveManifest()
        // Analysis files are small but should never outlive their processed audio indefinitely.
        if let files = try? FileManager.default.contentsOfDirectory(at: analysisDirectory, includingPropertiesForKeys: [.contentModificationDateKey], options: [.skipsHiddenFiles]) {
            let cutoff = now.addingTimeInterval(-Self.processedMaxAge * 2)
            for file in files {
                let modified = (try? file.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? now
                if modified < cutoff { try? FileManager.default.removeItem(at: file) }
            }
        }
        entries = []
    }
}

private enum SongDownloaderCacheSafety {
    static func clean(_ text: String) -> String {
        let allowed = text.unicodeScalars.map { scalar -> Character in
            scalar.properties.isAlphabetic || CharacterSet.decimalDigits.contains(scalar) || scalar == "-" || scalar == "_" ? Character(scalar) : "_"
        }
        return String(allowed)
    }
}

extension JSONDecoder {
    static var cleanMusic: JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .secondsSince1970
        return decoder
    }
}
