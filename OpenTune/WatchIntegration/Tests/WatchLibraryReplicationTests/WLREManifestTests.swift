import XCTest
@testable import WatchLibraryReplication

final class WLREManifestTests: XCTestCase {
    // MARK: - Helpers

    private func build(
        records: [WLRELibraryEntityRecord],
        manifestID: UUID = UUID(),
        revision: Int64 = WLREFixtures.revision,
        pageMaximumRecords: Int = WLREConstants.manifestPageMaximumRecords,
        pageTargetBytes: Int = WLREConstants.manifestPageTargetBytes
    ) throws -> (root: WLREManifestRoot, pages: [(page: WLREManifestPage, data: Data)]) {
        let builder = WLREManifestBuilder(
            manifestID: manifestID,
            accountID: WLREFixtures.accountID,
            targetDeviceID: WLREFixtures.watchID,
            libraryRevision: revision,
            createdAt: Date(timeIntervalSince1970: 1_700_000_000),
            pageTargetBytes: pageTargetBytes,
            pageMaximumRecords: pageMaximumRecords
        )
        var pages: [(page: WLREManifestPage, data: Data)] = []
        for record in records {
            try builder.append(record) { page, data in
                pages.append((page, data))
            }
        }
        let root = try builder.finish { page, data in
            pages.append((page, data))
        }
        return (root, pages)
    }

    // MARK: - Builder and pagination

    func testEmptyLibraryProducesValidRootWithoutPages() throws {
        let result = try build(records: [])
        XCTAssertTrue(result.pages.isEmpty)
        XCTAssertEqual(result.root.expectedEntityCount, 0)
        XCTAssertEqual(result.root.expectedUniqueAssetCount, 0)
        XCTAssertEqual(result.root.expectedPageCount, 0)
        XCTAssertEqual(result.root.expectedPlaylistCount, 0)
        XCTAssertEqual(result.root.expectedEligibleAudioBytes, 0)
        XCTAssertNoThrow(try WLREManifestAssembler.validate(root: result.root, expectedAccountID: WLREFixtures.accountID, expectedDeviceID: WLREFixtures.watchID))
        XCTAssertTrue(WLREManifestAssembler.missingPages(root: result.root, received: []).isEmpty)
        XCTAssertTrue(WLREManifestAssembler.desiredAssets(from: []).isEmpty)
    }

    func testSingleTrackManifest() throws {
        let records = WLREFixtures.records(trackCount: 1)
        let result = try build(records: records)
        XCTAssertEqual(result.root.expectedEntityCount, 2)
        XCTAssertEqual(result.root.expectedUniqueAssetCount, 1)
        XCTAssertEqual(result.root.expectedPageCount, result.pages.count)
        var entities: [WLRELibraryEntityRecord] = []
        for (page, data) in result.pages {
            let decoded = try WLREManifestAssembler.decodeAndValidatePage(
                data: data,
                expectedManifestID: result.root.manifestID,
                expectedRevision: WLREFixtures.revision,
                expectedDigest: page.digest
            )
            try WLREManifestAssembler.validate(page: decoded, against: result.root)
            entities.append(contentsOf: decoded.records)
        }
        XCTAssertEqual(entities.count, 2)
        XCTAssertEqual(WLREManifestAssembler.desiredAssets(from: entities).count, 1)
    }

