import Foundation
#if canImport(FoundationModels)
import FoundationModels
#endif

public struct DJPlannedSegment: Codable, Sendable, Equatable, Identifiable {
    public var id: UUID
    public var userText: String
    public var songs: [Song]

    public init(id: UUID = UUID(), userText: String, songs: [Song]) {
        self.id = id
        self.userText = userText
        self.songs = songs
    }
}

public struct DJSegmentPlanContext: Sendable {
    public var modeTitle: String
    public var personalityTitle: String
    public var language: String
    public var customInstructions: String
    public var facts: [String]
    public var memory: MusicMemorySnapshot?
    public var segmentCount: Int
    public var minSongs: Int
    public var maxSongs: Int
    public var isOpening: Bool
    public var commentaryLength: DJCommentaryLength
    public var commentaryFrequency: DJCommentaryFrequency

    public init(
        modeTitle: String = "For You",
        personalityTitle: String = "Natural",
        language: String = "en-US",
        customInstructions: String = "",
        facts: [String] = [],
        memory: MusicMemorySnapshot? = nil,
        segmentCount: Int = 10,
        minSongs: Int = DJSegmentPlanner.minSongs,
        maxSongs: Int = DJSegmentPlanner.maxSongs,
        isOpening: Bool = true,
        commentaryLength: DJCommentaryLength = .standard,
        commentaryFrequency: DJCommentaryFrequency = .balanced
    ) {
        self.modeTitle = modeTitle
        self.personalityTitle = personalityTitle
        self.language = language
        self.customInstructions = customInstructions
        self.facts = facts
        self.memory = memory
        self.segmentCount = max(1, segmentCount)
        self.minSongs = max(1, minSongs)
        self.maxSongs = max(self.minSongs, maxSongs)
        self.isOpening = isOpening
        self.commentaryLength = commentaryLength
        self.commentaryFrequency = commentaryFrequency
    }
}

public enum DJSegmentPlanner {
    public static let minSongs = 5
    public static let maxSongs = 10
    public static let targetSongs = 7
    public static let maxUserTextLength = 320

    public static let deliveryTags = [
        "[excited]", "[happy]", "[calm]", "[confident]", "[relaxed]", "[playful]", "[warm]",
    ]

    public static var isModelAvailable: Bool { DJModelPlanner.isModelAvailable }

    public static func listenerFacts(memory: MusicMemorySnapshot, now: Date = Date()) -> [String] {
        guard memory.isEnabled else { return [] }
        var facts: [String] = []
        if let artist = memory.topArtists(limit: 1).first {
            facts.append("The listener's most played artist is \(artist)")
        }
        let genres = memory.topGenres(limit: 3)
        if !genres.isEmpty {
            facts.append("The listener's top genres are \(genres.joined(separator: ", "))")
        }
        let repeated = memory.tracks.values
            .filter { $0.repeats > 0 || $0.lateNightPlays > 2 }
            .sorted { $0.repeats > $1.repeats }
            .prefix(3)
            .map { "\($0.song.title) by \($0.song.artist)" }
        if !repeated.isEmpty {
            facts.append("Songs the listener has had on repeat: \(repeated.joined(separator: "; "))")
        }
        let forgotten = memory.tracks.values
            .filter { $0.plays >= 2 && now.timeIntervalSince($0.lastPlayedAt) > DJEngine.unheardAfter }
            .sorted { $0.lastPlayedAt < $1.lastPlayedAt }
            .prefix(3)
        for track in forgotten {
            let days = Int(now.timeIntervalSince(track.lastPlayedAt) / 86_400)
            facts.append("The listener has not heard \(track.song.title) by \(track.song.artist) in \(days) days")
        }
        let liked = memory.tracks.values.filter { $0.isLiked }.count
        if liked > 0 {
            facts.append("The listener has \(liked) liked songs on record")
        }
        return facts
    }

    public static func plan(candidates: [Song], context: DJSegmentPlanContext) async -> [DJPlannedSegment] {
        let usable = deduplicated(candidates)
        guard !usable.isEmpty else { return [] }
        if let segments = await modelSegments(candidates: usable, context: context), !segments.isEmpty {
            let unused = usable.filter { song in !segments.contains { $0.songs.contains(song) } }
            return segments + fallback(candidates: unused, context: adjusted(context, opening: false))
        }
        return fallback(candidates: usable, context: context)
    }

