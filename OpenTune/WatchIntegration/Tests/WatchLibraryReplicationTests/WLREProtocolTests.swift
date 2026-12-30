import XCTest
@testable import WatchLibraryReplication

final class WLREProtocolTests: XCTestCase {
    private let context = WLREValidationContext(
        now: Date(),
        localDeviceID: WLREFixtures.watchID,
        accountID: WLREFixtures.accountID
    )

    func testValidEnvelopePassesValidation() throws {
        let envelope = WLREFixtures.envelope(kind: .libraryReceipt, payload: Data("receipt".utf8))
        XCTAssertNoThrow(try envelope.validate(context))
        XCTAssertEqual(envelope.kind, .libraryReceipt)
        XCTAssertEqual(envelope.protocolVersion, WLREConstants.protocolVersion)
    }

    func testEnvelopeRejectsUnsupportedProtocolVersion() {
        var envelope = WLREFixtures.envelope(kind: .libraryReceipt)
        envelope.protocolVersion = WLREConstants.protocolVersion + 1
        XCTAssertThrowsError(try envelope.validate(context)) { error in
            XCTAssertEqual(error as? WLREProtocolError, .unsupportedProtocolVersion(WLREConstants.protocolVersion + 1))
        }
    }

    func testEnvelopeRejectsWrongAccountAndDevice() {
        let otherAccount = WLREFixtures.envelope(kind: .libraryReceipt, accountID: "other-account")
        XCTAssertThrowsError(try otherAccount.validate(context)) { error in
            XCTAssertEqual(error as? WLREProtocolError, .accountMismatch)
        }
        let otherDevice = WLREFixtures.envelope(kind: .libraryReceipt, targetDeviceID: "old-watch")
        XCTAssertThrowsError(try otherDevice.validate(context)) { error in
            XCTAssertEqual(error as? WLREProtocolError, .deviceMismatch(expected: WLREFixtures.watchID, actual: "old-watch"))
        }
    }

    func testEnvelopeRejectsPathTraversalAndInvalidIdentifiers() {
        var traversal = WLREFixtures.envelope(kind: .libraryAudioAsset, assetID: "../../etc/passwd")
        XCTAssertThrowsError(try traversal.validate(context)) { error in
            XCTAssertEqual(error as? WLREProtocolError, .invalidAssetIdentifier("../../etc/passwd"))
        }
        traversal = WLREFixtures.envelope(kind: .libraryAudioAsset, assetID: "safe-asset", assetVersion: "../v1")
        XCTAssertThrowsError(try traversal.validate(context))
    }

    func testEnvelopeRejectsInvalidDigestAndNegativeByteCount() {
        let badDigest = WLREFixtures.envelope(kind: .libraryAudioAsset, sha256: "not-a-sha256")
        XCTAssertThrowsError(try badDigest.validate(context))

        let negative = WLREFixtures.envelope(kind: .libraryAudioAsset, expectedByteCount: -5)
        XCTAssertThrowsError(try negative.validate(context))
    }

    func testEnvelopeRejectsUnknownPayloadKind() {
        var envelope = WLREFixtures.envelope(kind: .libraryReceipt)
        envelope.payloadKind = "library.pirate"
        XCTAssertNil(envelope.kind)
        XCTAssertThrowsError(try envelope.validate(context))
    }

    func testEnvelopeRejectsOversizedInlinePayload() {
        let huge = Data(repeating: 0x41, count: WLREConstants.maximumMessageBytes + 1)
        let envelope = WLREFixtures.envelope(kind: .libraryManifestPage, payload: huge)
        XCTAssertThrowsError(try envelope.validate(context)) { error in
            XCTAssertEqual(error as? WLREProtocolError, .payloadTooLarge(huge.count))
        }
    }

    func testEnvelopeRejectsNegativePageIndex() {
        let envelope = WLREFixtures.envelope(kind: .libraryManifestPage, pageIndex: -1)
        XCTAssertThrowsError(try envelope.validate(context)) { error in
            XCTAssertEqual(error as? WLREProtocolError, .invalidPageIndex(-1))
        }
    }

