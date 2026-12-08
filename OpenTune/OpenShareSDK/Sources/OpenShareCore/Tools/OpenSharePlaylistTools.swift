import Foundation

/// Facts computed from a playlist's own tracks. Every figure is counted from the songs; fields the
/// source didn't provide (durations, release dates) are reported as coverage, never estimated.
public struct OpenSharePlaylistInsights: Hashable, Sendable {
    public struct ArtistShare: Hashable, Sendable, Identifiable {
        public var name: String
        public var count: Int
        public var id: String { name }
    }

    public struct DecadeShare: Hashable, Sendable, Identifiable {
        public var decade: Int
        public var count: Int
        public var id: Int { decade }
        public var label: String { "\(decade)s" }
    }

    public var trackCount: Int
    public var totalDurationMs: Int64
    public var tracksWithDuration: Int
    public var averageDurationMs: Int64?
    public var longest: OpenShareTrack?
    public var shortest: OpenShareTrack?
    public var uniqueArtists: Int
    public var topArtists: [ArtistShare]
    public var decades: [DecadeShare]
    public var tracksWithReleaseDate: Int
    public var explicitCount: Int
    public var isrcCount: Int
    public var versionCounts: [String: Int]
    public var duplicateGroups: Int

    public init(playlist: OpenSharePlaylist, topArtistLimit: Int = 8) {
        let tracks = playlist.tracks
        trackCount = tracks.count
        let timed = tracks.compactMap { track in track.durationMs.flatMap { $0 > 0 ? (track, $0) : nil } }
        tracksWithDuration = timed.count
        totalDurationMs = timed.reduce(0) { $0 + $1.1 }
        averageDurationMs = timed.isEmpty ? nil : totalDurationMs / Int64(timed.count)
        longest = timed.max { $0.1 < $1.1 }?.0
        shortest = timed.min { $0.1 < $1.1 }?.0

        var artistCounts: [String: (name: String, count: Int)] = [:]
        for track in tracks {
            for artist in track.artists {
                let key = artist.name.lowercased()
                artistCounts[key, default: (artist.name, 0)].count += 1
            }
        }
        uniqueArtists = artistCounts.count
        topArtists = artistCounts.values
            .sorted { $0.count != $1.count ? $0.count > $1.count : $0.name < $1.name }
            .prefix(topArtistLimit)
            .map { ArtistShare(name: $0.name, count: $0.count) }

        var decadeCounts: [Int: Int] = [:]
        var dated = 0
        for track in tracks {
            guard let year = Self.year(track.releaseDate ?? track.album?.releaseDate) else { continue }
            dated += 1
            decadeCounts[year / 10 * 10, default: 0] += 1
        }
        tracksWithReleaseDate = dated
        decades = decadeCounts.map { DecadeShare(decade: $0.key, count: $0.value) }.sorted { $0.decade < $1.decade }
        explicitCount = tracks.filter { $0.isExplicit == true || $0.recordingVersion?.contains(.explicit) == true }.count
        isrcCount = tracks.filter { !($0.isrc ?? "").isEmpty }.count

        var versions: [String: Int] = [:]
        for track in tracks {
            for name in (track.recordingVersion ?? OpenShareTrackTools.detectedVersions(track)).names where name != "explicit" && name != "clean" {
                versions[name, default: 0] += 1
            }
        }
        versionCounts = versions
        duplicateGroups = OpenShareDuplicateFinder.groups(in: tracks).count
    }

    static func year(_ text: String?) -> Int? {
        guard let text, text.count >= 4, let year = Int(text.prefix(4)), (1900...2100).contains(year) else { return nil }
        return year
    }
}

public enum OpenShareTrackTools {
    private static let markers: [(String, OpenShareRecordingVersion)] = [
        ("live", .live), ("remix", .remix), ("acoustic", .acoustic), ("instrumental", .instrumental), ("remaster", .remaster),
        ("radio edit", .radioEdit), ("extended", .extended), ("karaoke", .karaoke), ("sped up", .spedUp), ("slowed", .slowed),
        ("demo", .demo), ("cover", .cover),
    ]

    /// Versions named in the title's brackets or after a dash ("Song (Live)", "Song - Remastered 2011").
    public static func detectedVersions(_ track: OpenShareTrack) -> OpenShareRecordingVersion {
        let title = track.title.lowercased()
        var qualifier = ""
        for open in ["(", "[", " - "] {
            if let range = title.range(of: open) { qualifier += " " + title[range.upperBound...] }
        }
        guard !qualifier.isEmpty else { return [] }
        var versions: OpenShareRecordingVersion = []
        for (word, version) in markers where qualifier.contains(word) { versions.insert(version) }
        return versions
    }

