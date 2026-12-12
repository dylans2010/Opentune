import Foundation
import OpenTuneCore

struct CleanMusicLyricsMasker: Sendable {
    var configuration: CleanMusicConfiguration
    var classifier: CleanMusicClassifier

    init(configuration: CleanMusicConfiguration, classifier: CleanMusicClassifier = .shared) {
        self.configuration = configuration
        self.classifier = classifier
    }

    func mask(text: String, languageHint: String? = nil) -> String {
        guard configuration.enabled else { return text }
        let detections = classifier.classify(text: text, configuration: configuration, languageHint: languageHint)
        return mask(text: text, detections: detections)
    }

    /// The marker glyph — configured in Lyrics → Customization → Clean Music
    /// (the lightweight store writes these keys); legacy StyleKit keys are a
    /// fallback. Defaults to the bullet dot the app has always used.
    private var marker: String {
        let defaults = UserDefaults.standard
        if let raw = defaults.string(forKey: LyricCustomizationStore.censorAppearanceKey),
           let appearance = LyricCensorAppearance(rawValue: raw) {
            if appearance == .custom {
                let custom = defaults.string(forKey: LyricCustomizationStore.censorMarkerKey)
                if let custom, !custom.isEmpty { return String(custom.prefix(4)) }
            }
            return appearance.marker
        }
        let legacy = defaults.string(forKey: SKLyricsEngine.censorshipAppearanceKey)
            .flatMap(SKCensorshipAppearance.init(rawValue:)) ?? .bullets
        if legacy == .custom {
            let custom = defaults.string(forKey: SKLyricsEngine.censorshipMarkerKey)
            if let custom, !custom.isEmpty { return custom }
        }
        return legacy.marker
    }

    /// A filtered word always becomes one marker per character; nothing else in the line changes.
    func mask(text: String, detections: [CleanMusicDetection]) -> String {
        guard !detections.isEmpty else { return text }
        var result = text as NSString
        for detection in detections.sorted(by: { $0.range.location > $1.range.location }) {
            guard detection.range.location != NSNotFound,
                  detection.range.location >= 0,
                  NSMaxRange(detection.range) <= result.length else { continue }
            let original = result.substring(with: detection.range)
            let replacement = String(repeating: marker, count: max(1, original.count))
            result = result.replacingCharacters(in: detection.range, with: replacement) as NSString
        }
        return result as String
    }
}

struct CleanMusicLyricsProcessor: Sendable {
    var configuration: CleanMusicConfiguration
    var masker: CleanMusicLyricsMasker

    init(configuration: CleanMusicConfiguration) {
        self.configuration = configuration
        self.masker = CleanMusicLyricsMasker(configuration: configuration)
    }

    func process(_ lyrics: Lyrics?) -> Lyrics? {
        guard configuration.enabled, let lyrics else { return lyrics }
        switch lyrics {
        case let .plain(text, source):
            return .plain(masker.mask(text: text), source: source)
        case let .synced(lines, source):
            // Language is a song-level property: recognize it once for the document instead
            // of paying an NLLanguageRecognizer pass per line.
            let language = masker.classifier.language(for: lines.prefix(12).map(\.text).joined(separator: "\n"))
            let processed = lines.map { line in
                let detections = masker.classifier.classify(text: line.text, configuration: configuration, languageHint: language)
                let maskedLine = masker.mask(text: line.text, detections: detections)
                // Provider word boundaries do not always match classifier token boundaries, especially for
                // multi-word expressions. Drop karaoke words on detected lines rather than exposing part of
                // a filtered phrase verbatim; the masked line remains synchronized as a whole.
                let words = detections.isEmpty ? line.words : nil
                return LyricLine(startMs: line.startMs, endMs: line.endMs, text: maskedLine, words: words)
            }
            return .synced(processed, source: source)
        }
    }

    func processTranslatedLine(_ text: String) -> String {
        guard configuration.enabled, configuration.filterTranslatedLyrics else { return text }
        return masker.mask(text: text)
    }

    func processDJAnnouncement(_ text: String) -> String {
        guard configuration.enabled, configuration.filterDJAnnouncements else { return text }
        let detections = masker.classifier.classify(text: text, configuration: configuration)
        return masker.mask(text: text, detections: detections)
    }
}

struct CleanMusicLyricsAligner: Sendable {
    static let alignmentVersion = 4