    func testEnvelopeCodecRoundTripAndPropertyListCompatibility() throws {
        let original = WLREFixtures.envelope(
            kind: .libraryManifestPage,
            manifestID: UUID(),
            sha256: WLREFixtures.sha("page"),
            pageIndex: 3,
            payload: Data("page-bytes".utf8)
        )
        let encoded = try WLREEnvelopeCodec.encode(original)
        let decoded = try WLREEnvelopeCodec.decode(encoded)
        XCTAssertEqual(decoded.operationID, original.operationID)
        XCTAssertEqual(decoded.manifestID, original.manifestID)
        XCTAssertEqual(decoded.sha256, original.sha256)
        XCTAssertEqual(decoded.pageIndex, 3)
        XCTAssertEqual(decoded.payload, original.payload)

        let userInfo = try WLREEnvelopeCodec.userInfoDictionary(for: original)
        XCTAssertTrue(PropertyListSerialization.propertyList(userInfo, isValidFor: .binary))
        XCTAssertTrue(WLREEnvelopeCodec.isWLREEnvelope(userInfo))
        let fromDictionary = try WLREEnvelopeCodec.envelope(fromDictionary: userInfo)
        XCTAssertEqual(fromDictionary.operationID, original.operationID)

        let metadata = try WLREEnvelopeCodec.fileMetadata(for: original, fileExtension: "M4A")
        XCTAssertTrue(PropertyListSerialization.propertyList(metadata, isValidFor: .binary))
        XCTAssertEqual(metadata[WLREConstants.fileExtensionKey] as? String, "m4a")
        XCTAssertEqual(WLREEnvelopeCodec.envelope(fromFileMetadata: metadata)?.operationID, original.operationID)
    }

    func testSanitizedExtensionNeverAllowsTraversal() {
        XCTAssertEqual(WLREEnvelopeCodec.sanitizedExtension("m4a"), "m4a")
        XCTAssertEqual(WLREEnvelopeCodec.sanitizedExtension(".MP3"), "mp3")
        XCTAssertEqual(WLREEnvelopeCodec.sanitizedExtension("../swift"), "bin")
        XCTAssertEqual(WLREEnvelopeCodec.sanitizedExtension(""), "bin")
        XCTAssertEqual(WLREEnvelopeCodec.sanitizedExtension("toolongextension"), "bin")
    }

    func testIdentifierValidator() {
        XCTAssertTrue(WLREIdentifierValidator.isSafeIdentifier("track-123_abc.m4a"))
        XCTAssertFalse(WLREIdentifierValidator.isSafeIdentifier(""))
        XCTAssertFalse(WLREIdentifierValidator.isSafeIdentifier("../escape"))
        XCTAssertFalse(WLREIdentifierValidator.isSafeIdentifier("a/b"))
        XCTAssertFalse(WLREIdentifierValidator.isSafeIdentifier("a\\b"))
        XCTAssertFalse(WLREIdentifierValidator.isSafeIdentifier("name\nnewline"))
        XCTAssertFalse(WLREIdentifierValidator.isSafeIdentifier(String(repeating: "x", count: 600)))
        XCTAssertFalse(WLREIdentifierValidator.sanitizedComponent("../../x").contains(".."))
        XCTAssertFalse(WLREIdentifierValidator.sanitizedComponent("../../x").contains("/"))
    }

    func testStorageMathNeverOverflows() {
        XCTAssertEqual(WLREStorageMath.addingClamped(Int64.max - 5, 100), Int64.max)
        XCTAssertEqual(WLREStorageMath.addingClamped(10, -50), 10)
        XCTAssertEqual(WLREStorageMath.summingClamped([Int64.max, 10, 10]), Int64.max)
        XCTAssertEqual(WLREStorageMath.summingClamped([1, 2, 3]), 6)
    }