    public static func versions(_ track: OpenShareTrack) -> OpenShareRecordingVersion {
        (track.recordingVersion ?? []).union(detectedVersions(track))
    }

    public static func renumbered(_ tracks: [OpenShareTrack]) -> [OpenShareTrack] {
        tracks.enumerated().map { index, track in
            var copy = track
            copy.position = index
            return copy
        }
    }

    public static func playlist(_ playlist: OpenSharePlaylist, title: String? = nil, tracks: [OpenShareTrack]) -> OpenSharePlaylist {
        var copy = playlist
        copy.id = UUID().uuidString
        if let title { copy.title = title }
        copy.tracks = renumbered(tracks)
        copy.modifiedAt = Date()
        return copy
    }
}

/// Songs that appear more than once in one playlist. Only `sameRecording` counts as a duplicate;
/// live, remix and other versions of the same song are separate recordings and stay.
public enum OpenShareDuplicateFinder {
    public struct Group: Hashable, Sendable, Identifiable {
        public var tracks: [OpenShareTrack]
        public var id: String { tracks.first?.id ?? UUID().uuidString }
        public var keep: OpenShareTrack { tracks[0] }
        public var extras: [OpenShareTrack] { Array(tracks.dropFirst()) }
    }

    public static func groups(in tracks: [OpenShareTrack]) -> [Group] {
        var buckets: [String: [OpenShareTrack]] = [:]
        var order: [String] = []
        for track in tracks {
            let key = OpenShareTrackIdentity.titleKey(for: track) + "|" + (track.artists.first?.name.lowercased() ?? "")
            if buckets[key] == nil { order.append(key) }
            buckets[key, default: []].append(track)
        }
        var result: [Group] = []
        for key in order {
            guard let bucket = buckets[key], bucket.count > 1 else { continue }
            var remaining = bucket
            while let first = remaining.first {
                remaining.removeFirst()
                let same = remaining.filter { OpenShareTrackIdentity.compare(first, $0).relation == .sameRecording }
                remaining.removeAll { candidate in same.contains { $0.id == candidate.id } }
                if !same.isEmpty { result.append(Group(tracks: [first] + same)) }
            }
        }
        return result
    }

    /// The playlist with every duplicate after its first appearance removed.
    public static func removingDuplicates(from tracks: [OpenShareTrack]) -> [OpenShareTrack] {
        let extras = Set(groups(in: tracks).flatMap { $0.extras.map(\.id) })
        return OpenShareTrackTools.renumbered(tracks.filter { !extras.contains($0.id) })
    }
}

/// A set of rules that keeps or drops songs. Rules apply only to what a track states: a song with
/// no duration is never dropped by a duration rule.
public struct OpenShareTrackFilter: Hashable, Sendable {
    public enum Explicitness: String, CaseIterable, Hashable, Sendable {
        case any, explicitOnly, cleanOnly
    }

    public var explicitness: Explicitness = .any
    public var excludedVersions: OpenShareRecordingVersion = []
    public var minimumDurationSeconds: Int?
    public var maximumDurationSeconds: Int?
    public var excludedArtists: Set<String> = []
    public var includedArtists: Set<String> = []
    public var titleContains: String = ""

    public init() {}

    public var isEmpty: Bool { self == OpenShareTrackFilter() }

    public func keeps(_ track: OpenShareTrack) -> Bool {
        let explicit = track.isExplicit == true || track.recordingVersion?.contains(.explicit) == true
        switch explicitness {
        case .any: break
        case .explicitOnly: if !explicit { return false }
        case .cleanOnly: if explicit { return false }
        }
        if !excludedVersions.isEmpty, !OpenShareTrackTools.versions(track).intersection(excludedVersions).isEmpty { return false }
        if let ms = track.durationMs, ms > 0 {
            if let minimum = minimumDurationSeconds, ms < Int64(minimum) * 1000 { return false }
            if let maximum = maximumDurationSeconds, ms > Int64(maximum) * 1000 { return false }
        }
        let names = Set(track.artists.map { $0.name.lowercased() })
        if !excludedArtists.isEmpty, !names.isDisjoint(with: excludedArtists.map { $0.lowercased() }) { return false }
        if !includedArtists.isEmpty, names.isDisjoint(with: includedArtists.map { $0.lowercased() }) { return false }
        let needle = titleContains.trimmingCharacters(in: .whitespaces)
        if !needle.isEmpty, !track.title.localizedCaseInsensitiveContains(needle) { return false }
        return true
    }