    func testPaginationForSmallLibrariesWithPlaylists() throws {
        for trackCount in [10, 100] {
            let records = WLREFixtures.records(trackCount: trackCount, sharedEvery: 7, playlists: 4)
            // Shared audio assets appear under several tracks but the builder
            // accepts each canonical key once, so the entity count is smaller
            // than the raw fixture count.
            let uniqueAssets = Set(records.filter { $0.entityType == .audioAsset }.compactMap(\.assetID))
            let expectedEntityCount = trackCount + uniqueAssets.count + 4 * (1 + min(trackCount, 25))
            let result = try build(records: records)
            XCTAssertEqual(result.root.expectedEntityCount, expectedEntityCount)
            XCTAssertEqual(result.root.expectedPageCount, result.pages.count)
            XCTAssertEqual(result.root.expectedPlaylistCount, 4)

            var received = Set<Int>()
            var entities: [WLRELibraryEntityRecord] = []
            for (page, data) in result.pages {
                XCTAssertLessThanOrEqual(page.recordCount, WLREConstants.manifestPageMaximumRecords)
                XCTAssertEqual(page.recordCount, page.records.count)
                XCTAssertEqual(page.manifestID, result.root.manifestID)
                XCTAssertEqual(page.libraryRevision, WLREFixtures.revision)
                XCTAssertTrue(received.insert(page.pageIndex).inserted, "Duplicate page index \(page.pageIndex)")
                let decoded = try WLREManifestAssembler.decodeAndValidatePage(
                    data: data,
                    expectedManifestID: result.root.manifestID,
                    expectedRevision: WLREFixtures.revision,
                    expectedDigest: nil
                )
                try WLREManifestAssembler.validate(page: decoded, against: result.root)
                entities.append(contentsOf: decoded.records)
            }
            XCTAssertTrue(WLREManifestAssembler.missingPages(root: result.root, received: received).isEmpty)
            XCTAssertEqual(received.count, result.root.expectedPageCount)
            XCTAssertEqual(entities.count, expectedEntityCount)

            // Duplicate references to one asset collapse to one desired asset,
            // while every logical track keeps its own row.
            XCTAssertEqual(result.root.expectedUniqueAssetCount, uniqueAssets.count)
            let desired = WLREManifestAssembler.desiredAssets(from: entities)
            XCTAssertEqual(Set(desired.map { "\($0.assetID)|\($0.assetVersion)" }).count, uniqueAssets.count)
            XCTAssertLessThan(uniqueAssets.count, trackCount, "Deduplication fixture should share assets")
        }
    }

    func testPagesHaveDeterministicEncoding() throws {
        let manifestID = UUID()
        let records = WLREFixtures.records(trackCount: 40, playlists: 2)
        let first = try build(records: records, manifestID: manifestID)
        let second = try build(records: records, manifestID: manifestID)
        XCTAssertEqual(first.root, second.root)
        XCTAssertEqual(first.pages.map(\.data), second.pages.map(\.data))
    }

    func testBuilderSkipsDuplicateRecords() throws {
        let records = WLREFixtures.records(trackCount: 3)
        let doubled = records + records
        let result = try build(records: doubled)
        XCTAssertEqual(result.root.expectedEntityCount, records.count)
    }

    // MARK: - Large logical libraries (no artificial song-count limit)

    func testTenThousandTrackLibrary() throws {
        try runLargeLibrary(trackCount: 10_000, sharedEvery: 5, playlists: 25)
    }

    func testFiftyThousandTrackLibrary() throws {
        try runLargeLibrary(trackCount: 50_000, sharedEvery: 11, playlists: 50)
    }