    func testOfflineResolverAlwaysPrefersVerifiedLocalFile() throws {
        let directory = try WLREFixtures.makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let fileURL = directory.appendingPathComponent("track.m4a")
        try Data("audio".utf8).write(to: fileURL)
        let asset = WLREInstalledAsset(
            assetID: "asset-1",
            assetVersion: "1",
            sha256: WLREFixtures.sha("audio"),
            byteCount: 5,
            fileURL: fileURL,
            trackIDs: ["track-1", "track-2"]
        )
        let index = WLREOfflineAvailabilityIndex(assets: [asset])
        let resolution = WLREOfflinePlaybackResolver.resolve(
            trackID: "track-2",
            index: index,
            networkAvailable: true,
            phoneReachable: true,
            allowIndependentStreaming: true,
            remotePlaybackExplicitlyRequested: false,
            streamURL: URL(string: "https://example.invalid/stream")
        )
        XCTAssertEqual(resolution.source, .verifiedLocalFile(fileURL))
        XCTAssertTrue(resolution.isLocal)
        XCTAssertEqual(resolution.assetID, "asset-1")

        let missing = WLREOfflinePlaybackResolver.resolve(
            trackID: "track-unknown",
            index: index,
            networkAvailable: false,
            phoneReachable: true,
            allowIndependentStreaming: false,
            remotePlaybackExplicitlyRequested: false
        )
        XCTAssertEqual(missing.source, .unavailable)
    }

    func testOfflineResolverDoesNotStreamWhenLocalFileWasDeleted() throws {
        let directory = try WLREFixtures.makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let fileURL = directory.appendingPathComponent("gone.m4a")
        try Data("audio".utf8).write(to: fileURL)
        let asset = WLREInstalledAsset(
            assetID: "asset-gone",
            assetVersion: "1",
            sha256: WLREFixtures.sha("audio"),
            byteCount: 5,
            fileURL: fileURL,
            trackIDs: ["track-gone"]
        )
        let index = WLREOfflineAvailabilityIndex(assets: [asset])
        try FileManager.default.removeItem(at: fileURL)
        let resolution = WLREOfflinePlaybackResolver.resolve(
            trackID: "track-gone",
            index: index,
            networkAvailable: true,
            phoneReachable: false,
            allowIndependentStreaming: false,
            remotePlaybackExplicitlyRequested: false
        )
        XCTAssertEqual(resolution.source, .unavailable)
    }

    func testPlaybackAssetLeasesProtectPlayingAssets() {
        let leases = WLREPlaybackAssetLeaseManager()
        let first = leases.acquire(assetID: "asset-1", owner: "player")
        let second = leases.acquire(assetID: "asset-1", owner: "player")
        XCTAssertTrue(leases.isLeased(assetID: "asset-1"))
        leases.release(first)
        XCTAssertTrue(leases.isLeased(assetID: "asset-1"))
        leases.releaseAll(owner: "player")
        XCTAssertFalse(leases.isLeased(assetID: "asset-1"))
        leases.release(second)
        XCTAssertTrue(leases.activeLeases().isEmpty)
    }

    func testPlaybackValidatorDetectsMissingAndSizeMismatch() throws {
        let directory = try WLREFixtures.makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let fileURL = directory.appendingPathComponent("song.m4a")
        try Data("12345".utf8).write(to: fileURL)
        var asset = WLREInstalledAsset(
            assetID: "asset-1",
            assetVersion: "1",
            sha256: WLREFixtures.sha("12345"),
            byteCount: 5,
            fileURL: fileURL,
            trackIDs: ["t1"]
        )
        XCTAssertEqual(WLREOfflinePlaybackValidator.validate(asset, verifyDigest: true), .valid)
        asset.byteCount = 6
        XCTAssertEqual(WLREOfflinePlaybackValidator.validate(asset), .sizeMismatch(expected: 6, actual: 5))
        asset.byteCount = 5
        asset.sha256 = WLREFixtures.sha("different")
        XCTAssertEqual(WLREOfflinePlaybackValidator.validate(asset, verifyDigest: true), .digestMismatch)
        try FileManager.default.removeItem(at: fileURL)
        XCTAssertEqual(WLREOfflinePlaybackValidator.validate(asset), .missingFile)
    }
}