    public func apply(_ tracks: [OpenShareTrack]) -> (kept: [OpenShareTrack], removed: [OpenShareTrack]) {
        var kept: [OpenShareTrack] = []
        var removed: [OpenShareTrack] = []
        for track in tracks {
            if keeps(track) { kept.append(track) } else { removed.append(track) }
        }
        return (OpenShareTrackTools.renumbered(kept), removed)
    }
}

public enum OpenSharePlaylistOrder: String, CaseIterable, Hashable, Sendable, Identifiable {
    case original, title, artist, album, durationShortest, durationLongest, releaseNewest, releaseOldest, reversed, shuffled

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .original: return "Original Order"
        case .title: return "Title"
        case .artist: return "Artist"
        case .album: return "Album"
        case .durationShortest: return "Shortest First"
        case .durationLongest: return "Longest First"
        case .releaseNewest: return "Newest First"
        case .releaseOldest: return "Oldest First"
        case .reversed: return "Reversed"
        case .shuffled: return "Shuffled"
        }
    }

    public var symbol: String {
        switch self {
        case .original: return "list.number"
        case .title: return "textformat"
        case .artist: return "music.mic"
        case .album: return "square.stack"
        case .durationShortest, .durationLongest: return "timer"
        case .releaseNewest, .releaseOldest: return "calendar"
        case .reversed: return "arrow.up.arrow.down"
        case .shuffled: return "shuffle"
        }
    }

    /// Stable sorts: equal keys keep their original order, and songs missing the key go last.
    public func apply(_ tracks: [OpenShareTrack], seed: UInt64 = 0x5EED) -> [OpenShareTrack] {
        let indexed = Array(tracks.enumerated())
        func by<K: Comparable>(_ key: (OpenShareTrack) -> K?, descending: Bool = false) -> [OpenShareTrack] {
            indexed.sorted { lhs, rhs in
                switch (key(lhs.element), key(rhs.element)) {
                case let (l?, r?): return l == r ? lhs.offset < rhs.offset : (descending ? l > r : l < r)
                case (.some, nil): return true
                case (nil, .some): return false
                case (nil, nil): return lhs.offset < rhs.offset
                }
            }.map(\.element)
        }
        let sorted: [OpenShareTrack]
        switch self {
        case .original: sorted = tracks.sorted { $0.position < $1.position }
        case .title: sorted = by { $0.title.lowercased() }
        case .artist: sorted = by { $0.artists.first?.name.lowercased() }
        case .album: sorted = by { $0.album?.title.lowercased() }
        case .durationShortest: sorted = by { $0.durationMs }
        case .durationLongest: sorted = by({ $0.durationMs }, descending: true)
        case .releaseNewest: sorted = by({ $0.releaseDate ?? $0.album?.releaseDate }, descending: true)
        case .releaseOldest: sorted = by { $0.releaseDate ?? $0.album?.releaseDate }
        case .reversed: sorted = tracks.reversed()
        case .shuffled:
            var generator = SeededGenerator(seed: seed)
            sorted = tracks.shuffled(using: &generator)
        }
        return OpenShareTrackTools.renumbered(sorted)
    }
}

struct SeededGenerator: RandomNumberGenerator {
    private var state: UInt64
    init(seed: UInt64) { state = seed == 0 ? 0x9E37_79B9_7F4A_7C15 : seed }
    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}

public enum OpenSharePlaylistSplit: Hashable, Sendable {
    case everyCount(Int)
    case byArtist
    case byDecade
    case byDurationMinutes(Int)

