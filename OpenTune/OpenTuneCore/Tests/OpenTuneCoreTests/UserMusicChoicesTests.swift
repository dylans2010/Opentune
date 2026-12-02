import Foundation
import Testing
@testable import OpenTuneCore

private func choicesDirectory() -> URL {
    let dir = FileManager.default.temporaryDirectory
        .appendingPathComponent("OpenTuneChoices-" + UUID().uuidString, isDirectory: true)
    try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    return dir
}

private func choicesSong(
    _ id: String,
    title: String? = nil,
    artist: String = "Artist",
    genre: String? = nil,
    duration: String? = "3:00",
    releaseYear: Int? = nil
) -> Song {
    Song(
        videoId: id,
        title: title ?? ("Title " + id),
        artist: artist,
        durationText: duration,
        genre: genre,
        releaseYear: releaseYear
    )
}

@Suite("UserMusicChoices")
struct UserMusicChoicesTests {
    @Test func emptyLibraryProducesNoRows() {
        let directory = choicesDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = LibraryStore(directory: directory)

        let snapshot = UserMusicChoicesEngine.generate(from: store, memory: .empty, now: Date())

        #expect(snapshot.isEmpty)
        #expect(snapshot.sections.isEmpty)
    }

    @Test func everyRowIsGroundedInLibraryContent() {
        let directory = choicesDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = LibraryStore(directory: directory)
        let songs = (0..<6).map { index in
            choicesSong("liked-" + String(index), artist: "Artist " + String(index % 3), genre: "Pop")
        }
        for song in songs { store.toggleLike(song) }
        store.recordPlay(songs[0], at: Date().addingTimeInterval(-400 * 86_400))

        let snapshot = UserMusicChoicesEngine.generate(from: store, memory: .empty, now: Date())

        #expect(!snapshot.sections.isEmpty)
        let libraryIds = Set(store.allLibrarySongs().map(\.videoId))
        for section in snapshot.sections {
            let ids = section.songs.map(\.videoId)
            #expect(!section.title.isEmpty)
            #expect(ids.count >= 3)
            #expect(Set(ids).count == ids.count)
            #expect(Set(ids).isSubset(of: libraryIds))
        }
    }

    @Test func timeAwareRowsRequireMatchingHistory() {
        let directory = choicesDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = LibraryStore(directory: directory)
        let calendar = Calendar.current
        var components = calendar.dateComponents([.year, .month, .day], from: Date())
        components.hour = 9
        components.minute = 30
        let now = calendar.date(from: components) ?? Date()

        let morningSongs = (0..<4).map { choicesSong("morning-" + String($0)) }
        for (offset, song) in morningSongs.enumerated() {
            store.recordPlay(song, at: now.addingTimeInterval(-Double(offset + 1) * 120))
        }

        let snapshot = UserMusicChoicesEngine.generate(from: store, memory: .empty, now: now)

        #expect(snapshot.sections.contains { $0.kind == .morningMix })
        #expect(!snapshot.sections.contains { $0.kind == .nightMix })
    }

    @Test func recentSearchRowOnlyUsesHeldContent() {
        let directory = choicesDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = LibraryStore(directory: directory)
        let calendar = Calendar.current
        var components = calendar.dateComponents([.year, .month, .day], from: Date())
        components.hour = 14
        let now = calendar.date(from: components) ?? Date()

        let auroraSongs = (0..<3).map { choicesSong("aurora-" + String($0), title: "Aurora Lights " + String($0)) }
        for song in auroraSongs { store.toggleLike(song) }

        let snapshot = UserMusicChoicesEngine.generate(
            from: store,
            memory: .empty,
            searchHistory: ["Aurora"],
            now: now
        )

        let explore = snapshot.sections.first { $0.kind == .explore }
        #expect(explore?.subtitle == "Aurora")
        #expect(explore?.songs.count == 3)
        let libraryIds = Set(store.allLibrarySongs().map(\.videoId))
        #expect(explore?.songs.allSatisfy { libraryIds.contains($0.videoId) } == true)
    }

