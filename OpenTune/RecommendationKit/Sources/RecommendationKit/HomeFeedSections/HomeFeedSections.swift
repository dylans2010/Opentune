import Foundation

// MARK: - Recipes
//
// A section is a *recipe*, not content: it names a family of real library,
// listening-history or catalogue data. The app resolves recipes against the
// user's own data and drops any section that cannot be filled, so nothing in
// the feed is invented.

/// One way of slicing the user's music for a Home section.
public enum HomeFeedRecipe: Hashable, Sendable {
    // Recency and library facts.
    case recentSongs
    case recentWindow(days: Int)
    case recentAlbums
    case recentArtists
    case recentlyAdded
    case recentlyAddedAlbums
    case albumContinuation
    case almostFinishedAlbums
    case playedOnce
    case playedBackToBack
    case likedNeverPlayed
    case completedAlbums
    case albumPlayedOnce
    case abandonedSongs
    case longUnplayed
    case downloads

    // Likes and plays.
    case likedLibrary
    case pickedFromLikes
    case shuffleLikes
    case likedInYear(offset: Int)
    case completedSongs
    case topAlbums
    case onRepeatAlbums

    // Rotation and momentum.
    case heavyRotation
    case onRepeat(days: Int)
    case keepComingBack
    case deepCuts
    case forgottenFavorites
    case weekGainers

    // Catalogue and discovery.
    /// Catalogue releases of one shape (albums, singles or EPs) from shelves
    /// whose title matches one of the keywords.
    case catalogueReleases(HomeFeedReleaseType, shelfKeywords: [String])
    /// Albums, EPs and singles interleaved by their real release type.
    case popularReleases
    case trendingYouLike
    case mixes
    case madeForYou
    case moreOfWhatYouLike
    case recommendedToday
    case discoveryToday
    case popularInGenres

    // Artists.
    case favouriteArtists
    case mostPlayedArtists
    case likedArtistCatalogue
    case savedArtistSongs
    case likedAlbums
    case topArtistCatalog
    case artistsLikeRecent
    case albumFromLikedArtist
    case playlistSuggestions
    case stationsForYou
    case trendingNow

    // Playlists the user owns.
    case playlists
    case playlistSongs(name: String)

    // Descriptive slices.
    case songLength(minSeconds: Int?, maxSeconds: Int?)
    case decade(Int)
    case throwbacks
    case timeOfDay(HomeFeedTimeOfDay)
    case weekendListening
    case weekdayListening
    case summerListening
    case winterListening
    /// Whole-word attribute tokens taken from the track title itself (live,
    /// acoustic, remix, feat …). Matching is on words, so "live" never matches
    /// "alive" and "remix" never matches "premixed".
    case titleKeyword([String])
    case yearlyRecap(offset: Int)
    case discovered(withinDays: Int)
    case albumOpeners

    // Artist-scoped and genre-scoped expansion.
    case artistSongs(name: String, kind: HomeFeedArtistRecipe)
    case genre(String)
}

public enum HomeFeedTimeOfDay: String, Hashable, Sendable, CaseIterable {
    case morning, afternoon, evening, lateNight
}

/// Physical release shape, read from the catalogue row's own type token
/// ("Album • …", "Single • …", "EP • …").
public enum HomeFeedReleaseType: String, Hashable, Sendable, CaseIterable {
    case album, single, ep, any
}

public enum HomeFeedArtistRecipe: String, Hashable, Sendable, CaseIterable {
    case moreLike, fansOf, becauseYouLiked, essentials, deepCuts, newFrom, similarTo
}

// MARK: - Section descriptor

public struct HomeFeedSectionDescriptor: Identifiable, Hashable, Sendable {
    /// Stable identity, so the feed can diff and keep scroll position.
    public let id: String
    public let title: String
    /// Short line under the title. Empty when the title says it all.
    public let strapline: String
    public let recipe: HomeFeedRecipe
    /// Never show the section with fewer real items than this.
    public let minimumItems: Int
    /// Most items the section will ever show.
    public let maximumItems: Int
    /// Lower runs earlier. Facts about the user come first, exploration last.
    public let priority: Int

    public init(
        id: String,
        title: String,
        strapline: String = "",
        recipe: HomeFeedRecipe,
        minimumItems: Int = 4,
        maximumItems: Int = 20,
        priority: Int
    ) {
        self.id = id
        self.title = title
        self.strapline = strapline
        self.recipe = recipe
        self.minimumItems = minimumItems
        self.maximumItems = maximumItems
        self.priority = priority
    }
}