    public static func fallback(candidates: [Song], context: DJSegmentPlanContext) -> [DJPlannedSegment] {
        let usable = deduplicated(candidates)
        guard !usable.isEmpty else { return [] }
        let sizes = segmentSizes(total: usable.count, desired: context.segmentCount,
                                 min: context.minSongs, max: context.maxSongs)
        var segments: [DJPlannedSegment] = []
        var offset = 0
        for (index, size) in sizes.enumerated() {
            let songs = Array(usable[offset..<min(usable.count, offset + size)])
            offset += size
            guard !songs.isEmpty else { continue }
            let opening = context.isOpening && index == 0
            segments.append(DJPlannedSegment(
                userText: fallbackIntro(for: songs, isOpening: opening, context: context, memory: context.memory),
                songs: songs
            ))
        }
        return segments
    }

    static func segmentSizes(total: Int, desired: Int, min: Int, max: Int) -> [Int] {
        guard total > 0 else { return [] }
        if total <= max { return [total] }
        var count = Int(ceil(Double(total) / Double(targetSongs)))
        count = Swift.max(count, Int(ceil(Double(total) / Double(max))))
        if desired > 0 {
            count = Swift.max(1, Swift.min(count, Swift.max(desired, Int(ceil(Double(total) / Double(max))))))
        }
        while count > 1 && total / count < min { count -= 1 }
        let base = total / count
        var sizes = Array(repeating: base, count: count)
        for index in 0..<(total % count) { sizes[index] += 1 }
        return sizes
    }

    private static func deduplicated(_ songs: [Song]) -> [Song] {
        var seen = Set<String>()
        return songs.filter { !$0.videoId.isEmpty && seen.insert($0.videoId).inserted }
    }

    private static func adjusted(_ context: DJSegmentPlanContext, opening: Bool) -> DJSegmentPlanContext {
        var copy = context
        copy.isOpening = opening
        copy.segmentCount = max(1, context.segmentCount / 3)
        return copy
    }

    // MARK: - Model generation