    func segments(
        for lyrics: Lyrics,
        track: Song,
        configuration: CleanMusicConfiguration,
        audioVersionID: String,
        durationSeconds: Double
    ) -> (segments: [CleanMusicSegment], method: CleanMusicAlignmentMethod, language: String?, wordLevel: Bool) {
        guard case let .synced(lines, _) = lyrics, !lines.isEmpty else {
            return ([], .unavailable, nil, false)
        }
        let language = CleanMusicClassifier.shared.language(for: lines.prefix(12).map(\.text).joined(separator: "\n"))
        var segments: [CleanMusicSegment] = []
        var usedWordTiming = false
        var detectionCount = 0
        var outOfBoundsCount = 0
        let durationLimit = durationSeconds

        for line in lines {
            let detections = CleanMusicClassifier.shared.classify(text: line.text, configuration: configuration, languageHint: language)
            guard !detections.isEmpty else { continue }
            let lineStart = Double(line.startMs) / 1000
            let lineEnd = max(lineStart + 0.05, Double(line.endMs) / 1000)
            let words = line.words ?? []
            if !words.isEmpty { usedWordTiming = true }

            // The C++ core places every detection on the real word. Exact word timings win; without
            // them the line is split between its words by syllable count.
            let spans = CMCatalogEngine.shared.spans(
                lineText: line.text,
                words: words,
                lineStart: lineStart,
                lineEnd: lineEnd,
                detections: detections
            )
            for (index, detection) in detections.enumerated() {
                guard index < spans.count else { continue }
                let span = spans[index]
                let isEstimated = span.confidence < 0.9
                let spanDuration = max(0.06, span.end - span.start)
                // An estimate can be early or late by a fraction of a word. A small leading band
                // keeps the whole word muted instead of starting after it.
                let start = isEstimated ? max(0, span.start - min(0.18, spanDuration * 0.45)) : span.start
                let end = isEstimated ? span.end + 0.05 : max(start + 0.05, span.end)
                guard end > start else { continue }
                detectionCount += 1
                if start >= durationLimit || end <= 0 { outOfBoundsCount += 1 }
                segments.append(CleanMusicSegment(
                    trackID: track.videoId,
                    audioVersionID: audioVersionID,
                    startTime: start,
                    endTime: end,
                    detectedText: "",
                    category: detection.category,
                    classificationConfidence: detection.confidence,
                    alignmentConfidence: span.confidence,
                    processingMethod: configuration.censorshipMethod,
                    boundaryPadding: span.padding
                ))
            }
        }

        let valid = mergeAndValidate(segments, durationLimit: durationLimit)
        // A single stray timestamp slightly past the duration must not void the track; but
        // when a third or more of the detections land outside the audio, the lyric timings
        // almost certainly describe a different recording and fall back is the safe answer.
        if detectionCount >= 3 && outOfBoundsCount * 3 >= detectionCount {
            return ([], .unavailable, language, usedWordTiming)
        }
        if valid.isEmpty {
            return ([], lines.contains { $0.words?.isEmpty == false } ? .wordTimestamps : .lineTimestamps, language, usedWordTiming)
        }
        return (valid, usedWordTiming ? .wordTimestamps : .lineTimestamps, language, usedWordTiming)
    }

    /// Combines exact word timings with any detection the provider text found but transcription missed.
    /// A provider segment is kept only when no exact segment already covers that moment.
    func combinedSegments(primary: [CleanMusicSegment], secondary: [CleanMusicSegment], tolerance: Double = 0.35) -> [CleanMusicSegment] {
        guard !secondary.isEmpty else { return primary }
        var result = primary
        for segment in secondary {
            let start = segment.paddedStart
            let end = segment.paddedEnd
            let covered = primary.contains { existing in
                existing.paddedStart - tolerance <= end && start <= existing.paddedEnd + tolerance
            }
            if !covered { result.append(segment) }
        }
        return result.sorted { $0.startTime < $1.startTime }
    }

    private func mergeAndValidate(_ input: [CleanMusicSegment], durationLimit: Double) -> [CleanMusicSegment] {
        let sorted = input
            .filter { $0.endTime > $0.startTime && $0.startTime >= 0 && $0.startTime < durationLimit }
            .sorted { $0.startTime < $1.startTime }
        var merged: [CleanMusicSegment] = []
        for segment in sorted {
            var segment = segment
            segment.endTime = min(segment.endTime, durationLimit)
            if var last = merged.last,
               segment.paddedStart <= last.paddedEnd + 0.02,
               last.category == segment.category,
               last.processingMethod == segment.processingMethod {
                last.endTime = max(last.endTime, segment.endTime)
                last.detectedText += " " + segment.detectedText
                last.classificationConfidence = max(last.classificationConfidence, segment.classificationConfidence)
                last.alignmentConfidence = min(last.alignmentConfidence, segment.alignmentConfidence)
                merged[merged.count - 1] = last
            } else {
                merged.append(segment)
            }
        }
        return merged
    }
}