// MARK: - Context

/// What the user's data can support right now. The catalog uses it only to
/// decide which templated sections (`More like {artist}`, `For fans of
/// {artist}`, genres, playlists) exist for this listener.
public struct HomeFeedContext: Hashable, Sendable {
    public var recentSongCount: Int
    public var recentAlbumCount: Int
    public var recentArtistCount: Int
    public var likedCount: Int
    public var downloadCount: Int
    public var historyCount: Int
    public var playlistNames: [String]
    public var favouriteArtistNames: [String]
    public var topArtistNames: [String]
    public var libraryArtistNames: [String]
    public var topGenres: [String]
    public var catalogueShelfCount: Int

    public init(
        recentSongCount: Int = 0,
        recentAlbumCount: Int = 0,
        recentArtistCount: Int = 0,
        likedCount: Int = 0,
        downloadCount: Int = 0,
        historyCount: Int = 0,
        playlistNames: [String] = [],
        favouriteArtistNames: [String] = [],
        topArtistNames: [String] = [],
        libraryArtistNames: [String] = [],
        topGenres: [String] = [],
        catalogueShelfCount: Int = 0
    ) {
        self.recentSongCount = recentSongCount
        self.recentAlbumCount = recentAlbumCount
        self.recentArtistCount = recentArtistCount
        self.likedCount = likedCount
        self.downloadCount = downloadCount
        self.historyCount = historyCount
        self.playlistNames = playlistNames
        self.favouriteArtistNames = favouriteArtistNames
        self.topArtistNames = topArtistNames
        self.libraryArtistNames = libraryArtistNames
        self.topGenres = topGenres
        self.catalogueShelfCount = catalogueShelfCount
    }
}

// MARK: - Catalog

/// Every section Home can feature, for this listener.
///
/// The untemplated catalog is 100 sections; artist, genre and playlist
/// expansion add one group per subject, so a listener with any history gets
/// well over a hundred available sections. The app resolves them against real
/// data and keeps whatever it can fill.
public enum HomeFeedSectionCatalog {
    /// Number of sections before per-artist, per-genre and per-playlist
    /// expansion. Kept above 100 on purpose.
    public static let baseSectionCount = allTitles.count

    public static let allTitles: [String] = base().map(\.title)

    public static func catalog(for context: HomeFeedContext) -> [HomeFeedSectionDescriptor] {
        var sections = base()

        // Artist-scoped sections. Saved artists lead, then artists the
        // listener actually plays, then anyone in the library, so the group
        // exists even for a small library — and every section is still
        // resolved against real songs.
        var artistNames: [String] = []
        for name in context.favouriteArtistNames + context.topArtistNames + context.libraryArtistNames {
            let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty, !artistNames.contains(where: { $0.caseInsensitiveCompare(trimmed) == .orderedSame }) else { continue }
            artistNames.append(trimmed)
            if artistNames.count == 8 { break }
        }
        for (index, name) in artistNames.enumerated() {
            let slug = Self.slug(name)
            for kind in HomeFeedArtistRecipe.allCases {
                sections.append(
                    HomeFeedSectionDescriptor(
                        id: "artist-\(slug)-\(kind.rawValue)",
                        title: title(for: kind, artist: name),
                        strapline: strapline(for: kind, artist: name),
                        recipe: .artistSongs(name: name, kind: kind),
                        minimumItems: kind == .essentials ? 4 : 3,
                        maximumItems: 20,
                        priority: 300 + index * 10 + artistKindOrder(kind)
                    )
                )
            }
        }

        // Genre sections, from genres already present on the listener's songs.
        for (index, genre) in context.topGenres.prefix(6).enumerated() {
            sections.append(
                HomeFeedSectionDescriptor(
                    id: "genre-\(Self.slug(genre))",
                    title: "\(genre) You Like",
                    strapline: "From your library",
                    recipe: .genre(genre),
                    minimumItems: 4,
                    maximumItems: 20,
                    priority: 600 + index
                )
            )
        }

        // The listener's own playlists, each as its own shelf.
        for (index, name) in context.playlistNames.prefix(12).enumerated() {
            sections.append(
                HomeFeedSectionDescriptor(
                    id: "playlist-\(Self.slug(name))",
                    title: name,
                    strapline: "From your playlists",
                    recipe: .playlistSongs(name: name),
                    minimumItems: 4,
                    maximumItems: 20,
                    priority: forYouPlaylistPriority + index
                )
            )
        }

        return sections
    }