    private func runLargeLibrary(trackCount: Int, sharedEvery: Int, playlists: Int) throws {
        // Generate and feed records in chunks so the test itself never holds
        // several copies of the whole library, mirroring the streamed builder.
        let manifestID = UUID()
        let builder = WLREManifestBuilder(
            manifestID: manifestID,
            accountID: WLREFixtures.accountID,
            targetDeviceID: WLREFixtures.watchID,
            libraryRevision: WLREFixtures.revision
        )
        var pageCount = 0
        var totalRecords = 0
        var maximumRecordsOnPage = 0
        var pageDigestsByIndex: [Int: String] = [:]
        let emit: (WLREManifestPage, Data) throws -> Void = { page, data in
            // Every page is validated immediately and then released.
            let decoded = try WLREManifestAssembler.decodeAndValidatePage(
                data: data,
                expectedManifestID: manifestID,
                expectedRevision: WLREFixtures.revision,
                expectedDigest: nil
            )
            XCTAssertEqual(decoded.recordCount, page.recordCount)
            XCTAssertLessThanOrEqual(decoded.recordCount, WLREConstants.manifestPageMaximumRecords)
            pageCount += 1
            totalRecords += page.recordCount
            maximumRecordsOnPage = max(maximumRecordsOnPage, page.recordCount)
            pageDigestsByIndex[page.pageIndex] = page.digest
        }
        let chunkSize = 2_000
        var produced = 0
        var lastAsset: (id: String, sha: String, bytes: Int64)?
        var playlistRecords: [WLRELibraryEntityRecord] = []
        for playlist in 0..<playlists {
            let playlistID = "playlist-\(playlist)"
            playlistRecords.append(WLRELibraryEntityRecord(entityType: .playlist, entityID: playlistID, title: "Playlist \(playlist)"))
        }
        for record in playlistRecords { try builder.append(record, emit: emit) }
        while produced < trackCount {
            let upper = min(trackCount, produced + chunkSize)
            let chunk = WLREFixtures.records(trackCount: upper, sharedEvery: sharedEvery, playlists: 0)
            // Feed only the records for the new range (track + asset pairs).
            for index in produced..<upper {
                let track = chunk[index * 2]
                let asset = chunk[index * 2 + 1]
                try builder.append(track, emit: emit)
                try builder.append(asset, emit: emit)
                lastAsset = (asset.assetID ?? "", asset.sha256 ?? "", asset.byteCount ?? 0)
            }
            produced = upper
        }
        _ = lastAsset
        // Playlist entries are generated in bounded batches.
        for playlist in 0..<playlists {
            let playlistID = "playlist-\(playlist)"
            let memberCount = min(trackCount, 200)
            for position in 0..<memberCount {
                let trackID = "track-\((position + playlist) % trackCount)"
                try builder.append(WLRELibraryEntityRecord(
                    entityType: .playlistEntry,
                    entityID: "\(playlistID)|\(position)|\(trackID)",
                    parentID: playlistID,
                    position: position,
                    trackID: trackID,
                    playlists: [playlistID]
                ), emit: emit)
            }
        }
        let root = try builder.finish(emit: emit)
        let uniqueAssetCount = trackCount - ((trackCount - 1) / sharedEvery)
        XCTAssertEqual(root.expectedEntityCount, trackCount + uniqueAssetCount + playlists + playlists * min(trackCount, 200))
        XCTAssertEqual(totalRecords, root.expectedEntityCount)
        XCTAssertEqual(pageCount, root.expectedPageCount)
        XCTAssertEqual(root.pageIndex.count, pageCount)
        XCTAssertTrue(root.pageIndex.allSatisfy { pageDigestsByIndex[$0.pageIndex] == $0.digest })
        XCTAssertEqual(root.expectedUniqueAssetCount, uniqueAssetCount)
        XCTAssertGreaterThan(pageCount, 1)
        XCTAssertLessThanOrEqual(maximumRecordsOnPage, WLREConstants.manifestPageMaximumRecords)
        XCTAssertNoThrow(try WLREManifestAssembler.validate(root: root, expectedAccountID: WLREFixtures.accountID, expectedDeviceID: WLREFixtures.watchID))
    }

    // MARK: - Tamper detection

    func testTamperedPageIsRejected() throws {
        let result = try build(records: WLREFixtures.records(trackCount: 12))
        guard let page = result.pages.first else { return XCTFail("Expected at least one page") }
        var object = try XCTUnwrap(JSONSerialization.jsonObject(with: page.data) as? [String: Any])
        object["digest"] = WLREFixtures.sha("tampered")
        let tampered = try JSONSerialization.data(withJSONObject: object)
        XCTAssertThrowsError(try WLREManifestAssembler.decodeAndValidatePage(
            data: tampered,
            expectedManifestID: result.root.manifestID,
            expectedRevision: nil,
            expectedDigest: nil
        ))

        // Record payload tampering with the original digest fails too.
        var payloadTamper = try XCTUnwrap(JSONSerialization.jsonObject(with: page.data) as? [String: Any])
        payloadTamper["recordCount"] = page.page.recordCount + 1
        let countTampered = try JSONSerialization.data(withJSONObject: payloadTamper)
        XCTAssertThrowsError(try WLREManifestAssembler.decodeAndValidatePage(
            data: countTampered,
            expectedManifestID: result.root.manifestID,
            expectedRevision: nil,
            expectedDigest: nil
        ))
    }

    func testPageValidationRejectsWrongManifestRevisionAndDigest() throws {
        let result = try build(records: WLREFixtures.records(trackCount: 5))
        let page = try XCTUnwrap(result.pages.first)
        XCTAssertThrowsError(try WLREManifestAssembler.decodeAndValidatePage(data: page.data, expectedManifestID: UUID(), expectedRevision: nil, expectedDigest: nil))
        XCTAssertThrowsError(try WLREManifestAssembler.decodeAndValidatePage(data: page.data, expectedManifestID: result.root.manifestID, expectedRevision: WLREFixtures.revision + 1, expectedDigest: nil))
        XCTAssertThrowsError(try WLREManifestAssembler.decodeAndValidatePage(data: page.data, expectedManifestID: result.root.manifestID, expectedRevision: nil, expectedDigest: WLREFixtures.sha("other")))
        XCTAssertNoThrow(try WLREManifestAssembler.validate(page: page.page, against: result.root))
    }

