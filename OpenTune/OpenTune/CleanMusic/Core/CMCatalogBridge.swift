import Foundation
import OpenTuneCore

/// One placed silence window, in seconds.
struct CMCatalogSpan: Sendable, Equatable {
    var start: Double
    var end: Double
    var confidence: Double
    var padding: Double
}

/// Measured facts about the loaded catalog (mirrors `CMCatalogStats`).
struct CMCatalogSummary: Sendable, Equatable {
    var totalEntries: Int
    var compiledEntries: Int
    var runtimeEntries: Int
    var languageCount: Int
    var stringBytes: Int
    var indexBytes: Int
    var longestPhrase: Int
    var compiledLoaded: Bool
    var loadMilliseconds: Double
    var compiledVersion: String
}

/// Swift side of the C++ core (`CM_RUN_CATALOG`).
///
/// The C++ side owns the word index and the word placement. Swift owns the policy: which
/// categories are on, the sensitivity thresholds and what the UI shows. The catalog is built
/// once per configuration and reused for every line and every song.
final class CMCatalogEngine: @unchecked Sendable {
    static let shared = CMCatalogEngine()

    private let lock = NSLock()
    private var catalog: OpaquePointer?
    private var fingerprint = ""
    private var summary = CMCatalogSummary(
        totalEntries: 0, compiledEntries: 0, runtimeEntries: 0, languageCount: 0,
        stringBytes: 0, indexBytes: 0, longestPhrase: 0, compiledLoaded: false,
        loadMilliseconds: 0, compiledVersion: ""
    )

    private static let categoryIndexes: [CleanMusicCategory: Int32] = {
        var map: [CleanMusicCategory: Int32] = [:]
        for (index, category) in CleanMusicCategory.allCases.enumerated() {
            map[category] = Int32(index)
        }
        return map
    }()

    /// Path of the compiled catalog resource (built by tools/cm_catalog).
    private static var compiledCatalogPath: String? {
        Bundle.main.path(forResource: "cmcatalog", ofType: "cmcat")
    }

    /// Stable identity of the compiled catalog build; participates in the rebuild key.
    private static var compiledCatalogVersion: String {
        guard let url = Bundle.main.url(forResource: "cmcatalog", withExtension: "json"),
              let data = try? Data(contentsOf: url),
              let manifest = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let sha = manifest["sha256"] as? String
        else { return "missing" }
        return String(sha.prefix(16))
    }

    /// Facts about the catalog currently in use (diagnostics).
    var catalogSummary: CMCatalogSummary {
        lock.lock()
        defer { lock.unlock() }
        return summary
    }

