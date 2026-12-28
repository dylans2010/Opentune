import XCTest
@testable import WatchSyncEngine

/// Measures the snapshot pipeline stages that dominate bootstrap time:
/// JSON encode, LZFSE compression, bundle materialization, and the watch-side
/// decompress + decode + normalize path. Timings are printed for the
/// WatchOSExperienceV2 benchmark table; assertions only cover correctness.
final class SnapshotBenchmarks: XCTestCase {

    private func makeLibrary(songCount: Int) -> WSESongLibrarySnapshot {
        let base = Date(timeIntervalSince1970: 1_700_000_000)
        var songs: [WSESongRecord] = []
        songs.reserveCapacity(songCount)
        for index in 0..<songCount {
            songs.append(WSESongRecord(
                id: "song-\(index)",
                title: "Track Number \(index) — A Representative Title",
                artist: "Artist \(index % 250)",
                album: "Album \(index % 400)",
                durationMs: 180_000 + (index % 97) * 1_000,
                artworkID: "https://artwork.example.com/\(index % 800)/600x600bb.jpg",
                providerID: index % 11 == 0 ? "local" : "provider",
                isExplicit: index % 17 == 0,
                isLocal: index % 11 == 0,
                isAvailableOffline: index % 3 == 0,
                addedAt: base.addingTimeInterval(Double(index)),
                playCount: index % 40,
                lastPlayedAt: index % 5 == 0 ? base.addingTimeInterval(Double(index * 60)) : nil
            ))
        }
        var playlists: [WSEPlaylistRecord] = []
        for p in 0..<(max(1, songCount / 25)) {
            let ids = stride(from: p, to: songCount, by: max(1, songCount / 25)).map { "song-\($0)" }
            playlists.append(WSEPlaylistRecord(
                id: "playlist-\(p)",
                name: "Playlist \(p)",
                descriptionText: "A synced playlist",
                songIDs: ids,
                createdAt: base,
                updatedAt: base
            ))
        }
        let favorites = stride(from: 0, to: songCount, by: 10).map { "song-\($0)" }
        let albums = Set(songs.map(\.album)).sorted()
        let artists = Set(songs.map(\.artist)).sorted()
        var history: [WSEPlayHistoryRecord] = []
        for h in 0..<min(100, songCount) {
            history.append(WSEPlayHistoryRecord(
                id: "h-\(h)",
                songID: "song-\((h * 7) % songCount)",
                playedAt: base.addingTimeInterval(Double(h * 300))
            ))
        }
        return WSESongLibrarySnapshot(
            revision: 1,
            generatedAt: base,
            songs: songs,
            playlists: playlists,
            folders: [],
            favoriteSongIDs: favorites,
            savedAlbums: albums,
            savedArtists: artists,
            recentlyPlayed: history,
            playbackPreferences: WSEPlaybackPreferences(),
            libraryPreferences: [:]
        ).normalized()
    }

    private func median(_ samples: [Double]) -> Double {
        let sorted = samples.sorted()
        return sorted[sorted.count / 2]
    }

    private func milliseconds(_ seconds: Double) -> String {
        String(format: "%.1f", seconds * 1000)
    }

    func testSnapshotPipelineBenchmarks() throws {
        let sizes = [100, 500, 1_000, 2_500, 5_000, 10_000]
        var report: [String] = ["size\tjsonKB\tcompressedKB\tencodeMs\tcompressMs\tbuildMs\tdecodeMs"]
        for size in sizes {
            let library = makeLibrary(songCount: size)

            var encodeSamples: [Double] = []
            var compressSamples: [Double] = []
            var jsonSize = 0
            var compressedSize = 0
            for _ in 0..<3 {
                let encodeStart = Date()
                let json = try WSECodec.encode(library)
                encodeSamples.append(Date().timeIntervalSince(encodeStart))
                jsonSize = json.count
                let compressStart = Date()
                let compressed = try WSECompression.compressData(json, algorithm: .lzfse)
                compressSamples.append(Date().timeIntervalSince(compressStart))
                compressedSize = compressed.count
            }

            var buildSamples: [Double] = []
            var bundle: WSESnapshotBundle?
            for _ in 0..<3 {
                let start = Date()
                bundle = try WSESnapshotBuilder.build(
                    snapshot: library,
                    accountScope: "bench",
                    sourceDeviceID: "iphone",
                    destinationDeviceID: "watch",
                    segmentBytes: 64 * 1024 * 1024
                )
                buildSamples.append(Date().timeIntervalSince(start))
            }
            let built = try XCTUnwrap(bundle)
            XCTAssertEqual(built.manifest.recordCounts.songs, size)
            XCTAssertEqual(built.manifest.segmentCount, 1)

            // Watch-side import path: decompress + JSON decode + normalize.
            let policy = WSESnapshotImportPolicy(
                expectedAccountScope: "bench",
                expectedSourceDeviceID: "iphone",
                expectedDestinationDeviceID: "watch"
            )
            var decodeSamples: [Double] = []
            for _ in 0..<3 {
                let start = Date()
                let decoded = try WSESnapshotImporter.decode(
                    compressedData: built.compressedData,
                    manifest: built.manifest,
                    policy: policy
                )
                decodeSamples.append(Date().timeIntervalSince(start))
                XCTAssertEqual(decoded.songs.count, size)
            }

            report.append([
                "\(size)",
                "\(jsonSize / 1024)",
                "\(compressedSize / 1024)",
                milliseconds(median(encodeSamples)),
                milliseconds(median(compressSamples)),
                milliseconds(median(buildSamples)),
                milliseconds(median(decodeSamples))
            ].joined(separator: "\t"))
        }
        print("SNAPSHOT-BENCHMARK\n" + report.joined(separator: "\n"))
    }
}
