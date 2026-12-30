import Foundation
import XCTest
@testable import WatchLibraryReplication

/// Deterministic fixtures shared by the WatchLibraryReplication tests.
enum WLREFixtures {
    static let accountID = "acct-test"
    static let watchID = "watch-test"
    static let phoneID = "phone-test"
    static let revision: Int64 = 7

    static func sha(_ text: String) -> String {
        WLREDigest.sha256Hex(of: Data(text.utf8))
    }

    /// Generates deterministic track and audio-asset records. Every
    /// `sharedEvery`-th track reuses the previous track's audio asset so
    /// content deduplication can be exercised.
    static func records(
        trackCount: Int,
        sharedEvery: Int = 0,
        playlists: Int = 0,
        accountID: String = WLREFixtures.accountID
    ) -> [WLRELibraryEntityRecord] {
        var result: [WLRELibraryEntityRecord] = []
        result.reserveCapacity(trackCount * 2 + playlists * 32 + 16)
        var lastAsset: (id: String, sha: String, bytes: Int64, format: String)?
        for index in 0..<max(0, trackCount) {
            let trackID = "track-\(index)"
            let reuse = sharedEvery > 0 && index > 0 && index % sharedEvery == 0
            let assetID: String
            let digest: String
            let bytes: Int64
            let format: String
            if reuse, let last = lastAsset {
                assetID = last.id
                digest = last.sha
                bytes = last.bytes
                format = last.format
            } else {
                let identity = WLREAssetIdentityResolver.resolve(
                    providerID: "listenify",
                    sourceID: trackID,
                    format: "m4a",
                    explicitVersion: "1",
                    contentDigest: nil
                )
                assetID = identity.assetID
                digest = sha("audio-\(accountID)-\(trackID)")
                bytes = Int64(1_000 + (index % 97) * 13)
                format = identity.format
                lastAsset = (assetID, digest, bytes, format)
            }
            result.append(WLRELibraryEntityRecord(
                entityType: .track,
                entityID: trackID,
                title: "Song \(index)",
                artist: "Artist \(index % 11)",
                album: "Album \(index % 23)",
                durationMs: 180_000,
                providerID: "listenify",
                isExplicit: false,
                trackID: trackID
            ))
            result.append(WLRELibraryEntityRecord(
                entityType: .audioAsset,
                entityID: assetID,
                title: "Song \(index)",
                trackID: trackID,
                assetID: assetID,
                assetVersion: "1",
                assetFormat: format,
                eligibility: .eligibleRemote,
                byteCount: bytes,
                sha256: digest
            ))
        }
        if trackCount > 0 {
            for playlist in 0..<max(0, playlists) {
                let playlistID = "playlist-\(playlist)"
                result.append(WLRELibraryEntityRecord(
                    entityType: .playlist,
                    entityID: playlistID,
                    title: "Playlist \(playlist)"
                ))
                let memberCount = min(trackCount, 25)
                for position in 0..<memberCount {
                    let trackID = "track-\((position + playlist) % trackCount)"
                    result.append(WLRELibraryEntityRecord(
                        entityType: .playlistEntry,
                        entityID: "\(playlistID)|\(position)|\(trackID)",
                        parentID: playlistID,
                        position: position,
                        trackID: trackID,
                        playlists: [playlistID]
                    ))
                }
            }
        }
        return result
    }

    static func envelope(
        kind: WLREMessageKind,
        operationID: UUID = UUID(),
        accountID: String = WLREFixtures.accountID,
        targetDeviceID: String = WLREFixtures.watchID,
        manifestID: UUID? = nil,
        assetID: String? = nil,
        assetVersion: String? = nil,
        expectedByteCount: Int64? = nil,
        sha256: String? = nil,
        pageIndex: Int? = nil,
        payload: Data? = nil
    ) -> WLRETransportEnvelope {
        WLRETransportEnvelope(
            operationID: operationID,
            replicationSessionID: UUID(),
            accountID: accountID,
            targetDeviceID: targetDeviceID,
            manifestID: manifestID,
            assetID: assetID,
            assetVersion: assetVersion,
            payloadKind: kind,
            expectedByteCount: expectedByteCount,
            sha256: sha256,
            pageIndex: pageIndex,
            payload: payload
        )
    }

    static func makeTemporaryDirectory(_ name: String = "wlre-tests") throws -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("\(name)-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }
}

extension XCTestCase {
    /// Asserts that `expression` throws the given error, or any error when nil.
    func assertThrows<T>(_ expression: @autoclosure () throws -> T, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertThrowsError(try expression(), file: file, line: line)
    }
}