    private static func modelSegments(
        candidates: [Song], context: DJSegmentPlanContext
    ) async -> [DJPlannedSegment]? {
        #if canImport(FoundationModels)
        guard await BackgroundWorkCoordinator.shared.shouldAllowHeavyBackgroundAI() else { return nil }
        if #available(iOS 26.0, macOS 26.0, *) {
            guard case .available = SystemLanguageModel.default.availability else { return nil }
            let prompt = modelPrompt(candidates: candidates, context: context)
            let raw = await BackgroundWorkCoordinator.shared.run(
                lane: .intelligence, priority: context.isOpening ? .userRequested : .upcomingPlayback
            ) {
                let instructions = """
                You are the voice of Listenify DJ, a personal DJ inside a music app. \
                Group the numbered candidate songs into listener segments and write what the DJ says before each one. \
                Respond with ONLY a JSON array of objects: [{"userText": "...", "songs": [integers]}]
                Rules:
                - Produce exactly \(context.segmentCount) segments. Each "songs" list holds \(context.minSongs) to \(context.maxSongs) distinct numbers from CANDIDATES (1-based). Use each number at most once.
                - Group songs that feel intentional together: a genre run, an artist run, on-repeat favorites, unheard-in-a-while picks, or brand new discoveries.
                - "userText" is spoken aloud before that segment plays: \(speechLengthGuidance(for: context.commentaryLength)). Reference the listener's habits only from LISTENER FACTS. You may name a song's title or artist only when it belongs to that segment's own picks, usually the first.
                - Get straight to the point: the first words after the delivery tag must already name what is coming. No scene-setting, no rhetorical questions, no recapping earlier segments, no hype or filler.
                - Start each "userText" with exactly one delivery tag in square brackets chosen from: \(deliveryTags.joined(separator: " "))
                - Vary the angle between segments: favorites, repeats, unheard picks, new finds, mood or genre runs.
                \(context.isOpening ? "- Segment 1 opens the session: greet the listener briefly, then set up the first picks." : "- Segment 1 is not an opening: do not greet.")
                \(speechFrequencyNote(for: context.commentaryFrequency))
                - Write "userText" in \(context.language). Personality: \(context.personalityTitle).
                - JSON only. No markdown, no commentary, no trailing text.
                """
                do {
                    let session = LanguageModelSession(instructions: instructions)
                    let response = try await session.respond(to: prompt)
                    return Optional(response.content)
                } catch {
                    return nil
                }
            }
            guard let raw else { return nil }
            return segments(fromRaw: raw, candidates: candidates, context: context)
        }
        #endif
        return nil
    }

    /// What the Commentary "length" setting asks the model to write.
    static func speechLengthGuidance(for length: DJCommentaryLength) -> String {
        switch length {
        case .brief:
            return "exactly one short sentence of at most about 12 words that names what plays next"
        case .standard:
            return "1-2 short sentences that name what is coming and why"
        case .detailed:
            return "up to 3 sentences; you may add one concrete reason grounded in LISTENER FACTS"
        case .adaptive:
            return "1-2 short sentences; go longer only when the segment changes direction"
        }
    }

    /// What the Commentary "frequency" setting tells the model about pace.
    static func speechFrequencyNote(for frequency: DJCommentaryFrequency) -> String {
        switch frequency {
        case .minimal:
            return "- The listener hears commentary rarely — make this one line count."
        case .frequent:
            return "- The listener hears commentary often — keep every line quick and distinct from the last."
        default:
            return ""
        }
    }

    static func modelPrompt(candidates: [Song], context: DJSegmentPlanContext) -> String {
        var lines: [String] = ["MODE: \(context.modeTitle)"]
        if !context.facts.isEmpty {
            lines.append("LISTENER FACTS:")
            lines += context.facts.prefix(8).map { "- \($0)" }
        }
        let notes = context.customInstructions.trimmingCharacters(in: .whitespacesAndNewlines)
        lines.append("CUSTOM NOTES: \(notes.isEmpty ? "none" : notes)")
        lines.append("CANDIDATES:")
        for (index, song) in candidates.enumerated() {
            lines.append("\(index + 1). \(candidateDescription(song, memory: context.memory))")
        }
        lines.append("SEGMENTS: \(context.segmentCount) · SONGS PER SEGMENT: \(context.minSongs)-\(context.maxSongs)")
        lines.append("JSON:")
        return lines.joined(separator: "\n")
    }

    static func candidateDescription(_ song: Song, memory: MusicMemorySnapshot? = nil, now: Date = Date()) -> String {
        var parts = ["\"\(song.title)\" — \(song.artist)"]
        var detail: [String] = []
        if let genre = song.genre, !genre.isEmpty { detail.append(genre) }
        if let memory, let track = memory.tracks[song.videoId] {
            if track.plays == 0 {
                detail.append("new to the listener")
            } else {
                detail.append("plays: \(track.plays)")
                if track.repeats > 0 { detail.append("on repeat") }
                let days = now.timeIntervalSince(track.lastPlayedAt) / 86_400
                if days > DJEngine.unheardAfter / 86_400 { detail.append("unheard \(Int(days))d") }
            }
        } else if memory != nil {
            detail.append("new to the listener")
        }
        if !detail.isEmpty { parts.append("(\(detail.joined(separator: "; ")))") }
        return parts.joined(separator: " ")
    }

    // MARK: - Parsing & normalization

    public static func segments(
        fromRaw raw: String, candidates: [Song], context: DJSegmentPlanContext
    ) -> [DJPlannedSegment] {
        guard let json = extractJSONArray(from: raw),
              let entries = try? JSONDecoder().decode([RawSegment].self, from: json) else { return [] }
        var used = Set<String>()
        var rawGroups: [[Song]] = []
        var texts: [String] = []
        for entry in entries {
            var group: [Song] = []
            for index in entry.songIndexes {
                guard index >= 1, index <= candidates.count else { continue }
                let song = candidates[index - 1]
                guard used.insert(song.videoId).inserted, !group.contains(song) else { continue }
                group.append(song)
            }
            rawGroups.append(group)
            texts.append(entry.userText)
        }
        let groups = normalize(groups: rawGroups, context: context)
        var segments: [DJPlannedSegment] = []
        var groupIndex = 0
        for group in groups {
            var text = ""
            while groupIndex < texts.count {
                text = sanitizedSpeech(texts[groupIndex])
                groupIndex += 1
                if !text.isEmpty { break }
            }
            if text.isEmpty {
                text = fallbackIntro(for: group, isOpening: context.isOpening && segments.isEmpty, context: context, memory: context.memory)
            }
            segments.append(DJPlannedSegment(userText: text, songs: group))
        }
        return segments
    }

    static func normalize(groups input: [[Song]], context: DJSegmentPlanContext) -> [[Song]] {
        let groups = input.map { group -> [Song] in
            var seen = Set<String>()
            return group.filter { seen.insert($0.videoId).inserted }
        }.filter { !$0.isEmpty }
        guard !groups.isEmpty else { return [] }
        if groups.count > 1, groups.allSatisfy({ $0.count >= context.minSongs && $0.count <= context.maxSongs }) {
            return groups
        }
        let flat = groups.flatMap { $0 }
        let sizes = segmentSizes(total: flat.count, desired: context.segmentCount,
                                 min: context.minSongs, max: context.maxSongs)
        var result: [[Song]] = []
        var offset = 0
        for size in sizes {
            result.append(Array(flat[offset..<min(flat.count, offset + size)]))
            offset += size
        }
        return result.filter { !$0.isEmpty }
    }

    static func extractJSONArray(from raw: String) -> Data? {
        guard let start = raw.firstIndex(of: "["),
              let end = raw.lastIndex(of: "]"), end > start else { return nil }
        return String(raw[start...end]).data(using: .utf8)
    }

    private struct RawSegment: Decodable {
        var userText: String
        var songIndexes: [Int]

        enum CodingKeys: String, CodingKey {
            case userText, songs, songIndexes, song_indexes, indices, picks
        }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            userText = (try? c.decode(String.self, forKey: .userText)) ?? ""
            for key in [CodingKeys.songs, .songIndexes, .song_indexes, .indices, .picks] {
                if let ints = try? c.decode([Int].self, forKey: key) {
                    songIndexes = ints
                    return
                }
                if let strings = try? c.decode([String].self, forKey: key) {
                    songIndexes = strings.compactMap { Int($0.trimmingCharacters(in: .whitespaces)) }
                    return
                }
            }
            songIndexes = []
        }
    }

    // MARK: - Speech text helpers

    public static func sanitizedSpeech(_ text: String) -> String {
        var trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        while trimmed.hasPrefix("\"") && trimmed.hasSuffix("\""), trimmed.count > 2 {
            trimmed = String(trimmed.dropFirst().dropLast()).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        if !hasDeliveryTag(trimmed) {
            trimmed = "[calm] " + trimmed
        }
        if trimmed.count > maxUserTextLength {
            trimmed = String(trimmed.prefix(maxUserTextLength - 1)) + "…"
        }
        return trimmed
    }

    public static func hasDeliveryTag(_ text: String) -> Bool {
        text.trimmingCharacters(in: .whitespaces).hasPrefix("[")
    }

    public static func plain(_ text: String) -> String {
        var result = text
        while let open = result.range(of: "["), let close = result.range(of: "]", range: open.lowerBound..<result.endIndex) {
            result.removeSubrange(open.lowerBound..<close.upperBound)
        }
        for tag in ["whisper", "excited", "happy", "calm", "confident", "relaxed", "playful", "warm", "sad", "laughing", "break"] {
            result = result.replacingOccurrences(of: "<\(tag)>", with: " ")
            result = result.replacingOccurrences(of: "</\(tag)>", with: " ")
        }
        return result
            .components(separatedBy: .whitespacesAndNewlines)
            .filter { !$0.isEmpty }
            .joined(separator: " ")
    }

    // MARK: - Deterministic intros

    static func fallbackIntro(for songs: [Song], isOpening: Bool, context: DJSegmentPlanContext, memory: MusicMemorySnapshot? = nil, now: Date = Date()) -> String {
        guard let first = songs.first else { return "[calm] Here is what is coming up next." }
        if isOpening {
            return "[happy] Let's get into it — here's \(first.title) by \(first.artist), and a set I picked just for you."
        }
        if context.commentaryLength == .brief {
            return "[calm] Up next: \(first.title) by \(first.artist)."
        }
        var genreCounts: [String: Int] = [:]
        for song in songs {
            if let genre = song.genre?.trimmingCharacters(in: .whitespaces), !genre.isEmpty {
                genreCounts[genre, default: 0] += 1
            }
        }
        if let (genre, count) = genreCounts.max(by: { $0.value < $1.value }), count >= max(2, songs.count / 2) {
            return "[calm] Here's some \(genre) for you — starting with \(first.artist)'s \"\(first.title)\"."
        }
        if let memory {
            let unheard = songs.filter { song in
                guard let track = memory.tracks[song.videoId] else { return false }
                return track.plays > 0 && now.timeIntervalSince(track.lastPlayedAt) > DJEngine.unheardAfter
            }
            if unheard.count >= max(2, songs.count / 2) {
                return "[warm] Digging back into songs you haven't heard in a while — starting with \"\(first.title)\"."
            }
            let repeated = songs.filter { (memory.tracks[$0.videoId]?.repeats ?? 0) > 0 }
            if repeated.count >= max(2, songs.count / 2) {
                return "[happy] You've had these on repeat lately — let's run it back starting with \"\(first.title)\"."
            }
            let fresh = songs.filter { memory.tracks[$0.videoId] == nil || (memory.tracks[$0.videoId]?.plays ?? 0) == 0 }
            if fresh.count >= max(2, (songs.count * 2) / 3) {
                return "[excited] Some fresh picks I found for you — starting with \(first.title) by \(first.artist)."
            }
        }
        return "[calm] Up next, \(songs.count) tracks I think you'll like — starting with \"\(first.title)\" by \(first.artist)."
    }
}
