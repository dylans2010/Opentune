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
        return mask(text: text, detections: detections, style: configuration.maskingStyle)
    }

    func mask(text: String, detections: [CleanMusicDetection], style: CleanMusicMaskingStyle) -> String {
        guard !detections.isEmpty else { return text }
        var result = text as NSString
        for detection in detections.sorted(by: { $0.range.location > $1.range.location }) {
            guard detection.range.location != NSNotFound,
                  detection.range.location >= 0,
                  NSMaxRange(detection.range) <= result.length else { continue }
            let original = result.substring(with: detection.range)
            let replacement: String
            switch style {
            case .asterisks:
                replacement = String(repeating: "*", count: max(1, original.count))
            case .dots:
                replacement = String(repeating: "•", count: max(1, original.count))
            case .marker:
                replacement = String(localized: "[Censored]")
            case .hidden:
                replacement = ""
            }
            result = result.replacingCharacters(in: detection.range, with: replacement) as NSString
        }
        if style == .hidden {
            return result.replacingOccurrences(of: "  ", with: " ")
                .replacingOccurrences(of: " \n", with: "\n")
                .trimmingCharacters(in: .whitespaces)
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
            let processed = lines.map { line in
                let detections = masker.classifier.classify(text: line.text, configuration: configuration)
                let maskedLine = masker.mask(text: line.text, detections: detections, style: configuration.maskingStyle)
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
        return masker.mask(text: text, detections: detections, style: .hidden)
    }
}

struct CleanMusicLyricsAligner: Sendable {
    static let alignmentVersion = 3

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
        let durationLimit = durationSeconds
        var hasOutOfBoundsDetection = false

        for line in lines {
            let detections = CleanMusicClassifier.shared.classify(text: line.text, configuration: configuration, languageHint: language)
            guard !detections.isEmpty else { continue }
            let lineStart = Double(line.startMs) / 1000
            let lineEnd = max(lineStart + 0.05, Double(line.endMs) / 1000)
            if let words = line.words, !words.isEmpty {
                usedWordTiming = true
                let tokenToWord = mapLineTokensToWords(line.text, words: words)
                for detection in detections {
                    let tokenIndexes = detection.tokenRange
                    guard tokenIndexes.lowerBound >= 0, tokenIndexes.upperBound <= tokenToWord.count else {
                        segments.append(CleanMusicSegment(
                            trackID: track.videoId,
                            audioVersionID: audioVersionID,
                            startTime: lineStart,
                            endTime: lineEnd,
                            detectedText: "",
                            category: detection.category,
                            classificationConfidence: detection.confidence,
                            alignmentConfidence: 0.46,
                            processingMethod: configuration.censorshipMethod,
                            boundaryPadding: 0.12
                        ))
                        continue
                    }
                    let mappedWordIndexes = tokenIndexes.map { tokenToWord[$0] }
                    guard mappedWordIndexes.allSatisfy({ $0 != nil }) else {
                        segments.append(CleanMusicSegment(
                            trackID: track.videoId,
                            audioVersionID: audioVersionID,
                            startTime: lineStart,
                            endTime: lineEnd,
                            detectedText: "",
                            category: detection.category,
                            classificationConfidence: detection.confidence,
                            alignmentConfidence: 0.46,
                            processingMethod: configuration.censorshipMethod,
                            boundaryPadding: 0.12
                        ))
                        continue
                    }
                    let wordIndexes = Array(Set(mappedWordIndexes.compactMap { $0 })).sorted()
                    guard let firstIndex = wordIndexes.first, let lastIndex = wordIndexes.last,
                          words.indices.contains(firstIndex), words.indices.contains(lastIndex) else {
                        segments.append(CleanMusicSegment(
                            trackID: track.videoId,
                            audioVersionID: audioVersionID,
                            startTime: lineStart,
                            endTime: lineEnd,
                            detectedText: "",
                            category: detection.category,
                            classificationConfidence: detection.confidence,
                            alignmentConfidence: 0.46,
                            processingMethod: configuration.censorshipMethod,
                            boundaryPadding: 0.12
                        ))
                        continue
                    }
                    let first = words[firstIndex]
                    let last = words[lastIndex]
                    let start = Double(first.startMs) / 1000
                    let end = max(start + 0.05, Double(last.endMs) / 1000)
                    guard end > start else { continue }
                    segments.append(CleanMusicSegment(
                        trackID: track.videoId,
                        audioVersionID: audioVersionID,
                        startTime: start,
                        endTime: end,
                        detectedText: "",
                        category: detection.category,
                        classificationConfidence: detection.confidence,
                        alignmentConfidence: wordIndexes.count == (lastIndex - firstIndex + 1) ? 0.9 : 0.72,
                        processingMethod: configuration.censorshipMethod,
                        boundaryPadding: 0.06
                    ))
                }
            } else {
                for detection in detections {
                    segments.append(CleanMusicSegment(
                        trackID: track.videoId,
                        audioVersionID: audioVersionID,
                        startTime: lineStart,
                        endTime: lineEnd,
                        detectedText: "",
                        category: detection.category,
                        classificationConfidence: detection.confidence,
                        alignmentConfidence: 0.46,
                        processingMethod: configuration.censorshipMethod,
                        boundaryPadding: 0.12
                    ))
                }
            }
        }

        for segment in segments where segment.startTime >= durationLimit || segment.endTime <= 0 {
            hasOutOfBoundsDetection = true
        }
        let valid = mergeAndValidate(segments, durationLimit: durationLimit)
        if hasOutOfBoundsDetection {
            return ([], .unavailable, language, usedWordTiming)
        }
        if valid.isEmpty {
            return ([], lines.contains { $0.words?.isEmpty == false } ? .wordTimestamps : .lineTimestamps, language, usedWordTiming)
        }
        return (valid, usedWordTiming ? .wordTimestamps : .lineTimestamps, language, usedWordTiming)
    }


    private func mapLineTokensToWords(_ text: String, words: [LyricWord]) -> [Int?] {
        guard let regex = try? NSRegularExpression(pattern: #"[\p{L}\p{N}]+(?:['’][\p{L}\p{N}]+)?"#) else { return [] }
        func tokens(in string: String) -> [(range: NSRange, value: String)] {
            let ns = string as NSString
            return regex.matches(in: string, range: NSRange(location: 0, length: ns.length)).map {
                (range: $0.range, value: normalizedToken(ns.substring(with: $0.range)))
            }
        }
        func normalizedToken(_ string: String) -> String {
            string.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: Locale(identifier: "en_US_POSIX")).lowercased()
        }

        let lineTokens = tokens(in: text)
        var result = Array<Int?>(repeating: nil, count: lineTokens.count)
        var cursor = 0
        for (wordIndex, word) in words.enumerated() {
            for token in tokens(in: word.text) {
                guard cursor < lineTokens.count else { return result }
                var match: Int?
                let searchLimit = min(lineTokens.count, cursor + 8)
                for index in cursor..<searchLimit where lineTokens[index].value == token.value {
                    match = index
                    break
                }
                if let match {
                    result[match] = wordIndex
                    cursor = match + 1
                }
            }
        }
        return result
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
               segment.paddedStart <= last.paddedEnd + 0.08,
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

private extension Int64 {
    var millisecondsToSeconds: Double { Double(self) / 1000 }
}