    /// Highest priority value the fixed (non-templated) catalog uses, so
    /// per-playlist shelves sit after the curated ones.
    private static let forYouPlaylistPriority = 700

    private static func title(for kind: HomeFeedArtistRecipe, artist: String) -> String {
        switch kind {
        case .moreLike: "More like \(artist)"
        case .fansOf: "For fans of \(artist)"
        case .becauseYouLiked: "Because you liked \(artist)"
        case .essentials: "\(artist) essentials"
        case .deepCuts: "\(artist) deep cuts"
        case .newFrom: "New from \(artist)"
        case .similarTo: "Similar to \(artist)"
        }
    }

    private static func strapline(for kind: HomeFeedArtistRecipe, artist: String) -> String {
        switch kind {
        case .moreLike: "Artists you play alongside \(artist)"
        case .fansOf: "What people play before and after \(artist)"
        case .becauseYouLiked: "Built from your \(artist) plays"
        case .essentials: "Top songs"
        case .deepCuts: "Beyond the hits"
        case .newFrom: "Latest from \(artist)"
        case .similarTo: "Close neighbours"
        }
    }

    private static func artistKindOrder(_ kind: HomeFeedArtistRecipe) -> Int {
        switch kind {
        case .moreLike: 0
        case .fansOf: 1
        case .becauseYouLiked: 2
        case .essentials: 3
        case .deepCuts: 4
        case .newFrom: 5
        case .similarTo: 6
        }
    }

    static func slug(_ text: String) -> String {
        let lowered = text.lowercased()
        var out = ""
        var lastWasDash = false
        for character in lowered {
            if character.isLetter || character.isNumber {
                out.append(character)
                lastWasDash = false
            } else if !lastWasDash, !out.isEmpty {
                out.append("-")
                lastWasDash = true
            }
        }
        while out.hasSuffix("-") { out.removeLast() }
        return out.isEmpty ? "unknown" : out
    }