    @Test func dislikedTracksAreNeverSuggested() {
        let directory = choicesDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = LibraryStore(directory: directory)
        let songs = (0..<4).map { choicesSong("mixed-" + String($0)) }
        for song in songs { store.toggleLike(song) }

        var memory = MusicMemorySnapshot()
        var track = TrackMemory(
            song: songs[0],
            plays: 4,
            firstPlayedAt: Date().addingTimeInterval(-86_400 * 10),
            lastPlayedAt: Date().addingTimeInterval(-86_400)
        )
        track.feedback = -1
        memory.tracks[songs[0].videoId] = track

        let snapshot = UserMusicChoicesEngine.generate(from: store, memory: memory, now: Date())

        #expect(!snapshot.sections.contains { section in
            section.songs.contains { $0.videoId == songs[0].videoId }
        })
    }

    @Test func sameInputsProduceIdenticalSnapshots() {
        let directory = choicesDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = LibraryStore(directory: directory)
        for index in 0..<5 {
            store.toggleLike(choicesSong("stable-" + String(index), artist: "Artist " + String(index % 2)))
        }
        let now = Date(timeIntervalSince1970: 1_760_000_000)

        let first = UserMusicChoicesEngine.generate(from: store, memory: .empty, now: now)
        let second = UserMusicChoicesEngine.generate(from: store, memory: .empty, now: now)

        #expect(first == second)
        #expect(first.contextSignature == second.contextSignature)
    }

    @Test func signatureTracksLibraryChanges() {
        let directory = choicesDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = LibraryStore(directory: directory)
        let now = Date(timeIntervalSince1970: 1_760_000_000)

        let before = UserMusicChoicesEngine.generate(from: store, memory: .empty, now: now).contextSignature
        store.toggleLike(choicesSong("signature"))
        let after = UserMusicChoicesEngine.generate(from: store, memory: .empty, now: now).contextSignature

        #expect(!before.isEmpty)
        #expect(before != after)
    }

    @Test func newReleasesRequireReleaseYears() {
        let directory = choicesDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = LibraryStore(directory: directory)
        let now = Date()
        let calendar = Calendar.current
        let year = calendar.component(.year, from: now)
        let fresh = (0..<5).map { index in
            choicesSong("fresh-" + String(index), artist: "Fresh Artist " + String(index % 2), releaseYear: year)
        }

        let snapshot = UserMusicChoicesEngine.generate(
            from: store,
            memory: .empty,
            freshCandidates: fresh,
            now: now
        )

        let releases = snapshot.sections.first { $0.kind == .newReleases }
        #expect(releases != nil)
        #expect(releases?.songs.allSatisfy { ($0.releaseYear ?? 0) >= year - 1 } == true)
    }

    @Test func foreignSongsAreExcludedFromFreshRows() {
        let directory = choicesDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = LibraryStore(directory: directory)
        let local = choicesSong("owned")
        store.toggleLike(local)
        let imported = choicesSong("imported", title: "Local File")
        var localFile = imported
        localFile.localFileName = "imported.mp3"

        let snapshot = UserMusicChoicesEngine.generate(
            from: store,
            memory: .empty,
            freshCandidates: [local, localFile],
            now: Date()
        )

        #expect(!snapshot.sections.contains { section in
            section.songs.contains { $0.videoId == "imported" }
        })
        #expect(!snapshot.sections.contains { section in
            section.songs.filter { $0.videoId == "owned" }.count > 0 && section.kind == .moreForYou
        })
    }

    @Test func decodingIsAdditive() throws {
        let section = try JSONDecoder().decode(
            UserMusicChoiceSection.self,
            from: Data("{\"title\":\"Row\"}".utf8)
        )
        #expect(section.kind == .moreForYou)
        #expect(section.songs.isEmpty)
        #expect(section.layout == .shelf)
        #expect(section.id == "choice-moreForYou")

        let snapshot = try JSONDecoder().decode(UserMusicChoicesSnapshot.self, from: Data("{}".utf8))
        #expect(snapshot.sections.isEmpty)
        #expect(snapshot.schemaVersion == UserMusicChoicesSnapshot.schemaVersion)
    }

    @Test func cacheRoundTripsAndExpires() async {
        let directory = choicesDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let cache = UserMusicChoicesCache(directory: directory)

        let fresh = UserMusicChoicesSnapshot(generatedAt: Date(), contextSignature: "fresh", sections: [])
        let saved = await cache.save(fresh)
        #expect(saved)
        let loadedFresh = await cache.load(allowStale: false)
        #expect(loadedFresh?.contextSignature == "fresh")

        let stale = UserMusicChoicesSnapshot(
            generatedAt: Date().addingTimeInterval(-UserMusicChoicesCache.maxAge - 60),
            contextSignature: "stale",
            sections: []
        )
        let savedStale = await cache.save(stale)
        #expect(savedStale)
        let strictLoad = await cache.load(allowStale: false)
        #expect(strictLoad == nil)
        let lenientLoad = await cache.load(allowStale: true)
        #expect(lenientLoad?.contextSignature == "stale")

        await cache.clearCache()
        let cleared = await cache.load(allowStale: true)
        #expect(cleared == nil)
    }
}