    /// Parts in source order. Every song lands in exactly one part.
    public func apply(to playlist: OpenSharePlaylist) -> [OpenSharePlaylist] {
        let tracks = playlist.tracks
        var parts: [(String, [OpenShareTrack])] = []
        switch self {
        case let .everyCount(size):
            let size = max(1, size)
            for (index, start) in stride(from: 0, to: tracks.count, by: size).enumerated() {
                parts.append(("\(playlist.title) · Part \(index + 1)", Array(tracks[start..<min(start + size, tracks.count)])))
            }
        case .byArtist:
            parts = grouped(tracks) { $0.artists.first?.name ?? "Unknown Artist" }.map { ("\(playlist.title) · \($0.0)", $0.1) }
        case .byDecade:
            parts = grouped(tracks) { track in
                OpenSharePlaylistInsights.year(track.releaseDate ?? track.album?.releaseDate).map { "\($0 / 10 * 10)s" } ?? "Undated"
            }.map { ("\(playlist.title) · \($0.0)", $0.1) }
        case let .byDurationMinutes(minutes):
            let limit = Int64(max(1, minutes)) * 60_000
            var current: [OpenShareTrack] = []
            var elapsed: Int64 = 0
            for track in tracks {
                let length = track.durationMs ?? 0
                if !current.isEmpty, elapsed + length > limit {
                    parts.append(("\(playlist.title) · Part \(parts.count + 1)", current))
                    current = []
                    elapsed = 0
                }
                current.append(track)
                elapsed += length
            }
            if !current.isEmpty { parts.append(("\(playlist.title) · Part \(parts.count + 1)", current)) }
        }
        return parts.map { OpenShareTrackTools.playlist(playlist, title: $0.0, tracks: $0.1) }
    }

    private func grouped(_ tracks: [OpenShareTrack], key: (OpenShareTrack) -> String) -> [(String, [OpenShareTrack])] {
        var order: [String] = []
        var buckets: [String: [OpenShareTrack]] = [:]
        for track in tracks {
            let name = key(track)
            if buckets[name] == nil { order.append(name) }
            buckets[name, default: []].append(track)
        }
        return order.map { ($0, buckets[$0] ?? []) }
    }
}

/// Which songs two playlists share and which are only in one, by `sameRecording`.
public struct OpenSharePlaylistComparison: Hashable, Sendable {
    public var shared: [(left: OpenShareTrack, right: OpenShareTrack)] { sharedPairs.map { ($0.left, $0.right) } }
    public var onlyLeft: [OpenShareTrack]
    public var onlyRight: [OpenShareTrack]
    public var versionVariants: [Pair]
    var sharedPairs: [Pair]

    public struct Pair: Hashable, Sendable, Identifiable {
        public var left: OpenShareTrack
        public var right: OpenShareTrack
        public var id: String { left.id + "|" + right.id }
    }

    public var sharedCount: Int { sharedPairs.count }
    public var sharedTracks: [Pair] { sharedPairs }

    /// Shared songs as a share of the smaller playlist, 0…1.
    public var overlap: Double {
        let smaller = min(sharedPairs.count + onlyLeft.count, sharedPairs.count + onlyRight.count)
        return smaller == 0 ? 0 : Double(sharedPairs.count) / Double(smaller)
    }

    public init(left: [OpenShareTrack], right: [OpenShareTrack]) {
        var unmatchedRight = right
        var pairs: [Pair] = []
        var variants: [Pair] = []
        var onlyLeft: [OpenShareTrack] = []
        var keyed: [String: [Int]] = [:]
        for (index, track) in unmatchedRight.enumerated() { keyed[OpenShareTrackIdentity.titleKey(for: track), default: []].append(index) }
        var used = Set<Int>()
        for track in left {
            let candidates = (keyed[OpenShareTrackIdentity.titleKey(for: track)] ?? []).filter { !used.contains($0) }
            var matched: Int?
            var variant: Int?
            for index in candidates {
                switch OpenShareTrackIdentity.compare(track, unmatchedRight[index]).relation {
                case .sameRecording: matched = index
                case .versionVariant where variant == nil: variant = index
                default: break
                }
                if matched != nil { break }
            }
            if let matched {
                used.insert(matched)
                pairs.append(Pair(left: track, right: unmatchedRight[matched]))
            } else {
                if let variant { variants.append(Pair(left: track, right: unmatchedRight[variant])) }
                onlyLeft.append(track)
            }
        }
        unmatchedRight = unmatchedRight.enumerated().filter { !used.contains($0.offset) }.map(\.element)
        sharedPairs = pairs
        versionVariants = variants
        self.onlyLeft = onlyLeft
        onlyRight = unmatchedRight
    }

    public static func == (lhs: OpenSharePlaylistComparison, rhs: OpenSharePlaylistComparison) -> Bool {
        lhs.sharedPairs == rhs.sharedPairs && lhs.onlyLeft == rhs.onlyLeft && lhs.onlyRight == rhs.onlyRight
    }

    public func hash(into hasher: inout Hasher) {
        hasher.combine(sharedPairs)
        hasher.combine(onlyLeft)
        hasher.combine(onlyRight)
    }
}