    /// The fixed catalog: one entry per distinct recipe slice.
    private static func base() -> [HomeFeedSectionDescriptor] {
        let currentYear = Calendar(identifier: .gregorian).component(.year, from: Date())
        return [
            // Recency — what actually happened, most recent first.
            HomeFeedSectionDescriptor(id: "recents", title: "Recents", strapline: "Picked up where you left off", recipe: .recentSongs, minimumItems: 2, priority: 100),
            HomeFeedSectionDescriptor(id: "recent-listening", title: "Recent Listening", strapline: "What you've had on lately", recipe: .recentWindow(days: 14), minimumItems: 4, priority: 101),
            HomeFeedSectionDescriptor(id: "recent-days", title: "The Last Few Days", recipe: .recentWindow(days: 3), minimumItems: 4, priority: 102),
            HomeFeedSectionDescriptor(id: "recent-month", title: "The Past Month", recipe: .recentWindow(days: 30), minimumItems: 4, priority: 103),
            HomeFeedSectionDescriptor(id: "recent-two-months", title: "Your Last Two Months", recipe: .recentWindow(days: 60), minimumItems: 4, priority: 116),
            HomeFeedSectionDescriptor(id: "recent-albums", title: "Recently Played Albums", recipe: .recentAlbums, minimumItems: 2, priority: 104),
            HomeFeedSectionDescriptor(id: "recent-artists", title: "Recently Played Artists", recipe: .recentArtists, minimumItems: 2, priority: 105),
            HomeFeedSectionDescriptor(id: "new-in-library", title: "New In Your Library", strapline: "Recently added", recipe: .recentlyAdded, minimumItems: 4, priority: 106),
            HomeFeedSectionDescriptor(id: "recently-added-albums", title: "Recently Added Albums", recipe: .recentlyAddedAlbums, minimumItems: 2, priority: 107),
            HomeFeedSectionDescriptor(id: "album-continuation", title: "Continue The Album You Started", recipe: .albumContinuation, minimumItems: 2, priority: 108),
            HomeFeedSectionDescriptor(id: "almost-finished", title: "Albums You Almost Finished", recipe: .almostFinishedAlbums, minimumItems: 2, priority: 109),
            HomeFeedSectionDescriptor(id: "played-once", title: "Heard Once, Worth Another", recipe: .playedOnce, minimumItems: 4, priority: 110),
            HomeFeedSectionDescriptor(id: "long-unplayed", title: "Haven't Heard These In A While", recipe: .longUnplayed, minimumItems: 4, priority: 111),
            HomeFeedSectionDescriptor(id: "downloads", title: "Your Downloads", strapline: "Available offline", recipe: .downloads, minimumItems: 3, priority: 112),
            HomeFeedSectionDescriptor(id: "discovered-month", title: "Discovered This Month", recipe: .discovered(withinDays: 30), minimumItems: 4, priority: 113),
            HomeFeedSectionDescriptor(id: "discovered-year", title: "Discovered This Year", recipe: .discovered(withinDays: 365), minimumItems: 4, priority: 114),
            HomeFeedSectionDescriptor(id: "discovered-week", title: "Discovered This Week", recipe: .discovered(withinDays: 7), minimumItems: 3, priority: 115),

            // Likes.
            HomeFeedSectionDescriptor(id: "liked-library", title: "All Your Likes", recipe: .likedLibrary, minimumItems: 4, priority: 130),
            HomeFeedSectionDescriptor(id: "picked-from-likes", title: "Picked From Your Likes", recipe: .pickedFromLikes, minimumItems: 4, priority: 131),
            HomeFeedSectionDescriptor(id: "shuffle-likes", title: "Shuffle Your Likes", recipe: .shuffleLikes, minimumItems: 4, priority: 132),
            HomeFeedSectionDescriptor(id: "liked-this-year", title: "Liked This Year", recipe: .likedInYear(offset: 0), minimumItems: 4, priority: 133),
            HomeFeedSectionDescriptor(id: "liked-last-year", title: "Liked Last Year", recipe: .likedInYear(offset: 1), minimumItems: 4, priority: 134),
            HomeFeedSectionDescriptor(id: "liked-two-years", title: "Liked Two Years Ago", recipe: .likedInYear(offset: 2), minimumItems: 4, priority: 135),
            HomeFeedSectionDescriptor(id: "liked-three-years", title: "Liked Three Years Ago", recipe: .likedInYear(offset: 3), minimumItems: 4, priority: 136),
            HomeFeedSectionDescriptor(id: "liked-four-years", title: "Liked Four Years Ago", recipe: .likedInYear(offset: 4), minimumItems: 4, priority: 137),
            HomeFeedSectionDescriptor(id: "liked-five-years", title: "Liked Five Years Ago", recipe: .likedInYear(offset: 5), minimumItems: 4, priority: 138),
            HomeFeedSectionDescriptor(id: "liked-six-years", title: "Liked Six Years Ago", recipe: .likedInYear(offset: 6), minimumItems: 4, priority: 118),
            HomeFeedSectionDescriptor(id: "completed", title: "Songs You Play To The End", recipe: .completedSongs, minimumItems: 4, priority: 139),
            HomeFeedSectionDescriptor(id: "top-albums", title: "Your Most Played Albums", recipe: .topAlbums, minimumItems: 2, priority: 140),
            HomeFeedSectionDescriptor(id: "liked-albums", title: "Albums Featuring Songs You Like", recipe: .likedAlbums, minimumItems: 2, priority: 141),
            HomeFeedSectionDescriptor(id: "album-openers", title: "Album Openers", recipe: .albumOpeners, minimumItems: 4, priority: 142),

            // Rotation.
            HomeFeedSectionDescriptor(id: "heavy-rotation", title: "Your Heavy Rotation", recipe: .heavyRotation, minimumItems: 4, priority: 160),
            HomeFeedSectionDescriptor(id: "on-repeat-week", title: "On Repeat This Week", recipe: .onRepeat(days: 7), minimumItems: 4, priority: 161),
            HomeFeedSectionDescriptor(id: "on-repeat-fortnight", title: "On Repeat These Two Weeks", recipe: .onRepeat(days: 14), minimumItems: 4, priority: 162),
            HomeFeedSectionDescriptor(id: "on-repeat-month", title: "On Repeat This Month", recipe: .onRepeat(days: 30), minimumItems: 4, priority: 163),
            HomeFeedSectionDescriptor(id: "on-repeat-year", title: "On Repeat This Year", recipe: .onRepeat(days: 365), minimumItems: 4, priority: 117),
            HomeFeedSectionDescriptor(id: "on-repeat-albums", title: "Albums On Repeat", recipe: .onRepeatAlbums, minimumItems: 2, priority: 164),
            HomeFeedSectionDescriptor(id: "keep-coming-back", title: "Songs You Keep Coming Back To", recipe: .keepComingBack, minimumItems: 4, priority: 165),
            HomeFeedSectionDescriptor(id: "deep-cuts", title: "Deep Cuts From Your Library", recipe: .deepCuts, minimumItems: 4, priority: 166),
            HomeFeedSectionDescriptor(id: "forgotten", title: "Forgotten Favorites", recipe: .forgottenFavorites, minimumItems: 4, priority: 167),
            HomeFeedSectionDescriptor(id: "gainers", title: "Biggest Gainers This Week", recipe: .weekGainers, minimumItems: 3, priority: 168),
            HomeFeedSectionDescriptor(id: "abandoned", title: "Songs You Didn't Finish", recipe: .abandonedSongs, minimumItems: 4, priority: 169),

            // Catalogue and discovery.
            HomeFeedSectionDescriptor(id: "new-releases-for-you", title: "New Releases For You", strapline: "Albums, EPs and singles", recipe: .catalogueReleases(.any, shelfKeywords: ["new", "release", "fresh", "debut"]), minimumItems: 3, priority: 200),
            HomeFeedSectionDescriptor(id: "top-picks-new-music", title: "Top Picks in New Music", recipe: .catalogueReleases(.any, shelfKeywords: ["top picks", "new music", "new release"]), minimumItems: 3, priority: 201),
            HomeFeedSectionDescriptor(id: "popular-albums-singles", title: "Popular Albums & Singles", recipe: .popularReleases, minimumItems: 3, priority: 202),
            HomeFeedSectionDescriptor(id: "trending-you-like", title: "Trending Music You Like", recipe: .trendingYouLike, minimumItems: 3, priority: 203),
            HomeFeedSectionDescriptor(id: "top-mixes", title: "Your Top Mixes", recipe: .mixes, minimumItems: 2, priority: 204),
            HomeFeedSectionDescriptor(id: "made-for-you", title: "Made for You", recipe: .madeForYou, minimumItems: 3, priority: 205),
            HomeFeedSectionDescriptor(id: "more-of-what-you-like", title: "More of What You Like", recipe: .moreOfWhatYouLike, minimumItems: 4, priority: 206),
            HomeFeedSectionDescriptor(id: "recommended-today", title: "Recommended for Today", recipe: .recommendedToday, minimumItems: 4, priority: 207),
            HomeFeedSectionDescriptor(id: "discovery-today", title: "Today's Discovery", recipe: .discoveryToday, minimumItems: 3, priority: 208),
            HomeFeedSectionDescriptor(id: "popular-in-genres", title: "Popular In Your Genres", recipe: .popularInGenres, minimumItems: 3, priority: 209),
            HomeFeedSectionDescriptor(id: "trending-now", title: "Trending Now", recipe: .trendingNow, minimumItems: 3, priority: 210),
            HomeFeedSectionDescriptor(id: "stations-for-you", title: "Stations For You", recipe: .stationsForYou, minimumItems: 2, priority: 211),
            HomeFeedSectionDescriptor(id: "playlist-suggestions", title: "Playlists You Might Like", recipe: .playlistSuggestions, minimumItems: 2, priority: 212),

            // Artists and albums as entities.
            HomeFeedSectionDescriptor(id: "favourite-artists", title: "Your Favorite Artists", recipe: .favouriteArtists, minimumItems: 2, priority: 230),
            HomeFeedSectionDescriptor(id: "most-played-artists", title: "Most Played Artists", recipe: .mostPlayedArtists, minimumItems: 2, priority: 231),
            HomeFeedSectionDescriptor(id: "saved-artist-songs", title: "Songs From Artists You Follow", recipe: .savedArtistSongs, minimumItems: 4, priority: 232),
            HomeFeedSectionDescriptor(id: "liked-artist-catalogue", title: "Singles From Artists You Like", recipe: .likedArtistCatalogue, minimumItems: 3, priority: 233),
            HomeFeedSectionDescriptor(id: "top-artist-in-full", title: "Your Top Artist, In Full", recipe: .topArtistCatalog, minimumItems: 4, priority: 234),
            HomeFeedSectionDescriptor(id: "artists-like-recent", title: "Artists Like The Ones You Play", recipe: .artistsLikeRecent, minimumItems: 3, priority: 235),
            HomeFeedSectionDescriptor(id: "album-from-liked-artist", title: "New Albums From Artists You Like", recipe: .albumFromLikedArtist, minimumItems: 2, priority: 236),

            // Owned playlists.
            HomeFeedSectionDescriptor(id: "your-playlists", title: "Your Playlists", strapline: "Everything you've made", recipe: .playlists, minimumItems: 1, maximumItems: 12, priority: 250),

            // Length.
            HomeFeedSectionDescriptor(id: "short-songs", title: "Short Songs, Quick Listen", recipe: .songLength(minSeconds: nil, maxSeconds: 150), minimumItems: 4, priority: 280),
            HomeFeedSectionDescriptor(id: "under-two", title: "Under Two Minutes", recipe: .songLength(minSeconds: nil, maxSeconds: 120), minimumItems: 3, priority: 281),
            HomeFeedSectionDescriptor(id: "three-minutes", title: "Around Three Minutes", recipe: .songLength(minSeconds: 150, maxSeconds: 210), minimumItems: 4, priority: 282),
            HomeFeedSectionDescriptor(id: "four-minutes", title: "Four Minute Favorites", recipe: .songLength(minSeconds: 210, maxSeconds: 290), minimumItems: 4, priority: 283),
            HomeFeedSectionDescriptor(id: "long-songs", title: "Long Songs For A Long Drive", recipe: .songLength(minSeconds: 300, maxSeconds: nil), minimumItems: 3, priority: 284),
            HomeFeedSectionDescriptor(id: "epic-length", title: "Epic Length", recipe: .songLength(minSeconds: 420, maxSeconds: nil), minimumItems: 3, priority: 285),
            HomeFeedSectionDescriptor(id: "five-minute", title: "Five Minute Favorites", recipe: .songLength(minSeconds: 240, maxSeconds: 300), minimumItems: 4, priority: 119),

            // Decades.
            HomeFeedSectionDescriptor(id: "decade-2020", title: "2020s Favorites", recipe: .decade(2020), minimumItems: 4, priority: 300),
            HomeFeedSectionDescriptor(id: "decade-2010", title: "2010s Throwbacks", recipe: .decade(2010), minimumItems: 4, priority: 301),
            HomeFeedSectionDescriptor(id: "decade-2000", title: "2000s Favorites", recipe: .decade(2000), minimumItems: 4, priority: 302),
            HomeFeedSectionDescriptor(id: "decade-1990", title: "90s Classics", recipe: .decade(1990), minimumItems: 4, priority: 303),
            HomeFeedSectionDescriptor(id: "decade-1980", title: "80s Classics", recipe: .decade(1980), minimumItems: 3, priority: 304),
            HomeFeedSectionDescriptor(id: "decade-1970", title: "70s Classics", recipe: .decade(1970), minimumItems: 3, priority: 305),
            HomeFeedSectionDescriptor(id: "decade-1960", title: "60s Classics", recipe: .decade(1960), minimumItems: 3, priority: 120),
            HomeFeedSectionDescriptor(id: "throwbacks", title: "Throwbacks You Love", recipe: .throwbacks, minimumItems: 4, priority: 306),

            // When you listen.
            HomeFeedSectionDescriptor(id: "morning", title: "Morning Listening", recipe: .timeOfDay(.morning), minimumItems: 4, priority: 330),
            HomeFeedSectionDescriptor(id: "afternoon", title: "Afternoon Listening", recipe: .timeOfDay(.afternoon), minimumItems: 4, priority: 331),
            HomeFeedSectionDescriptor(id: "evening", title: "Evening Listening", recipe: .timeOfDay(.evening), minimumItems: 4, priority: 332),
            HomeFeedSectionDescriptor(id: "late-night", title: "Late-Night Listening", recipe: .timeOfDay(.lateNight), minimumItems: 4, priority: 333),
            HomeFeedSectionDescriptor(id: "weekends", title: "Your Weekend Sound", recipe: .weekendListening, minimumItems: 4, priority: 334),
            HomeFeedSectionDescriptor(id: "weekdays", title: "Your Weekday Sound", recipe: .weekdayListening, minimumItems: 4, priority: 335),
            HomeFeedSectionDescriptor(id: "summer", title: "Sounds Of Summer", recipe: .summerListening, minimumItems: 4, priority: 336),
            HomeFeedSectionDescriptor(id: "winter", title: "Winter Warmers", recipe: .winterListening, minimumItems: 4, priority: 337),

            // Mood-shaped slices of real songs.
            HomeFeedSectionDescriptor(id: "liked-never-played", title: "Liked, Never Played", strapline: "Saved but not heard yet", recipe: .likedNeverPlayed, minimumItems: 3, priority: 360),
            HomeFeedSectionDescriptor(id: "played-back-to-back", title: "Songs You Replayed Straight Away", recipe: .playedBackToBack, minimumItems: 3, priority: 361),
            HomeFeedSectionDescriptor(id: "completed-albums", title: "Albums You Played Through", recipe: .completedAlbums, minimumItems: 2, priority: 362),
            HomeFeedSectionDescriptor(id: "album-played-once", title: "Albums You Started Once", recipe: .albumPlayedOnce, minimumItems: 2, priority: 363),

            // Musical attributes named in the tracks themselves.
            HomeFeedSectionDescriptor(id: "acoustic", title: "Acoustic & Stripped Back", recipe: .titleKeyword(["acoustic", "unplugged"]), minimumItems: 3, priority: 390),
            HomeFeedSectionDescriptor(id: "live", title: "Live Versions", recipe: .titleKeyword(["live"]), minimumItems: 3, priority: 391),
            HomeFeedSectionDescriptor(id: "instrumental", title: "Instrumental Focus", recipe: .titleKeyword(["instrumental"]), minimumItems: 3, priority: 392),
            HomeFeedSectionDescriptor(id: "remixes", title: "Remixes & Edits", recipe: .titleKeyword(["remix", "remixed"]), minimumItems: 3, priority: 393),
            HomeFeedSectionDescriptor(id: "collabs", title: "Collaborations & Features", recipe: .titleKeyword(["feat", "ft", "featuring"]), minimumItems: 3, priority: 394),
            HomeFeedSectionDescriptor(id: "demos", title: "Demos & Sessions", recipe: .titleKeyword(["demo"]), minimumItems: 3, priority: 395),
            HomeFeedSectionDescriptor(id: "remastered", title: "Remastered Classics", recipe: .titleKeyword(["remaster", "remastered"]), minimumItems: 3, priority: 396),
            HomeFeedSectionDescriptor(id: "intros", title: "Intros & Interludes", recipe: .titleKeyword(["intro", "interlude", "outro"]), minimumItems: 3, priority: 397),

            // Recaps.
            HomeFeedSectionDescriptor(id: "recap-year", title: "Your \(currentYear) In Songs", recipe: .yearlyRecap(offset: 0), minimumItems: 4, priority: 420),
            HomeFeedSectionDescriptor(id: "recap-last-year", title: "Your \(currentYear - 1) In Songs", recipe: .yearlyRecap(offset: 1), minimumItems: 4, priority: 421),
            HomeFeedSectionDescriptor(id: "recap-two-years", title: "Your \(currentYear - 2) In Songs", recipe: .yearlyRecap(offset: 2), minimumItems: 4, priority: 422)
        ]
    }
}

// MARK: - Planner

/// Turns the catalog into the ordered list Home actually renders.
public enum HomeFeedPlanner {
    /// Keeps the highest-priority sections, drops duplicate ids and duplicate
    /// titles (two artists with the same display name must not produce two
    /// shelves that read the same), and stops at `limit`.
    public static func plan(
        _ sections: [HomeFeedSectionDescriptor],
        limit: Int = 40
    ) -> [HomeFeedSectionDescriptor] {
        guard limit > 0 else { return [] }
        var seenIds = Set<String>()
        var seenTitles = Set<String>()
        var planned: [HomeFeedSectionDescriptor] = []
        let ordered = sections.sorted {
            $0.priority == $1.priority ? $0.id < $1.id : $0.priority < $1.priority
        }
        for section in ordered {
            guard seenIds.insert(section.id).inserted else { continue }
            guard seenTitles.insert(section.title.lowercased()).inserted else { continue }
            planned.append(section)
            if planned.count >= limit { break }
        }
        return planned
    }
}
