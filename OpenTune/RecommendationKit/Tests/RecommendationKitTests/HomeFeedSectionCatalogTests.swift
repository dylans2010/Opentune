import Foundation
import Testing
@testable import RecommendationKit

@Suite("Home feed section catalog")
struct HomeFeedSectionCatalogTests {
    private func richContext() -> HomeFeedContext {
        HomeFeedContext(
            recentSongCount: 40,
            recentAlbumCount: 12,
            recentArtistCount: 9,
            likedCount: 220,
            downloadCount: 30,
            historyCount: 1_400,
            playlistNames: (1...12).map { "Playlist \($0)" },
            favouriteArtistNames: ["Travis Scott", "SZA", "Kendrick Lamar", "Tame Impala", "Frank Ocean"],
            topArtistNames: ["Drake", "SZA", "Bad Bunny", "Kendrick Lamar", "Travis Scott"],
            libraryArtistNames: (1...20).map { "Artist \($0)" },
            topGenres: ["hip hop", "r&b", "pop", "rock", "electronic"],
            catalogueShelfCount: 18
        )
    }

    @Test("the fixed catalog alone is over a hundred sections")
    func fixedCatalogSize() {
        #expect(HomeFeedSectionCatalog.baseSectionCount >= 100)
        #expect(HomeFeedSectionCatalog.allTitles.count == HomeFeedSectionCatalog.baseSectionCount)
        #expect(Set(HomeFeedSectionCatalog.allTitles).count == HomeFeedSectionCatalog.allTitles.count)
    }

    @Test("per-artist, per-genre and per-playlist expansion grows the catalog")
    func expansionGrowsCatalog() {
        let catalog = HomeFeedSectionCatalog.catalog(for: richContext())
        // 7 artist recipes for each of 8 artists, plus genres and playlists.
        #expect(catalog.count >= HomeFeedSectionCatalog.baseSectionCount + 56)
        #expect(catalog.count >= 160)
    }

    @Test("the requested sections are all present")
    func requestedSectionsExist() {
        let titles = HomeFeedSectionCatalog.catalog(for: richContext()).map(\.title)
        let required = [
            "Recents",
            "Your Playlists",
            "New Releases For You",
            "Your Top Mixes",
            "Albums Featuring Songs You Like",
            "Recommended for Today",
            "Top Picks in New Music",
            "Trending Music You Like",
            "Your Favorite Artists",
            "Popular Albums & Singles",
            "Recent Listening",
            "More of What You Like",
            "Made for You",
            "More like Travis Scott",
            "For fans of Travis Scott"
        ]
        for title in required {
            #expect(titles.contains(title), "missing section: \(title)")
        }
    }

    @Test("title matching uses whole musical-attribute words only")
    func keywordRecipesStayGrounded() {
        let allowed: Set<String> = [
            "acoustic", "unplugged", "live", "instrumental",
            "remix", "remixed", "feat", "ft", "featuring",
            "demo", "remaster", "remastered", "intro", "interlude", "outro"
        ]
        for section in HomeFeedSectionCatalog.catalog(for: richContext()) {
            guard case .titleKeyword(let words) = section.recipe else { continue }
            #expect(!words.isEmpty, "\(section.title) has no tokens")
            #expect(Set(words).isSubset(of: allowed), "ungrounded keywords in \(section.title): \(words)")
        }
    }

    @Test("albums and singles are separate release types")
    func releaseTypeRecipes() {
        let sections = HomeFeedSectionCatalog.catalog(for: richContext())
        let popular = sections.first { $0.title == "Popular Albums & Singles" }
        #expect(popular != nil)
        if case .popularReleases? = popular?.recipe {
            // expected
        } else {
            Issue.record("Popular Albums & Singles must resolve through .popularReleases")
        }
        #expect(HomeFeedReleaseType.allCases.contains(.single))
        #expect(HomeFeedReleaseType.allCases.contains(.album))
    }

    @Test("ids are unique across the expanded catalog")
    func idsAreUnique() {
        let catalog = HomeFeedSectionCatalog.catalog(for: richContext())
        #expect(Set(catalog.map(\.id)).count == catalog.count)
    }

    @Test("planning orders by priority, dedupes titles and respects the limit")
    func planning() {
        let catalog = HomeFeedSectionCatalog.catalog(for: richContext())
        let planned = HomeFeedPlanner.plan(catalog, limit: 24)
        #expect(planned.count == 24)
        #expect(Set(planned.map { $0.title.lowercased() }).count == planned.count)
        let priorities = planned.map(\.priority)
        #expect(priorities == priorities.sorted())
        #expect(HomeFeedPlanner.plan(catalog, limit: 0).isEmpty)
    }
}