    /// Ensures the catalog is built for this configuration (diagnostics warm-up; also the
    /// first-frame guarantee: building happens before the first classification call needs it).
    @discardableResult
    func prepare(configuration: CleanMusicConfiguration) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return buildCatalogIfNeeded(for: configuration) != nil
    }

    /// Every filtered word of one lyric line.
    func detections(in text: String, language: String, configuration: CleanMusicConfiguration) -> [CleanMusicDetection] {
        // The built catalog is immutable, but a configuration change can swap the pointer
        // under us — the lock is held for the whole call so a rebuild can never free a
        // catalog a caller is using. The C++ calls themselves are ~1 µs.
        lock.lock()
        defer { lock.unlock() }
        guard let catalog = buildCatalogIfNeeded(for: configuration) else { return [] }

        let units = Array(text.utf16)
        guard !units.isEmpty else { return [] }

        func run(_ output: inout UnsafeMutableBufferPointer<CMDetection>) -> Int {
            units.withUnsafeBufferPointer { buffer in
                guard let base = buffer.baseAddress else { return 0 }
                return language.withCString { tag in
                    CM_RUN_CATALOG(catalog, base, buffer.count, tag, output.baseAddress, output.count)
                }
            }
        }

        var raw = [CMDetection](repeating: CMDetection(), count: 64)
        var written = raw.withUnsafeMutableBufferPointer(run)
        if written > raw.count {
            raw = [CMDetection](repeating: CMDetection(), count: written)
            written = raw.withUnsafeMutableBufferPointer(run)
        }

        let ns = text as NSString
        var detections: [CleanMusicDetection] = []
        detections.reserveCapacity(min(written, raw.count))
        for index in 0..<min(written, raw.count) {
            let item = raw[index]
            let categoryIndex = Int(item.category)
            guard categoryIndex >= 0, categoryIndex < CleanMusicCategory.allCases.count else { continue }
            let range = NSRange(location: Int(item.location), length: Int(item.length))
            guard range.location >= 0, NSMaxRange(range) <= ns.length else { continue }
            let tokenStart = Int(item.tokenLocation)
            let tokenLength = Int(item.tokenLength)
            detections.append(CleanMusicDetection(
                range: range,
                tokenRange: tokenStart..<(tokenStart + max(0, tokenLength)),
                text: ns.substring(with: range),
                category: CleanMusicCategory.allCases[categoryIndex],
                confidence: item.confidence,
                source: item.source == 1 ? "blocked" : "lexicon"
            ))
        }
        return detections
    }

    /// The silence window of each detection on one lyric line.
    func spans(
        lineText: String,
        words: [LyricWord],
        lineStart: Double,
        lineEnd: Double,
        detections: [CleanMusicDetection]
    ) -> [CMCatalogSpan] {
        guard !detections.isEmpty else { return [] }

        let wordBuffer = words.reduce(into: [UInt16]()) { buffer, word in
            buffer.append(contentsOf: Array(word.text.utf16))
        }
        var offsets: [UInt32] = []
        var lengths: [UInt32] = []
        var starts: [Double] = []
        var ends: [Double] = []
        offsets.reserveCapacity(words.count)
        lengths.reserveCapacity(words.count)
        starts.reserveCapacity(words.count)
        ends.reserveCapacity(words.count)
        var cursor = 0
        for word in words {
            offsets.append(UInt32(cursor))
            let count = word.text.utf16.count
            lengths.append(UInt32(count))
            cursor += count
            starts.append(Double(word.startMs) / 1000)
            ends.append(Double(word.endMs) / 1000)
        }
        let locations = detections.map { Int32($0.range.location) }
        let detectionLengths = detections.map { Int32($0.range.length) }

        let lineUnits = Array(lineText.utf16)
        // CM_RUN_CATALOG_SPANS returns exactly detectionCount spans — one call suffices.
        var raw = [CMSpan](repeating: CMSpan(), count: detections.count)
        let written = lineUnits.withUnsafeBufferPointer { lineBuffer -> Int in
            guard let lineBase = lineBuffer.baseAddress else { return 0 }
            return locations.withUnsafeBufferPointer { locationsBuffer in
                detectionLengths.withUnsafeBufferPointer { lengthsBuffer in
                    starts.withUnsafeBufferPointer { startsBuffer in
                        ends.withUnsafeBufferPointer { endsBuffer in
                            offsets.withUnsafeBufferPointer { offsetsBuffer in
                                lengths.withUnsafeBufferPointer { wordLengthsBuffer in
                                    wordBuffer.withUnsafeBufferPointer { wordBufferPointer in
                                        raw.withUnsafeMutableBufferPointer { output in
                                            CM_RUN_CATALOG_SPANS(
                                                lineBase, lineBuffer.count,
                                                startsBuffer.baseAddress, endsBuffer.baseAddress,
                                                offsetsBuffer.baseAddress, wordLengthsBuffer.baseAddress,
                                                wordBufferPointer.baseAddress, wordBuffer.count,
                                                lineStart, lineEnd,
                                                locationsBuffer.baseAddress, lengthsBuffer.baseAddress,
                                                detections.count,
                                                output.baseAddress, output.count
                                            )
                                        }
                                    }
                                }
                            }
                        }
                    }
                }
            }
        }
        return raw.prefix(written).map {
            CMCatalogSpan(start: $0.start, end: $0.end, confidence: $0.confidence, padding: $0.padding)
        }
    }

    private func buildCatalogIfNeeded(for configuration: CleanMusicConfiguration) -> OpaquePointer? {
        let compiledVersion = Self.compiledCatalogVersion
        let key = [
            configuration.analysisFingerprint,
            String(CleanMusicLexicon.version),
            String(CleanMusicClassifier.classifierVersion),
            compiledVersion,
        ].joined(separator: "|")
        if let catalog, fingerprint == key { return catalog }
        if let catalog { CMCatalogDestroy(catalog) }
        guard let built = CMCatalogCreate() else { return nil }

        CMCatalogSetMultilingual(built, configuration.multilingualFiltering ? 1 : 0)

        var compiledLoaded = false
        if let path = Self.compiledCatalogPath {
            compiledLoaded = CMCatalogLoadCompiled(built, path) == 0
        }
        if !compiledLoaded {
            // Fallback: the curated lexicon still works when the compiled resource is absent.
            for entry in CleanMusicLexicon.entries {
                guard let category = Self.categoryIndexes[entry.category] else { continue }
                let language = entry.languages.contains("en") ? "" : (entry.languages.first ?? "")
                language.withCString { tag in
                    entry.phrase.withCString { phrase in
                        CMCatalogAddEntry(built, phrase, category, entry.severity, tag)
                    }
                }
            }
        }
        for rule in configuration.blockedRules {
            rule.text.withCString { text in
                CMCatalogAddRule(built, text, 1, rule.caseSensitive ? 1 : 0, rule.exactWords ? 1 : 0, rule.phraseMatching ? 1 : 0)
            }
        }
        for rule in configuration.allowedRules {
            rule.text.withCString { text in
                CMCatalogAddRule(built, text, 0, rule.caseSensitive ? 1 : 0, rule.exactWords ? 1 : 0, rule.phraseMatching ? 1 : 0)
            }
        }
        CMCatalogBuild(built)
        catalog = built
        fingerprint = key

        let raw = CMCatalogGetStats(built)
        summary = CMCatalogSummary(
            totalEntries: Int(raw.totalEntries),
            compiledEntries: Int(raw.compiledEntries),
            runtimeEntries: Int(raw.runtimeEntries),
            languageCount: Int(raw.languageCount),
            stringBytes: Int(raw.stringBytes),
            indexBytes: Int(raw.indexBytes),
            longestPhrase: Int(raw.longestPhrase),
            compiledLoaded: raw.compiledLoaded != 0,
            loadMilliseconds: raw.loadMilliseconds,
            compiledVersion: compiledLoaded ? compiledVersion : ""
        )
        return built
    }
}