/// Plain-text track lists: reading one pasted by the user, and writing one to share.
public enum OpenShareTracklist {
    public enum Style: String, CaseIterable, Hashable, Sendable, Identifiable {
        case numbered, artistDashTitle, titleByArtist, withDurations
        public var id: String { rawValue }
        public var title: String {
            switch self {
            case .numbered: return "Numbered"
            case .artistDashTitle: return "Artist – Title"
            case .titleByArtist: return "Title by Artist"
            case .withDurations: return "With Durations"
            }
        }
    }

    /// Reads a pasted list ("Artist - Title", numbered lists, bullets, trailing durations) with the
    /// SDK's plain-text reader. Lines whose dash order is ambiguous are reported in `warnings`.
    public static func read(_ text: String, title: String = "Pasted Tracklist") throws -> (playlist: OpenSharePlaylist, warnings: [String]) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw OpenShareError.malformedFile("there are no songs in the text.") }
        let decoded = try OpenShareSerialization.decode(Data(trimmed.utf8), filename: "Tracklist.txt")
        guard var playlist = decoded.documents.first?.playlist, !playlist.tracks.isEmpty else {
            throw OpenShareError.malformedFile("no song lines were found.")
        }
        if playlist.title.isEmpty || playlist.title == "Tracklist" { playlist.title = title }
        return (playlist, decoded.warnings)
    }

    public static func write(_ playlist: OpenSharePlaylist, style: Style, includeHeader: Bool = true) -> String {
        var lines: [String] = []
        if includeHeader {
            lines.append(playlist.title)
            lines.append("")
        }
        for (index, track) in playlist.tracks.enumerated() {
            let artist = track.artistText
            switch style {
            case .numbered:
                lines.append("\(index + 1). \(artist.isEmpty ? track.title : "\(artist) – \(track.title)")")
            case .artistDashTitle:
                lines.append(artist.isEmpty ? track.title : "\(artist) – \(track.title)")
            case .titleByArtist:
                lines.append(artist.isEmpty ? track.title : "\(track.title) by \(artist)")
            case .withDurations:
                let line = artist.isEmpty ? track.title : "\(artist) – \(track.title)"
                lines.append(track.durationMs.map { "\(line) (\(formatDuration($0)))" } ?? line)
            }
        }
        return lines.joined(separator: "\n")
    }

    public static func formatDuration(_ ms: Int64) -> String {
        let seconds = Int(ms / 1000)
        let hours = seconds / 3600
        let minutes = (seconds % 3600) / 60
        let rest = seconds % 60
        return hours > 0 ? String(format: "%d:%02d:%02d", hours, minutes, rest) : String(format: "%d:%02d", minutes, rest)
    }
}

/// What Open Share sees in a link, before anything is fetched.
public struct OpenShareLinkInspection: Hashable, Sendable {
    public var input: String
    public var detection: OpenShareLinkDetection
    public var service: OpenShareService?
    public var cleanedURL: URL?
    public var removedParameters: [String]

    public init(input: String, detection: OpenShareLinkDetection) {
        self.input = input
        self.detection = detection
        let text = input.trimmingCharacters(in: .whitespacesAndNewlines)
        let url = URL(string: text)
        service = url.flatMap { OpenShareLinkSyntax.normalizedHost($0) }.flatMap(OpenShareServiceCatalog.service(forHost:))
        if let url, url.scheme?.lowercased() == "https" {
            let cleaned = OpenSharePlaylistResolver.strippingTracking(url)
            cleanedURL = cleaned
            let before = Set(URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.map(\.name) ?? [])
            let after = Set(URLComponents(url: cleaned, resolvingAgainstBaseURL: false)?.queryItems?.map(\.name) ?? [])
            removedParameters = before.subtracting(after).sorted()
        } else {
            cleanedURL = nil
            removedParameters = []
        }
    }
}

public enum OpenShareLinkExtractor {
    /// Every https link in a block of text (a message, a note, a share sheet item), in order and
    /// without duplicates.
    public static func links(in text: String) -> [URL] {
        guard let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue) else { return [] }
        let ns = text as NSString
        var seen = Set<String>()
        return detector.matches(in: text, range: NSRange(location: 0, length: ns.length)).compactMap { match -> URL? in
            guard let url = match.url, url.scheme?.lowercased() == "https", seen.insert(url.absoluteString).inserted else { return nil }
            return url
        }
    }
}
