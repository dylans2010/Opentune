import XCTest
import WatchFaceKitCore

final class WFKPackageAndCodecTests: XCTestCase {
    private func makeDesign() throws -> WFKWatchFace {
        let template = try XCTUnwrap(WFKPresetCatalog.template(id: "com.listenify.face.focus"))
        return WFKWatchFace(
            name: "My Focus",
            templateID: template.id,
            style: template.preview.style,
            complications: [WFKComplicationAssignment(slot: .inline, kind: .nowPlaying)]
        )
    }

    private func makeTemporaryDirectory() throws -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("wfk-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    func testDesignRoundTripThroughCodec() throws {
        let design = try makeDesign()
        let data = try WFKDesignCodec.encodeDesign(design)
        let decoded = try WFKDesignCodec.decodeDesign(from: data)
        XCTAssertEqual(decoded.id, design.id)
        XCTAssertEqual(decoded.name, design.name)
        XCTAssertEqual(decoded.templateID, design.templateID)
        XCTAssertEqual(decoded.style, design.style)
        XCTAssertEqual(decoded.complications, design.complications)
        XCTAssertEqual(decoded.schemaVersion, WFKConstants.schemaVersion)
    }

    func testDesignDecodeRejectsFutureSchemaAndGarbage() {
        let future = Data(#"{"schemaVersion":99,"name":"Future Face"}"#.utf8)
        XCTAssertThrowsError(try WFKDesignCodec.decodeDesign(from: future))
        XCTAssertThrowsError(try WFKDesignCodec.decodeDesign(from: Data("not json".utf8)))
        XCTAssertEqual(WFKDesignCodec.schemaVersion(in: Data(#"{"schemaVersion":7}"#.utf8)), 7)
        XCTAssertNil(WFKDesignCodec.schemaVersion(in: Data("nope".utf8)))
    }

    func testSanitizedCopyForSharingRemovesPrivateAndNativeClaims() throws {
        var design = try makeDesign()
        design.isFavorite = true
        design.syncState = .pending
        design.style.palette.isAutomatic = true
        design.style.artwork.source = .customImage(assetID: "asset-1")
        design.style.artwork.reference = WFKArtworkReference(
            id: "art",
            title: "Cover",
            subtitle: "Artist",
            remoteURLString: "https://example.com/cover.jpg",
            localFileName: "wfk-cover.jpg",
            rights: .thirdPartyArtwork,
            sourceDescription: "Library"
        )
        design.compatibility = WFKCompatibilityMetadata(
            renderingMode: .nativeSystemFace,
            validatedModelIdentifiers: ["Watch5,9"],
            nativeTemplateIdentifier: "native-1"
        )

        let sanitized = design.sanitizedCopyForSharing(issuedAt: Date(timeIntervalSince1970: 1_800_000_000))
        XCTAssertFalse(sanitized.isFavorite)
        XCTAssertEqual(sanitized.syncState, .localOnly)
        XCTAssertEqual(sanitized.compatibility.renderingMode, .inAppSimulated)
        XCTAssertNil(sanitized.compatibility.nativeTemplateIdentifier)
        XCTAssertTrue(sanitized.compatibility.validatedModelIdentifiers.isEmpty)
        XCTAssertEqual(sanitized.style.palette.isAutomatic, false)
        XCTAssertNil(sanitized.style.artwork.reference?.remoteURLString)
        // Third-party artwork is never redistributed: the local file is dropped.
        XCTAssertNil(sanitized.style.artwork.reference?.localFileName)
        XCTAssertNil(sanitized.style.artwork.reference?.sourceDescription)
        XCTAssertEqual(sanitized.name, "My Focus")
        XCTAssertEqual(sanitized.templateName, "Listenify Focus")
    }

    func testSharePackageRoundTripAndRejection() throws {
        let design = try makeDesign().sanitizedCopyForSharing()
        let package = WFKDesignSharePackage(design: design)
        let encoded = try WFKDesignCodec.encodeSharePackage(package)
        let decoded = try WFKDesignCodec.decodeSharePackage(from: encoded)
        XCTAssertEqual(decoded.formatIdentifier, WFKConstants.designFormatIdentifier)
        XCTAssertEqual(decoded.schemaVersion, WFKDesignSharePackage.currentSchemaVersion)
        XCTAssertEqual(decoded.design.id, design.id)
        XCTAssertEqual(decoded.design.templateID, design.templateID)
        XCTAssertThrowsError(try WFKDesignCodec.decodeSharePackage(from: Data("{\"formatIdentifier\":\"other\"}".utf8)))
        XCTAssertThrowsError(try WFKDesignCodec.decodeSharePackage(from: Data("garbage".utf8)))
    }

    func testSafeFileNames() {
        XCTAssertTrue(WFKPackageValidator.isSafeFileName("wfk-art.jpg"))
        XCTAssertTrue(WFKPackageValidator.isSafeFileName("listenify-modular.watchface"))
        XCTAssertFalse(WFKPackageValidator.isSafeFileName("../secret.json"))
        XCTAssertFalse(WFKPackageValidator.isSafeFileName("folder/file.jpg"))
        XCTAssertFalse(WFKPackageValidator.isSafeFileName(".."))
        XCTAssertFalse(WFKPackageValidator.isSafeFileName("."))
        XCTAssertFalse(WFKPackageValidator.isSafeFileName(".hidden"))
        XCTAssertFalse(WFKPackageValidator.isSafeFileName(""))
        XCTAssertFalse(WFKPackageValidator.isSafeFileName("name with spaces.jpg"))
        XCTAssertFalse(WFKPackageValidator.isSafeFileName(String(repeating: "a", count: 200)))
        XCTAssertEqual(WFKPackageValidator.safeFileName(from: "Listenify-Modular", fallbackExtension: "watchface"), "Listenify-Modular.watchface")
        XCTAssertNil(WFKPackageValidator.safeFileName(from: "bad name", fallbackExtension: "watchface"))
    }

    func testNativeWatchFaceValidationRules() throws {
        let directory = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }

        let valid = directory.appendingPathComponent("valid.watchface")
        try Data("placeholder-package-bytes".utf8).write(to: valid)
        let validated = try WFKPackageValidator.validateNativeWatchFace(at: valid)
        XCTAssertEqual(validated.fileName, "valid.watchface")
        XCTAssertGreaterThan(validated.fileSizeBytes, 0)

        let empty = directory.appendingPathComponent("empty.watchface")
        try Data().write(to: empty)
        XCTAssertThrowsError(try WFKPackageValidator.validateNativeWatchFace(at: empty))

        let wrongExtension = directory.appendingPathComponent("face.txt")
        try Data("text".utf8).write(to: wrongExtension)
        XCTAssertThrowsError(try WFKPackageValidator.validateNativeWatchFace(at: wrongExtension))

        XCTAssertThrowsError(try WFKPackageValidator.validateNativeWatchFace(at: directory.appendingPathComponent("missing.watchface")))
        XCTAssertThrowsError(try WFKPackageValidator.validateNativeWatchFace(at: URL(string: "https://example.com/face.watchface")!))
    }

    func testReadDesignShareFileAndLimits() throws {
        let directory = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }

        let design = try makeDesign().sanitizedCopyForSharing()
        let packageData = try WFKDesignCodec.encodeSharePackage(WFKDesignSharePackage(design: design))
        let url = directory.appendingPathComponent("face.listenifyface")
        try packageData.write(to: url)
        let package = try WFKPackageValidator.readDesignShareFile(at: url)
        XCTAssertEqual(package.design.id, design.id)

        let wrongExtension = directory.appendingPathComponent("face.json")
        try packageData.write(to: wrongExtension)
        XCTAssertThrowsError(try WFKPackageValidator.readDesignShareFile(at: wrongExtension))

        let corrupt = directory.appendingPathComponent("corrupt.listenifyface")
        try Data("not a design".utf8).write(to: corrupt)
        XCTAssertThrowsError(try WFKPackageValidator.readDesignShareFile(at: corrupt))

        let empty = directory.appendingPathComponent("empty.listenifyface")
        try Data().write(to: empty)
        XCTAssertThrowsError(try WFKPackageValidator.readDesignShareFile(at: empty))

        let huge = Data(repeating: 0x41, count: WFKConstants.maxDesignFileBytes + 1)
        let hugeURL = directory.appendingPathComponent("huge.listenifyface")
        try huge.write(to: hugeURL)
        XCTAssertThrowsError(try WFKPackageValidator.readDesignShareFile(at: hugeURL))
    }

    func testOutboxCodecRoundTripAndBounding() throws {
        let entry = WFKOutboxEntry(
            operation: .upsertDesign,
            designID: "design-1",
            templateID: "com.listenify.face.focus",
            attempts: 2,
            payload: Data([1, 2, 3, 4])
        )
        let encoded = try XCTUnwrap(WFKOutboxCodec.encode(WFKOutboxDocument(entries: [entry])))
        let decoded = WFKOutboxCodec.decode(from: encoded)
        XCTAssertEqual(decoded.entries.count, 1)
        XCTAssertEqual(decoded.entries.first?.id, entry.id)
        XCTAssertEqual(decoded.entries.first?.operation, .upsertDesign)
        XCTAssertEqual(decoded.entries.first?.designID, "design-1")
        XCTAssertEqual(decoded.entries.first?.payload, Data([1, 2, 3, 4]))
        XCTAssertEqual(decoded.entries.first?.attempts, 2)

        let many = (0..<(WFKOutboxCodec.maximumEntries + 50)).map { index in
            WFKOutboxEntry(operation: .settings, payload: Data("\(index)".utf8))
        }
        let bounded = try XCTUnwrap(WFKOutboxCodec.encode(WFKOutboxDocument(entries: many)))
        let boundedDecoded = WFKOutboxCodec.decode(from: bounded)
        XCTAssertEqual(boundedDecoded.entries.count, WFKOutboxCodec.maximumEntries)
        XCTAssertEqual(boundedDecoded.entries.last?.payload, Data("\(WFKOutboxCodec.maximumEntries + 49)".utf8))

        XCTAssertEqual(WFKOutboxCodec.decode(from: Data("garbage".utf8)), WFKOutboxDocument.empty)
    }

    func testDesignStoreDocumentRoundTrip() throws {
        let design = try makeDesign()
        let document = WFKDesignStoreDocument(designs: [design], nativeTemplates: [])
        let data = try WFKDesignStoreCodec.encode(document)
        let decoded = try WFKDesignStoreCodec.decode(from: data)
        XCTAssertEqual(decoded.designs.count, 1)
        XCTAssertEqual(decoded.designs.first?.id, design.id)
        XCTAssertEqual(decoded.designs.first?.name, design.name)
        XCTAssertTrue(decoded.nativeTemplates.isEmpty)
        XCTAssertThrowsError(try WFKDesignStoreCodec.decode(from: Data("garbage".utf8)))
        XCTAssertThrowsError(try WFKDesignStoreCodec.decode(from: Data(#"{"schemaVersion":99,"designs":[]}"#.utf8)))
    }
}
