import Foundation

/// A music service Open Share knows by name. Knowing a service only adds a name, a brand colour
/// and its link hosts; every service is read the same honest way, from what its public share page
/// publishes (`OpenShareWebPlaylistProvider`), unless it has a dedicated provider.
public struct OpenShareService: Hashable, Sendable, Identifiable {
    public var id: OpenShareProviderID
    public var name: String
    public var hosts: [String]
    public var shortLinkHosts: [String]
    public var example: String
    public var brandHex: UInt32
    public var symbol: String
    public var region: String?

    public init(
        id: OpenShareProviderID, name: String, hosts: [String], shortLinkHosts: [String] = [], example: String,
        brandHex: UInt32, symbol: String = "music.note.list", region: String? = nil
    ) {
        self.id = id
        self.name = name
        self.hosts = hosts
        self.shortLinkHosts = shortLinkHosts
        self.example = example
        self.brandHex = brandHex
        self.symbol = symbol
        self.region = region
    }

    public var allHosts: [String] { hosts + shortLinkHosts }

    public func owns(host: String) -> Bool {
        let host = host.lowercased()
        return allHosts.contains { host == $0 || host.hasSuffix("." + $0) }
    }

    public func isShortLink(host: String) -> Bool {
        let host = host.lowercased()
        return shortLinkHosts.contains { host == $0 || host.hasSuffix("." + $0) }
    }
}

public extension OpenShareProviderID {
    static let deezer = OpenShareProviderID("deezer")
    static let youTube = OpenShareProviderID("youTube")
    static let youTubeMusic = OpenShareProviderID("youTubeMusic")
    static let tidal = OpenShareProviderID("tidal")
    static let soundCloud = OpenShareProviderID("soundCloud")
    static let amazonMusic = OpenShareProviderID("amazonMusic")
    static let web = OpenShareProviderID("web")
}