    func testRootValidationRejectsOtherAccountOrDevice() throws {
        let result = try build(records: WLREFixtures.records(trackCount: 2))
        XCTAssertThrowsError(try WLREManifestAssembler.validate(root: result.root, expectedAccountID: "someone-else", expectedDeviceID: WLREFixtures.watchID))
        XCTAssertThrowsError(try WLREManifestAssembler.validate(root: result.root, expectedAccountID: WLREFixtures.accountID, expectedDeviceID: "old-watch"))
        XCTAssertThrowsError(try WLREManifestAssembler.validate(root: result.root, expectedAccountID: nil, expectedDeviceID: WLREFixtures.watchID))
    }

    func testRootDigestChangesWhenAnyRootFieldChanges() throws {
        let records = WLREFixtures.records(trackCount: 4)
        let manifestID = UUID()
        let first = try build(records: records, manifestID: manifestID)
        let second = try build(records: records, manifestID: manifestID, revision: WLREFixtures.revision + 1)
        XCTAssertNotEqual(first.root.rootDigest, second.root.rootDigest)
        var mutated = first.root
        mutated.libraryRevision += 1
        XCTAssertThrowsError(try WLREManifestAssembler.validate(root: mutated, expectedAccountID: nil, expectedDeviceID: WLREFixtures.watchID))
    }

    // MARK: - Asset identity

    func testAssetIdentityIsStableAndContentAddressed() {
        let first = WLREAssetIdentityResolver.resolve(providerID: "listenify", sourceID: "vid-1", format: "m4a", explicitVersion: "1", contentDigest: nil)
        let again = WLREAssetIdentityResolver.resolve(providerID: "listenify", sourceID: "vid-1", format: ".M4A", explicitVersion: "1", contentDigest: nil)
        XCTAssertEqual(first, again)
        XCTAssertEqual(first.version, "1")
        XCTAssertEqual(first.format, "m4a")

        let otherSource = WLREAssetIdentityResolver.resolve(providerID: "listenify", sourceID: "vid-2", format: "m4a", explicitVersion: "1", contentDigest: nil)
        XCTAssertNotEqual(first.assetID, otherSource.assetID)

        let otherProvider = WLREAssetIdentityResolver.resolve(providerID: "local", sourceID: "vid-1", format: "m4a", explicitVersion: "1", contentDigest: nil)
        XCTAssertNotEqual(first.assetID, otherProvider.assetID)

        let otherFormat = WLREAssetIdentityResolver.resolve(providerID: "listenify", sourceID: "vid-1", format: "mp3", explicitVersion: "1", contentDigest: nil)
        XCTAssertNotEqual(first.assetID, otherFormat.assetID)

        let contentVersioned = WLREAssetIdentityResolver.resolve(providerID: "listenify", sourceID: "vid-1", format: "m4a", explicitVersion: nil, contentDigest: WLREFixtures.sha("bytes"))
        XCTAssertNotEqual(contentVersioned.version, "1")
        XCTAssertEqual(contentVersioned.assetID, first.assetID, "Content version changes the version, not the logical asset identity")
    }

    func testDesiredAssetDigestIsOrderIndependent() throws {
        let records = WLREFixtures.records(trackCount: 20, sharedEvery: 4)
        let forward = try build(records: records)
        let backward = try build(records: Array(records.reversed()))
        XCTAssertEqual(forward.root.desiredAssetDigest, backward.root.desiredAssetDigest)
        XCTAssertEqual(forward.root.rootDigest, backward.root.rootDigest)
    }

    func testManifestBuilderRejectsAppendAfterFinish() throws {
        let builder = WLREManifestBuilder(
            manifestID: UUID(),
            accountID: WLREFixtures.accountID,
            targetDeviceID: WLREFixtures.watchID,
            libraryRevision: 1
        )
        _ = try builder.finish()
        XCTAssertThrowsError(try builder.append(WLRELibraryEntityRecord(entityType: .track, entityID: "t1")))
        XCTAssertThrowsError(try builder.finish())
    }
}
