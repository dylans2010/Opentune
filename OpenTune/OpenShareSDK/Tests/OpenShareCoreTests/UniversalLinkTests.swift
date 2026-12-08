import Foundation
import Testing
@testable import OpenShareCore

struct UniversalLinkTests {
    let base = URL(string: "https://music.example.com/playlist/42")!

    @Test func jsonLDPlaylistIsRead() {
        let html = """
        <html><head><title>Ignored</title>
        <meta property="og:image" content="https://cdn.example.com/cover.jpg">
        <script type="application/ld+json">
        {"@context":"https://schema.org","@type":"MusicPlaylist","name":"Road Trip &amp; More","numTracks":3,
         "track":[{"@type":"MusicRecording","name":"Song A","byArtist":{"@type":"MusicGroup","name":"Band"},"duration":"PT3M25S","isrcCode":"USAAA0000001"},
                  {"@type":"MusicRecording","name":"Song B","byArtist":[{"name":"X"},{"name":"Y"}],"inAlbum":{"name":"LP"}}]}
        </script></head></html>
        """
        let page = OpenShareWebPageParser.parse(html, baseURL: base)
        #expect(page.title == "Road Trip & More")
        #expect(page.tracks.count == 2)
        #expect(page.tracks[0].durationMs == 205_000)
        #expect(page.tracks[0].isrc == "USAAA0000001")
        #expect(page.tracks[1].artists == ["X", "Y"])
        #expect(page.tracks[1].album == "LP")
        #expect(page.declaredTrackCount == 3)
        #expect(page.artworkURL?.absoluteString == "https://cdn.example.com/cover.jpg")
    }

    @Test func itemListAndGraphAreRead() {
        let html = """
        <script type="application/ld+json">{"@graph":[{"@type":"WebPage"},{"@type":"ItemList","itemListElement":[
        {"@type":"ListItem","position":1,"item":{"@type":"MusicRecording","name":"One","byArtist":"Solo"}}]}]}</script>
        """
        let page = OpenShareWebPageParser.parse(html, baseURL: base)
        #expect(page.tracks.map(\.title) == ["One"])
        #expect(page.tracks.first?.artists == ["Solo"])
    }

    @Test func albumArtistAndTitleFlowToTracks() {
        let html = """
        <script type="application/ld+json">{"@type":"MusicAlbum","name":"Carrie & Lowell","byArtist":{"@type":"MusicGroup","name":"Sufjan Stevens"},
        "track":{"@type":"ItemList","itemListElement":[{"@type":"ListItem","item":{"@type":"MusicRecording","name":"Death with Dignity","duration":"P00H04M00S"}}]}}</script>
        """
        let track = OpenShareWebPageParser.parse(html, baseURL: base).tracks.first
        #expect(track?.artists == ["Sufjan Stevens"])
        #expect(track?.album == "Carrie & Lowell")
        #expect(track?.durationMs == 240_000)
    }

    @Test func openGraphSongLinksAndCountAreCollected() {
        let html = """
        <meta property="og:title" content="Late Night">
        <meta property="music:song" content="https://music.example.com/track/1">
        <meta property="music:song" content="/track/2">
        <meta property="music:song" content="http://insecure.example.com/track/3">
        <meta property="music:song_count" content="12">
        """
        let page = OpenShareWebPageParser.parse(html, baseURL: base)
        #expect(page.songURLs.map(\.absoluteString) == ["https://music.example.com/track/1", "https://music.example.com/track/2"])
        #expect(page.declaredTrackCount == 12)
        #expect(page.tracks.isEmpty)
    }

    @Test func microdataTracksAreRead() {
        let html = """
        <div itemscope itemtype="http://schema.org/MusicRecording"><span itemprop="name">Alpha</span>
        <div itemprop="byArtist" itemscope><meta itemprop="name" content="Artist One"></div><meta itemprop="duration" content="PT4M"></div>
        <div itemscope itemtype="http://schema.org/MusicRecording"><span itemprop="name">Beta</span></div>
        """
        let tracks = OpenShareWebPageParser.parse(html, baseURL: base).tracks
        #expect(tracks.map(\.title) == ["Alpha", "Beta"])
        #expect(tracks[0].artists == ["Artist One"])
        #expect(tracks[0].durationMs == 240_000)
    }