public enum OpenShareServiceCatalog {
    public static let services: [OpenShareService] = [
        OpenShareService(id: .spotify, name: "Spotify", hosts: ["open.spotify.com", "play.spotify.com"], shortLinkHosts: ["spotify.link", "spoti.fi"],
                         example: "https://open.spotify.com/playlist/…", brandHex: 0x1DB954, symbol: "dot.radiowaves.left.and.right"),
        OpenShareService(id: .appleMusic, name: "Apple Music", hosts: ["music.apple.com", "itunes.apple.com"],
                         example: "https://music.apple.com/us/playlist/…", brandHex: 0xFA243C, symbol: "music.note"),
        OpenShareService(id: .deezer, name: "Deezer", hosts: ["deezer.com", "www.deezer.com"], shortLinkHosts: ["deezer.page.link", "link.deezer.com", "dzr.page.link"],
                         example: "https://www.deezer.com/playlist/…", brandHex: 0xA238FF, symbol: "waveform"),
        OpenShareService(id: .youTubeMusic, name: "YouTube Music", hosts: ["music.youtube.com"],
                         example: "https://music.youtube.com/playlist?list=…", brandHex: 0xFF0000, symbol: "play.circle.fill"),
        OpenShareService(id: .youTube, name: "YouTube", hosts: ["youtube.com", "www.youtube.com", "m.youtube.com"], shortLinkHosts: ["youtu.be"],
                         example: "https://www.youtube.com/playlist?list=…", brandHex: 0xFF0033, symbol: "play.rectangle.fill"),
        OpenShareService(id: .tidal, name: "TIDAL", hosts: ["tidal.com", "listen.tidal.com"], shortLinkHosts: ["tidal.link"],
                         example: "https://tidal.com/browse/playlist/…", brandHex: 0x000000, symbol: "water.waves"),
        OpenShareService(id: .soundCloud, name: "SoundCloud", hosts: ["soundcloud.com", "m.soundcloud.com"], shortLinkHosts: ["on.soundcloud.com"],
                         example: "https://soundcloud.com/user/sets/…", brandHex: 0xFF5500, symbol: "cloud.fill"),
        OpenShareService(id: .amazonMusic, name: "Amazon Music", hosts: ["music.amazon.com", "music.amazon.co.uk", "music.amazon.de", "music.amazon.fr", "music.amazon.co.jp", "music.amazon.ca", "music.amazon.com.au", "music.amazon.in", "music.amazon.it", "music.amazon.es", "music.amazon.com.br", "music.amazon.com.mx"],
                         shortLinkHosts: ["amzn.to"], example: "https://music.amazon.com/playlists/…", brandHex: 0x25D1DA, symbol: "music.quarternote.3"),
        OpenShareService(id: OpenShareProviderID("pandora"), name: "Pandora", hosts: ["pandora.com", "www.pandora.com"], shortLinkHosts: ["pandora.app.link"],
                         example: "https://www.pandora.com/playlist/…", brandHex: 0x3668FF, symbol: "dot.radiowaves.up.forward", region: "US"),
        OpenShareService(id: OpenShareProviderID("bandcamp"), name: "Bandcamp", hosts: ["bandcamp.com"],
                         example: "https://artist.bandcamp.com/album/…", brandHex: 0x1DA0C3, symbol: "opticaldisc"),
        OpenShareService(id: OpenShareProviderID("audiomack"), name: "Audiomack", hosts: ["audiomack.com"],
                         example: "https://audiomack.com/user/playlist/…", brandHex: 0xFFA200, symbol: "headphones"),
        OpenShareService(id: OpenShareProviderID("anghami"), name: "Anghami", hosts: ["anghami.com", "play.anghami.com"], shortLinkHosts: ["open.anghami.com"],
                         example: "https://play.anghami.com/playlist/…", brandHex: 0x8D00F2, symbol: "music.mic", region: "MENA"),
        OpenShareService(id: OpenShareProviderID("qobuz"), name: "Qobuz", hosts: ["qobuz.com", "www.qobuz.com", "open.qobuz.com", "play.qobuz.com"],
                         example: "https://open.qobuz.com/playlist/…", brandHex: 0x0070EF, symbol: "hifispeaker.fill"),
        OpenShareService(id: OpenShareProviderID("napster"), name: "Napster", hosts: ["napster.com", "web.napster.com", "play.napster.com"],
                         example: "https://web.napster.com/playlist/…", brandHex: 0x2259FF, symbol: "headphones.circle"),
        OpenShareService(id: OpenShareProviderID("boomplay"), name: "Boomplay", hosts: ["boomplay.com", "www.boomplay.com"], shortLinkHosts: ["boomplay.page.link"],
                         example: "https://www.boomplay.com/playlists/…", brandHex: 0x2BC5B4, symbol: "speaker.wave.3.fill", region: "Africa"),
        OpenShareService(id: OpenShareProviderID("jioSaavn"), name: "JioSaavn", hosts: ["jiosaavn.com", "www.jiosaavn.com"],
                         example: "https://www.jiosaavn.com/featured/…", brandHex: 0x2BC5B4, symbol: "music.note.house", region: "India"),
        OpenShareService(id: OpenShareProviderID("gaana"), name: "Gaana", hosts: ["gaana.com"],
                         example: "https://gaana.com/playlist/…", brandHex: 0xE72C30, symbol: "music.note.tv", region: "India"),
        OpenShareService(id: OpenShareProviderID("wynk"), name: "Wynk Music", hosts: ["wynk.in"],
                         example: "https://wynk.in/music/playlist/…", brandHex: 0xE21E26, symbol: "music.note", region: "India"),
        OpenShareService(id: OpenShareProviderID("yandexMusic"), name: "Yandex Music", hosts: ["music.yandex.ru", "music.yandex.com", "music.yandex.kz", "music.yandex.by"],
                         example: "https://music.yandex.com/users/…/playlists/…", brandHex: 0xFFCC00, symbol: "music.note.list"),
        OpenShareService(id: OpenShareProviderID("vkMusic"), name: "VK Music", hosts: ["vk.com", "m.vk.com", "music.vk.com"],
                         example: "https://vk.com/music/playlist/…", brandHex: 0x0077FF, symbol: "music.note.list"),
        OpenShareService(id: OpenShareProviderID("zvuk"), name: "Zvuk", hosts: ["zvuk.com"],
                         example: "https://zvuk.com/playlist/…", brandHex: 0x6BE4FF, symbol: "waveform.path"),
        OpenShareService(id: OpenShareProviderID("netEase"), name: "NetEase Cloud Music", hosts: ["music.163.com", "y.music.163.com"], shortLinkHosts: ["163cn.tv"],
                         example: "https://music.163.com/playlist?id=…", brandHex: 0xE60026, symbol: "cloud", region: "China"),
        OpenShareService(id: OpenShareProviderID("qqMusic"), name: "QQ Music", hosts: ["y.qq.com", "i.y.qq.com", "c.y.qq.com"],
                         example: "https://y.qq.com/n/ryqq/playlist/…", brandHex: 0x31C27C, symbol: "music.note", region: "China"),
        OpenShareService(id: OpenShareProviderID("kugou"), name: "Kugou", hosts: ["kugou.com", "www.kugou.com", "m.kugou.com"],
                         example: "https://www.kugou.com/songlist/…", brandHex: 0x2CA2F9, symbol: "music.note", region: "China"),
        OpenShareService(id: OpenShareProviderID("kkbox"), name: "KKBOX", hosts: ["kkbox.com", "www.kkbox.com", "play.kkbox.com"], shortLinkHosts: ["kkbox.fm"],
                         example: "https://www.kkbox.com/tw/en/playlist/…", brandHex: 0x09CEF6, symbol: "music.note.list", region: "Asia"),
        OpenShareService(id: OpenShareProviderID("melon"), name: "Melon", hosts: ["melon.com", "www.melon.com", "m2.melon.com"],
                         example: "https://www.melon.com/mymusic/playlist/…", brandHex: 0x00CD3C, symbol: "leaf.fill", region: "Korea"),
        OpenShareService(id: OpenShareProviderID("bugs"), name: "Bugs!", hosts: ["music.bugs.co.kr", "bugs.co.kr"],
                         example: "https://music.bugs.co.kr/musicpd/albumview/…", brandHex: 0xFF3B30, symbol: "ladybug.fill", region: "Korea"),
        OpenShareService(id: OpenShareProviderID("genie"), name: "Genie", hosts: ["genie.co.kr", "www.genie.co.kr"],
                         example: "https://www.genie.co.kr/playlist/…", brandHex: 0x00A2FF, symbol: "wand.and.stars", region: "Korea"),
        OpenShareService(id: OpenShareProviderID("flo"), name: "FLO", hosts: ["music-flo.com", "www.music-flo.com"],
                         example: "https://www.music-flo.com/detail/channel/…", brandHex: 0x3F3FFF, symbol: "drop.fill", region: "Korea"),
        OpenShareService(id: OpenShareProviderID("lineMusic"), name: "LINE MUSIC", hosts: ["music.line.me"],
                         example: "https://music.line.me/webapp/playlist/…", brandHex: 0x06C755, symbol: "message.fill", region: "Japan"),
        OpenShareService(id: OpenShareProviderID("awa"), name: "AWA", hosts: ["s.awa.fm", "mf.awa.fm", "awa.fm"],
                         example: "https://s.awa.fm/playlist/…", brandHex: 0x111111, symbol: "music.note", region: "Japan"),
        OpenShareService(id: OpenShareProviderID("joox"), name: "JOOX", hosts: ["joox.com", "www.joox.com"],
                         example: "https://www.joox.com/hk/playlist/…", brandHex: 0x00C850, symbol: "music.note", region: "Asia"),
        OpenShareService(id: OpenShareProviderID("audius"), name: "Audius", hosts: ["audius.co"],
                         example: "https://audius.co/user/playlist/…", brandHex: 0xCC0FE0, symbol: "waveform.circle"),
        OpenShareService(id: OpenShareProviderID("mixcloud"), name: "Mixcloud", hosts: ["mixcloud.com", "www.mixcloud.com", "m.mixcloud.com"],
                         example: "https://www.mixcloud.com/user/playlists/…", brandHex: 0x5000FF, symbol: "cloud.circle"),
        OpenShareService(id: OpenShareProviderID("beatport"), name: "Beatport", hosts: ["beatport.com", "www.beatport.com"],
                         example: "https://www.beatport.com/chart/…", brandHex: 0x01FF95, symbol: "dial.medium"),
        OpenShareService(id: OpenShareProviderID("lastFM"), name: "Last.fm", hosts: ["last.fm", "www.last.fm"],
                         example: "https://www.last.fm/user/…/playlists/…", brandHex: 0xD51007, symbol: "chart.bar.fill"),
        OpenShareService(id: OpenShareProviderID("iHeartRadio"), name: "iHeartRadio", hosts: ["iheart.com", "www.iheart.com"],
                         example: "https://www.iheart.com/playlist/…", brandHex: 0xC6002B, symbol: "heart.fill", region: "US"),
        OpenShareService(id: OpenShareProviderID("shazam"), name: "Shazam", hosts: ["shazam.com", "www.shazam.com"],
                         example: "https://www.shazam.com/charts/…", brandHex: 0x0088FF, symbol: "shazam.logo"),
        OpenShareService(id: OpenShareProviderID("tencentMusic"), name: "Tencent Music", hosts: ["kuwo.cn", "www.kuwo.cn"],
                         example: "https://www.kuwo.cn/playlist_detail/…", brandHex: 0xFFB800, symbol: "music.note", region: "China"),
    ]

    /// The service that owns `host`, if Open Share knows it by name.
    public static func service(forHost host: String) -> OpenShareService? {
        let host = host.lowercased()
        return services.first { $0.owns(host: host) }
    }

    public static func service(for id: OpenShareProviderID) -> OpenShareService? {
        services.first { $0.id == id }
    }

    /// Services whose names or hosts contain `query`, in catalogue order.
    public static func search(_ query: String) -> [OpenShareService] {
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !needle.isEmpty else { return services }
        return services.filter { service in
            service.name.lowercased().contains(needle) || service.hosts.contains { $0.contains(needle) }
                || (service.region?.lowercased().contains(needle) ?? false)
        }
    }
}
