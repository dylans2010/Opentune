import Foundation

/// One song as a public page describes it. Nothing is inferred beyond what the page states.
package struct OpenShareWebTrack: Hashable, Sendable {
    package var title: String
    package var artists: [String]
    package var album: String?
    package var durationMs: Int64?
    package var isrc: String?
    package var url: URL?
    package var isExplicit: Bool?

    package init(
        title: String, artists: [String] = [], album: String? = nil, durationMs: Int64? = nil, isrc: String? = nil,
        url: URL? = nil, isExplicit: Bool? = nil
    ) {
        self.title = title
        self.artists = artists
        self.album = album
        self.durationMs = durationMs
        self.isrc = isrc
        self.url = url
        self.isExplicit = isExplicit
    }
}

/// What a share page publishes about a playlist or album: its Open Graph tags, its schema.org
/// JSON-LD and microdata, and the `music:song` links music services add for link previews.
package struct OpenShareWebPage: Hashable, Sendable {
    package var title: String?
    package var description: String?
    package var siteName: String?
    package var artworkURL: URL?
    package var tracks: [OpenShareWebTrack] = []
    package var songURLs: [URL] = []
    package var declaredTrackCount: Int?
    package var single: OpenShareWebTrack?
}

package enum OpenShareWebPageParser {
    package static func parse(_ html: String, baseURL: URL) -> OpenShareWebPage {
        var page = OpenShareWebPage()
        let meta = metaTags(html)
        func first(_ keys: String...) -> String? {
            for key in keys {
                if let value = meta.first(where: { $0.key == key })?.value, let clean = OpenShareProviderText.clean(value) { return clean }
            }
            return nil
        }
        page.title = first("og:title", "twitter:title") ?? documentTitle(html)
        page.description = first("og:description", "description", "twitter:description")
        page.siteName = first("og:site_name", "application-name")
        page.artworkURL = (first("og:image:secure_url", "og:image", "twitter:image")).flatMap { secureURL($0, base: baseURL) }
        page.songURLs = meta.filter { $0.key == "music:song" || $0.key == "music:song:url" }
            .compactMap { secureURL($0.value, base: baseURL) }
            .reduce(into: [URL]()) { list, url in if !list.contains(url) { list.append(url) } }
        page.declaredTrackCount = first("music:song_count").flatMap { Int($0) }

        for node in jsonLDNodes(html) {
            let (collection, tracks) = collectionTracks(node, base: baseURL)
            if !tracks.isEmpty, tracks.count >= page.tracks.count {
                page.tracks = tracks
                if let name = collection?["name"] as? String, let clean = OpenShareProviderText.clean(decode(name)) { page.title = clean }
                if let count = (collection?["numTracks"] as? NSNumber)?.intValue { page.declaredTrackCount = count }
                if page.artworkURL == nil, let image = imageURL(collection?["image"], base: baseURL) { page.artworkURL = image }
            } else if page.single == nil, isType(node, ["MusicRecording", "Song"]), let track = recording(node, base: baseURL) {
                page.single = track
            }
        }
        if page.tracks.isEmpty { page.tracks = microdataTracks(html, base: baseURL) }
        if page.single == nil, page.tracks.isEmpty, let title = page.title,
           let musician = first("music:musician_description", "music:creator") {
            page.single = OpenShareWebTrack(title: title, artists: [musician], url: baseURL)
        }
        return page
    }

    // MARK: - Meta tags

    package static func metaTags(_ html: String) -> [(key: String, value: String)] {
        var tags: [(String, String)] = []
        for tag in matches(#"<meta\b[^>]*>"#, in: html) {
            let attributes = self.attributes(tag)
            guard let key = (attributes["property"] ?? attributes["name"] ?? attributes["itemprop"])?.lowercased(),
                  let content = attributes["content"] else { continue }
            tags.append((key, decode(content)))
        }
        return tags
    }

    package static func attributes(_ tag: String) -> [String: String] {
        var result: [String: String] = [:]
        let pattern = #"([A-Za-z_:][-A-Za-z0-9_:.]*)\s*=\s*(?:"([^"]*)"|'([^']*)'|([^\s"'>]+))"#
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return result }
        let ns = tag as NSString
        for match in regex.matches(in: tag, range: NSRange(location: 0, length: ns.length)) {
            let name = ns.substring(with: match.range(at: 1)).lowercased()
            for group in 2...4 where match.range(at: group).location != NSNotFound {
                result[name] = ns.substring(with: match.range(at: group))
                break
            }
        }
        return result
    }

    static func documentTitle(_ html: String) -> String? {
        guard let raw = firstCapture(#"<title[^>]*>([\s\S]*?)</title>"#, in: html) else { return nil }
        return OpenShareProviderText.clean(decode(raw))
    }

    // MARK: - JSON-LD

    package static func jsonLDNodes(_ html: String) -> [[String: Any]] {
        var nodes: [[String: Any]] = []
        for block in captures(#"<script[^>]*type\s*=\s*["']application/ld\+json["'][^>]*>([\s\S]*?)</script>"#, in: html) {
            let text = block.trimmingCharacters(in: .whitespacesAndNewlines)
            guard let data = text.data(using: .utf8),
                  let object = try? JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed]) else { continue }
            flatten(object, into: &nodes)
        }
        return nodes
    }

    private static func flatten(_ object: Any, into nodes: inout [[String: Any]]) {
        if let array = object as? [Any] {
            for item in array { flatten(item, into: &nodes) }
        } else if let dictionary = object as? [String: Any] {
            if let graph = dictionary["@graph"] { flatten(graph, into: &nodes) }
            nodes.append(dictionary)
            if let main = dictionary["mainEntity"] { flatten(main, into: &nodes) }
        }
    }

    static func isType(_ node: [String: Any], _ names: Set<String>) -> Bool {
        let types: [String]
        if let single = node["@type"] as? String { types = [single] } else { types = node["@type"] as? [String] ?? [] }
        return types.contains { type in names.contains(type.components(separatedBy: "/").last ?? type) }
    }

    static func collectionTracks(_ node: [String: Any], base: URL) -> ([String: Any]?, [OpenShareWebTrack]) {
        guard isType(node, ["MusicPlaylist", "MusicAlbum", "ItemList", "Playlist", "MusicRelease", "CreativeWorkSeries"]) else { return (nil, []) }
        var entries: [Any] = []
        if let track = node["track"] {
            if let list = track as? [Any] { entries = list }
            else if let object = track as? [String: Any] { entries = (object["itemListElement"] as? [Any]) ?? [object] }
        }
        if entries.isEmpty, let items = node["itemListElement"] as? [Any] { entries = items }
        let collectionArtists = names(node["byArtist"])
        let collectionAlbum = isType(node, ["MusicAlbum", "MusicRelease"]) ? (node["name"] as? String).flatMap { OpenShareProviderText.clean(decode($0)) } : nil
        let tracks = entries.compactMap { entry -> OpenShareWebTrack? in
            guard var object = entry as? [String: Any] else { return nil }
            if let item = object["item"] as? [String: Any] { object = item }
            guard var track = recording(object, base: base) else { return nil }
            if track.artists.isEmpty { track.artists = collectionArtists }
            if track.album == nil { track.album = collectionAlbum }
            return track
        }
        return (node, tracks)
    }

    static func recording(_ node: [String: Any], base: URL) -> OpenShareWebTrack? {
        guard let rawName = node["name"] as? String, let title = OpenShareProviderText.clean(decode(rawName)) else { return nil }
        let artists = names(node["byArtist"]) + (node["byArtist"] == nil ? names(node["artist"]) : [])
        let album = names(node["inAlbum"]).first
        let duration = (node["duration"] as? String).flatMap(isoDurationMs)
        let isrc = (node["isrcCode"] as? String).flatMap { OpenShareProviderText.clean($0) }
        let url = (node["url"] as? String ?? node["@id"] as? String).flatMap { secureURL($0, base: base) }
        return OpenShareWebTrack(title: title, artists: artists, album: album, durationMs: duration, isrc: isrc, url: url)
    }

    static func names(_ value: Any?) -> [String] {
        switch value {
        case let text as String:
            return OpenShareProviderText.clean(decode(text)).map { [$0] } ?? []
        case let object as [String: Any]:
            return (object["name"] as? String).flatMap { OpenShareProviderText.clean(decode($0)) }.map { [$0] } ?? []
        case let list as [Any]:
            return list.flatMap { names($0) }
        default:
            return []
        }
    }

    static func imageURL(_ value: Any?, base: URL) -> URL? {
        switch value {
        case let text as String: return secureURL(text, base: base)
        case let object as [String: Any]: return (object["url"] as? String).flatMap { secureURL($0, base: base) }
        case let list as [Any]: return list.lazy.compactMap { imageURL($0, base: base) }.first
        default: return nil
        }
    }

    /// `PT3M25S`, `PT1H2M`, `P0DT0H3M5.5S` → milliseconds.
    package static func isoDurationMs(_ text: String) -> Int64? {
        let upper = text.uppercased()
        guard upper.hasPrefix("P") else { return nil }
        let timePart: Substring
        if let tIndex = upper.firstIndex(of: "T") {
            timePart = upper[upper.index(after: tIndex)...]
        } else {
            timePart = upper.dropFirst()
            guard !timePart.contains(where: { "DWY".contains($0) }) else { return nil }
        }
        var total = 0.0
        var number = ""
        for character in timePart {
            if character.isNumber || character == "." {
                number.append(character)
                continue
            }
            guard let value = Double(number) else { return nil }
            switch character {
            case "H": total += value * 3600
            case "M": total += value * 60
            case "S": total += value
            default: return nil
            }
            number = ""
        }
        guard number.isEmpty, total > 0, total < 6 * 3600 else { return nil }
        return Int64((total * 1000).rounded())
    }

    // MARK: - Microdata

    static func microdataTracks(_ html: String, base: URL) -> [OpenShareWebTrack] {
        let marker = "schema.org/MusicRecording"
        let chunks = html.components(separatedBy: marker)
        guard chunks.count > 1 else { return [] }
        return chunks.dropFirst().compactMap { chunk in
            let block = String(chunk.prefix(6_000))
            guard let title = itemprop("name", in: block) else { return nil }
            var artists: [String] = []
            if let artistRange = block.range(of: #"itemprop\s*=\s*["']byArtist["']"#, options: .regularExpression) {
                let rest = String(block[artistRange.upperBound...])
                if let name = itemprop("name", in: rest) { artists = [name] }
            }
            let duration = itemprop("duration", in: block).flatMap(isoDurationMs)
            return OpenShareWebTrack(title: title, artists: artists, durationMs: duration)
        }
    }

    private static func itemprop(_ name: String, in text: String) -> String? {
        guard let range = text.range(of: #"<[^>]*itemprop\s*=\s*["']\#(name)["'][^>]*>"#, options: .regularExpression) else { return nil }
        let tag = String(text[range])
        if let content = attributes(tag)["content"], let clean = OpenShareProviderText.clean(decode(content)) { return clean }
        let after = text[range.upperBound...]
        guard let end = after.firstIndex(of: "<") else { return nil }
        return OpenShareProviderText.clean(decode(String(after[..<end])))
    }

    // MARK: - Helpers

    package static func secureURL(_ text: String, base: URL) -> URL? {
        let trimmed = decode(text).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let url = URL(string: trimmed, relativeTo: base)?.absoluteURL,
              url.scheme?.lowercased() == "https", OpenShareLinkSyntax.hopProblem(url) == nil else { return nil }
        return url
    }

    package static func decode(_ text: String) -> String {
        SpotifyEmbedParser.decodeHTMLEntities(text)
    }

    static func matches(_ pattern: String, in text: String) -> [String] {
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else { return [] }
        let ns = text as NSString
        return regex.matches(in: text, range: NSRange(location: 0, length: ns.length)).map { ns.substring(with: $0.range) }
    }

    static func captures(_ pattern: String, in text: String) -> [String] {
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else { return [] }
        let ns = text as NSString
        return regex.matches(in: text, range: NSRange(location: 0, length: ns.length)).compactMap {
            $0.range(at: 1).location == NSNotFound ? nil : ns.substring(with: $0.range(at: 1))
        }
    }

    static func firstCapture(_ pattern: String, in text: String) -> String? {
        captures(pattern, in: text).first
    }

    /// Splits a link-preview title such as "Song – Artist" or "Song by Artist" only when the page
    /// itself names the artist that way; anything else is left as a title with no artist.
    package static func splitTitle(_ text: String, siteName: String?) -> (title: String, artist: String?) {
        var value = text
        if let siteName {
            for separator in [" | ", " - ", " – ", " — "] where value.hasSuffix(separator + siteName) {
                value = String(value.dropLast(separator.count + siteName.count))
            }
        }
        if let range = value.range(of: " by ", options: .backwards) {
            let title = value[..<range.lowerBound].trimmingCharacters(in: .whitespaces)
            let artist = value[range.upperBound...].trimmingCharacters(in: .whitespaces)
            if !title.isEmpty, !artist.isEmpty { return (title, artist) }
        }
        for separator in [" – ", " — ", " - "] {
            if let range = value.range(of: separator) {
                let left = value[..<range.lowerBound].trimmingCharacters(in: .whitespaces)
                let right = value[range.upperBound...].trimmingCharacters(in: .whitespaces)
                if !left.isEmpty, !right.isEmpty { return (left, right) }
            }
        }
        return (value.trimmingCharacters(in: .whitespaces), nil)
    }
}