    @Test func isoDurations() {
        #expect(OpenShareWebPageParser.isoDurationMs("PT1H2M3S") == 3_723_000)
        #expect(OpenShareWebPageParser.isoDurationMs("P0DT0H3M5.5S") == 185_500)
        #expect(OpenShareWebPageParser.isoDurationMs("P00H04M47S") == 287_000)
        #expect(OpenShareWebPageParser.isoDurationMs("P1D") == nil)
        #expect(OpenShareWebPageParser.isoDurationMs("3:25") == nil)
        #expect(OpenShareWebPageParser.isoDurationMs("PT0S") == nil)
    }

    @Test func titleSplittingOnlyUsesStatedSeparators() {
        #expect(OpenShareWebPageParser.splitTitle("Song by Artist", siteName: nil) == ("Song", "Artist"))
        #expect(OpenShareWebPageParser.splitTitle("Song - Artist | Site", siteName: "Site") == ("Song", "Artist"))
        #expect(OpenShareWebPageParser.splitTitle("JustATitle", siteName: nil).artist == nil)
    }

    @Test func everyServiceIsRecognisedByItsOwnProvider() {
        let registry = OpenShareProviderRegistry(providers: OpenShareProviders.all())
        let resolver = OpenSharePlaylistResolver(registry: registry)
        let cases: [(String, OpenShareProviderID)] = [
            ("https://tidal.com/browse/playlist/0b5e3a6f-1234", .tidal),
            ("https://soundcloud.com/someone/sets/my-set", .soundCloud),
            ("https://www.deezer.com/en/playlist/908622995", .deezer),
            ("https://music.youtube.com/playlist?list=PLabcdefghijk", .youTubeMusic),
            ("https://www.youtube.com/watch?v=xyz&list=PLabcdefghijk", .youTube),
            ("https://open.qobuz.com/playlist/123", OpenShareProviderID("qobuz")),
            ("https://some-new-music-site.fm/lists/99", .web),
        ]
        for (link, expected) in cases {
            switch resolver.detect(link) {
            case let .playlist(reference): #expect(reference.provider == expected, "\(link)")
            case let .shortLink(provider, _): #expect(provider == expected, "\(link)")
            default: Issue.record("\(link) wasn't recognised")
            }
        }
        #expect(OpenShareProviders.all().last?.id == .web)
    }

    @Test func webProviderRefusesPrivateHostsAndHomePages() {
        let generic = OpenShareWebPlaylistProvider.generic()
        if case .rejected = generic.recognize("https://router.local/playlist/1") {} else { Issue.record("local host accepted") }
        if case .rejected = generic.recognize("https://intranet/playlist") {} else { Issue.record("single-label host accepted") }
        if case .rejected = generic.recognize("https://example-music.com") {} else { Issue.record("home page accepted") }
        if case .notRecognized = generic.recognize("https://www.deezer.com/playlist/1") {} else { Issue.record("generic claimed a catalogued host") }
    }

    @Test func youTubeMixesAreRefusedAndIDsCanonicalised() {
        let provider = YouTubePlaylistProvider(music: true)
        if case .rejected = provider.recognize("https://music.youtube.com/watch?v=a&list=RDAMVMabcdefghij") {} else { Issue.record("mix accepted") }
        guard case let .playlist(reference) = provider.recognize("https://music.youtube.com/playlist?list=OLAK5uy_abcdefghijk&si=tracking") else {
            Issue.record("playlist not recognised")
            return
        }
        #expect(reference.canonicalURL?.absoluteString == "https://music.youtube.com/playlist?list=OLAK5uy_abcdefghijk")
    }

