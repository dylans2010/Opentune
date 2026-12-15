import NaturalLanguage
import OpenTuneCore
import Foundation

enum STNSegmentAnalyzer {
    static let version = 3

    static func analyze(lyrics: Lyrics?, audio: TrackAudioAnalysis?, song: Song,
                        translations: [String: String] = [:], language: String? = nil) -> [STNSongSegment] {
        let duration = audio?.durationSeconds ?? Double(song.durationMs) / 1000
        var candidates = [STNSongSegment]()
        var lines = [LyricLine]()
        if case let .synced(raw, _) = lyrics {
            lines = raw.filter {
                $0.startMs >= 0 && $0.endMs > $0.startMs && !$0.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            }.sorted { $0.startMs < $1.startMs }
        }
        let analyzer = STNLyricsAnalyzer(lines, translations: translations, language: language)
        var ranges: [Int: (Range<Int>, Bool, Int)] = [:]
        let repeats = Dictionary(grouping: lines, by: { FuzzyMatcher.normalize($0.text) })
        var section: STNSection?
        for index in lines.indices {
            guard !Task.isCancelled else { return [] }
            let line = lines[index]
            if line.text.hasPrefix("[") {
                section = [.bridge, .verse, .chorus, .hook].first { line.text.localizedCaseInsensitiveContains($0.rawValue) }
                continue
            }
            let onset = line.words?.first.flatMap { word in
                word.acousticallyMeasured != false && word.startMs >= line.startMs && word.startMs < line.endMs ? word.startMs : nil
            }
            let start = Double(onset ?? line.startMs) / 1000
            let limit = min(start + 30, duration > 0 ? duration : .infinity)
            var end = start
            var phrase: [String] = []
            var repeated = 0
            for next in lines[index...].prefix(12) {
                let finish = next.words?.last.flatMap { word in
                    word.acousticallyMeasured != false && word.endMs <= next.endMs && word.endMs > next.startMs ? word.endMs : nil
                }
                let nextEnd = Double(finish ?? next.endMs) / 1000
                if nextEnd > limit || nextEnd <= end || Double(next.startMs) / 1000 - end > 2.5 || next.text.hasPrefix("[") { break }
                end = nextEnd
                phrase.append(next.text)
                if (repeats[FuzzyMatcher.normalize(next.text)]?.count ?? 0) > 1 { repeated += 1 }
                if end - start >= 14 && next.text.last?.isPunctuation == true { break }
            }
            guard end - start >= 5, let first = phrase.first else { continue }

            let inferred: STNSection = repeated >= 2 ? .chorus : (repeated == 1 ? .hook : .verse)
            let boundary = index == 0 || lines[index - 1].text.last?.isPunctuation == true
                || line.startMs - lines[index - 1].endMs > 350
            let range = index..<(index + phrase.count)
            guard let semantics = analyzer.meaning(range, boundary: boundary, repeats: repeated, embed: false) else { continue }
            let subject = ["longing", "release", "growth", "loss", "love", "memory", "night", "ambition", "celebration"]
                .first(where: semantics.concepts.contains)
            let mood: STNMood? = switch subject {
            case "love": .romantic
            case "longing", "memory": .nostalgic
            case "loss": .melancholic
            case "night": .mysterious
            case "growth", "ambition": .confident
            case "celebration": .energetic
            default: semantics.progression < -0.35 ? .melancholic : nil
            }
            let emotion = semantics.impact
            let strength = 0.18 + 0.32 * emotion + (boundary ? 0.12 : 0)
                + min(0.18, Double(repeated) * 0.06) + min(0.12, (end - start) / 200)
            if let clip = make(start, end, section ?? inferred, audio, strength, first, mood, subject, emotion) {
                ranges[clip.id] = (range, boundary, repeated)
                candidates.append(clip)
            }
        }
        if let audio, duration.isFinite, duration > 5, !audio.waveform.isEmpty {
            let last = duration - audio.trailingSilence
            let step = max(2, duration / 150)
            for probe in stride(from: audio.leadingSilence, to: last - 5, by: step) {
                guard !Task.isCancelled else { return [] }
                let start = audio.nearestBeat(to: probe, within: 0.4) ?? probe
                let nextLine = lines.first { Double($0.endMs) / 1000 > start }
                let limit = min(last, start + 30, nextLine.map { Double($0.startMs) / 1000 } ?? last)
                guard limit - start >= 8 else { continue }
                let end = min(limit, audio.nearestBeat(to: limit - 0.35, within: 0.35) ?? limit)
                let before = audio.relativeEnergy(from: max(0, start - 3), to: start)
                let after = audio.relativeEnergy(from: start, to: start + 3) ?? 0
                let rise = max(0, after - (before ?? after))
                let kind: STNSection = rise > 0.32 ? .transition : (lines.isEmpty ? .passage : .instrumental)
                let quality = 0.22 + min(0.22, rise * 0.38) + (end - start) / 180
                if let clip = make(start, end, kind, audio, quality) { candidates.append(clip) }
            }
        }
        var result: [STNSongSegment] = []
        for var clip in candidates.sorted(by: { $0.score > $1.score }) {
            guard !result.contains(where: {
                min(clip.end, $0.end) - max(clip.start, $0.start) > 0.33 * min(clip.length, $0.length)
            }) else { continue }
            if clip.excerpt != nil, let (range, boundary, repeated) = ranges[clip.id] {
                clip.meaning = analyzer.meaning(range, boundary: boundary, repeats: repeated, embed: true)
            }
            result.append(clip)
            if result.count == 5 { break }
        }
        return result
    }

    private static func make(_ start: Double, _ end: Double, _ section: STNSection,
                             _ audio: TrackAudioAnalysis?, _ base: Double,
                             _ excerpt: String? = nil, _ mood: STNMood? = nil,
                             _ subject: String? = nil, _ emotion: Double = 0) -> STNSongSegment? {
        guard start >= 0, end > start, end - start <= 30.001 else { return nil }
        let wave = audio?.waveformSlice(from: start, to: end, buckets: 72) ?? []
        if !wave.isEmpty {
            let audible = wave.filter { $0 > TrackAudioAnalysis.silenceThreshold }
            guard audible.count >= 60, wave.prefix(4).max() ?? 0 > TrackAudioAnalysis.silenceThreshold,
                  wave.suffix(4).max() ?? 0 > TrackAudioAnalysis.silenceThreshold else { return nil }
        }
        let relative = audio?.relativeEnergy(from: start, to: end)
        let intensity = relative.map { min(1, $0 * 0.45 + (audio?.energy ?? 0) * 0.35) }
        let atmosphere: STNMood? = intensity.flatMap { energy in
            if energy > 0.7 || (audio?.tempoBPM ?? 0) > 140 { return .energetic }
            return energy < 0.45 ? .calm : nil
        }
        let confidence = wave.isEmpty ? 0.62 : (excerpt == nil ? 0.74 : 0.95)
        return STNSongSegment(start: start, end: end, section: section, mood: mood ?? atmosphere,
                              subject: subject, excerpt: excerpt, intensity: intensity ?? (emotion > 0 ? emotion : nil),
                              waveform: wave, score: base + (intensity ?? 0) * 0.2, confidence: confidence)
    }
}