    @Test func youTubeInitialDataIsParsed() throws {
        let html = """
        <meta property="og:title" content="Chill Mix - YouTube">
        <script>var ytInitialData = {"contents":{"items":[
        {"playlistVideoRenderer":{"videoId":"aaa","title":{"runs":[{"text":"Song One"}]},"shortBylineText":{"runs":[{"text":"Artist A - Topic"}]},"lengthSeconds":"200"}},
        {"playlistVideoRenderer":{"videoId":"bbb","title":{"runs":[{"text":"Artist B - Song Two (Official Video)"}]},"shortBylineText":{"runs":[{"text":"ArtistBVEVO"}]},"lengthSeconds":"215"}},
        {"playlistVideoRenderer":{"videoId":"ccc","title":{"simpleText":"Song \\"Three\\" {live}"},"shortBylineText":{"runs":[{"text":"Channel C"}]}}}
        ]},"sidebar":{"playlistSidebarPrimaryInfoRenderer":{"stats":[{"runs":[{"text":"3"},{"text":" videos"}]}]}}};</script>
        """
        let page = try YouTubePlaylistProvider.parse(html, provider: .youTube, baseURL: URL(string: "https://www.youtube.com/playlist?list=PLx")!)
        #expect(page.title == "Chill Mix")
        #expect(page.tracks.map(\.title) == ["Song One", "Song Two (Official Video)", "Song \"Three\" {live}"])
        #expect(page.tracks.map(\.artistText) == ["Artist A", "Artist B", "Channel C"])
        #expect(page.tracks[0].durationMs == 200_000)
        #expect(page.total == 3)
    }

    @Test func youTubeLockupLayoutIsParsed() throws {
        let html = """
        <script>var ytInitialData = {"items":[{"lockupViewModel":{"contentId":"v1","contentType":"LOCKUP_CONTENT_TYPE_VIDEO",
        "contentImage":{"thumbnailViewModel":{"overlays":[{"thumbnailBottomOverlayViewModel":{"badges":[{"thumbnailBadgeViewModel":{"text":"3:55"}}]}}]}},
        "metadata":{"lockupMetadataViewModel":{"title":{"content":"BELLAKEO (Video Oficial) - Peso Pluma, Anitta"},
        "metadata":{"contentMetadataViewModel":{"metadataRows":[{"metadataParts":[{"text":{"content":"Peso Pluma"}}]}]}}}}}}]};</script>
        """
        let page = try YouTubePlaylistProvider.parse(html, provider: .youTube, baseURL: URL(string: "https://www.youtube.com/playlist?list=PLx")!)
        #expect(page.tracks.first?.title == "BELLAKEO (Video Oficial)")
        #expect(page.tracks.first?.artistText == "Peso Pluma, Anitta")
        #expect(page.tracks.first?.durationMs == 235_000)
    }

    @Test func deezerReferences() {
        #expect(DeezerProvider.reference(from: ["en", "playlist", "123"])?.id == "123")
        #expect(DeezerProvider.reference(from: ["album", "77"])?.kind == .album)
        #expect(DeezerProvider.reference(from: ["track", "5"]) == nil)
    }

    @Test func linksAreExtractedFromText() {
        let urls = OpenShareLinkExtractor.links(in: "try https://tidal.com/browse/playlist/1 and https://tidal.com/browse/playlist/1 or http://x.com")
        #expect(urls.map(\.absoluteString) == ["https://tidal.com/browse/playlist/1"])
    }

    @Test func inspectionReportsRemovedTracking() {
        let inspection = OpenShareLinkInspection(input: "https://open.spotify.com/playlist/abc?si=123&utm_source=x", detection: .empty)
        #expect(inspection.removedParameters == ["si", "utm_source"])
        #expect(inspection.cleanedURL?.absoluteString == "https://open.spotify.com/playlist/abc")
        #expect(inspection.service?.id == .spotify)
    }

    @Test func headlessTransfersAreAllowedInTests() {
        #expect(OpenShareIntegrationGuard.environment == .tests || OpenShareIntegrationGuard.environment == .commandLine)
        #expect(OpenShareIntegrationGuard.allowsHeadlessTransfers)
    }
}
