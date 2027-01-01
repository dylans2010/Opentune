import XCTest
import WatchFaceKitCore

final class WFKNativeTemplateInfrastructureTests: XCTestCase {
    private func makeTemporaryDirectory() throws -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("wfk-native-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    func testSHA256KnownVectors() {
        XCTAssertEqual(
            WFKSHA256.hex(Data()),
            "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855"
        )
        XCTAssertEqual(
            WFKSHA256.hex(Data("abc".utf8)),
            "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad"
        )
        XCTAssertEqual(WFKSHA256.hash(Data("abc".utf8)).count, 32)
        XCTAssertEqual(WFKSHA256.hexString(WFKSHA256.hash(Data("abc".utf8))), WFKSHA256.hex(Data("abc".utf8)))
    }

    func testIntegrityValidatorNormalizesChecksumsAndVerifiesData() {
        let data = Data("exported-watchface-bytes".utf8)
        let checksum = WFKSHA256.hex(data)
        XCTAssertEqual(WFKTemplateIntegrityValidator.normalizeChecksum("  \(checksum.uppercased())\n"), checksum)
        XCTAssertNil(WFKTemplateIntegrityValidator.normalizeChecksum("not-a-checksum"))
        XCTAssertNil(WFKTemplateIntegrityValidator.normalizeChecksum(String(repeating: "a", count: 63)))
        XCTAssertNil(WFKTemplateIntegrityValidator.normalizeChecksum(nil))

        let valid = WFKTemplateIntegrityValidator.verify(data: data, expectedSHA256: checksum, expectedSizeBytes: Int64(data.count))
        XCTAssertTrue(valid.isValid)
        XCTAssertNil(valid.issue)
        XCTAssertEqual(valid.actualSHA256, checksum)

        let mismatch = WFKTemplateIntegrityValidator.verify(data: data, expectedSHA256: String(repeating: "0", count: 64))
        XCTAssertFalse(mismatch.isValid)
        XCTAssertEqual(mismatch.issue, .checksumMismatch)

        let sizeMismatch = WFKTemplateIntegrityValidator.verify(data: data, expectedSHA256: checksum, expectedSizeBytes: Int64(data.count + 1))
        XCTAssertFalse(sizeMismatch.isValid)
        XCTAssertEqual(sizeMismatch.issue, .sizeMismatch)

        XCTAssertEqual(WFKTemplateIntegrityValidator.verify(data: data, expectedSHA256: nil).issue, .checksumMissing)
        XCTAssertEqual(WFKTemplateIntegrityValidator.verify(data: data, expectedSHA256: "zz").issue, .checksumMalformed)
        XCTAssertEqual(WFKTemplateIntegrityValidator.verify(data: Data(), expectedSHA256: checksum).issue, .emptyResource)
    }

    func testIntegrityValidatorFingerprintsFilesAndDirectoriesDeterministically() throws {
        let directory = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }

        let single = directory.appendingPathComponent("Listenify-Modular.watchface")
        let singleBytes = Data("single-file-package".utf8)
        try singleBytes.write(to: single)
        let fingerprint = try WFKTemplateIntegrityValidator.fingerprint(at: single)
        XCTAssertFalse(fingerprint.isDirectory)
        XCTAssertEqual(fingerprint.sha256, WFKSHA256.hex(singleBytes))
        XCTAssertEqual(fingerprint.sizeBytes, Int64(singleBytes.count))
        let verified = WFKTemplateIntegrityValidator.verify(at: single, expectedSHA256: fingerprint.sha256, expectedSizeBytes: fingerprint.sizeBytes)
        XCTAssertTrue(verified.isValid)

        let package = directory.appendingPathComponent("Package.watchface", isDirectory: true)
        let inner = package.appendingPathComponent("nested", isDirectory: true)
        try FileManager.default.createDirectory(at: inner, withIntermediateDirectories: true)
        let fileA = Data("alpha".utf8)
        let fileB = Data("bravo-bytes".utf8)
        try fileA.write(to: package.appendingPathComponent("a.txt"))
        try fileB.write(to: inner.appendingPathComponent("b.bin"))

        var expectedInput = Data()
        for (name, bytes) in [("a.txt", fileA), ("nested/b.bin", fileB)] {
            expectedInput.append(contentsOf: name.utf8)
            expectedInput.append(0x00)
            expectedInput.append(contentsOf: String(bytes.count).utf8)
            expectedInput.append(0x00)
            expectedInput.append(WFKSHA256.hash(bytes))
            expectedInput.append(0x0a)
        }
        let directoryFingerprint = try WFKTemplateIntegrityValidator.fingerprint(at: package)
        XCTAssertTrue(directoryFingerprint.isDirectory)
        XCTAssertEqual(directoryFingerprint.sha256, WFKSHA256.hex(expectedInput))
        XCTAssertEqual(directoryFingerprint.sizeBytes, Int64(fileA.count + fileB.count))
        let again = try WFKTemplateIntegrityValidator.fingerprint(at: package)
        XCTAssertEqual(again, directoryFingerprint)

        try Data("changed".utf8).write(to: package.appendingPathComponent("a.txt"))
        let changed = try WFKTemplateIntegrityValidator.fingerprint(at: package)
        XCTAssertNotEqual(changed.sha256, directoryFingerprint.sha256)
    }

    func testManifestCodecAcceptsFractionalAndWholeSecondDates() throws {
        let json = """
        {
          "schemaVersion": 1,
          "channel": "production",
          "generatedAt": "2027-01-01T00:00:00.000Z",
          "templates": [
            {
              "id": "com.listenify.template.modular",
              "presetID": "com.listenify.face.modular",
              "displayName": "Listenify Modular",
              "fileName": "Listenify-Modular.watchface",
              "fileSizeBytes": 123,
              "origin": "downloaded",
              "validatedAt": "2027-01-01T00:00:00Z",
              "presetIDs": ["com.listenify.face.modular", "com.listenify.face.rewind"],
              "faceFamily": "modular",
              "resourceVersion": 2,
              "minimumWatchOSVersion": "10.0",
              "supportedComplicationFamilies": ["accessoryCircular"],
              "distributionSource": "remote",
              "sha256": "\(String(repeating: "a", count: 64))",
              "previewAssetName": "Listenify-Modular-preview",
              "validationStatus": "unvalidated",
              "restrictions": { "requiresAppStoreDistribution": true, "requiresPhysicalDeviceValidation": true, "notes": ["test note"] },
              "releaseStatus": "published",
              "releaseChannel": "production"
            }
          ]
        }
        """
        let manifest = try WFKNativeTemplateManifestCodec.decode(Data(json.utf8))
        XCTAssertEqual(manifest.channel, "production")
        XCTAssertNotNil(manifest.generatedAt)
        let descriptor = try XCTUnwrap(manifest.templates.first)
        XCTAssertEqual(descriptor.id, "com.listenify.template.modular")
        XCTAssertEqual(descriptor.presetIDs, ["com.listenify.face.modular", "com.listenify.face.rewind"])
        XCTAssertTrue(descriptor.serves(presetID: "com.listenify.face.rewind"))
        XCTAssertEqual(descriptor.resourceVersion, 2)
        XCTAssertEqual(descriptor.distributionSource, .remote)
        XCTAssertEqual(descriptor.faceFamily, .modular)
        XCTAssertTrue(descriptor.restrictions.requiresAppStoreDistribution)
        XCTAssertEqual(descriptor.restrictions.notes, ["test note"])
        XCTAssertTrue(descriptor.hasValidChecksum)

        let encoded = try WFKNativeTemplateManifestCodec.encode(manifest)
        let roundTrip = try WFKNativeTemplateManifestCodec.decode(encoded)
        XCTAssertEqual(roundTrip.templates, manifest.templates)
        XCTAssertThrowsError(try WFKNativeTemplateManifestCodec.decode(Data("not json".utf8)))
        XCTAssertThrowsError(try WFKNativeTemplateManifestCodec.decode(Data(#"{"schemaVersion":99,"channel":"production","templates":[]}"#.utf8)))
    }

    func testLegacyDescriptorJSONDecodesWithAdditiveDefaults() throws {
        let json = """
        {
          "id": "legacy.template",
          "presetID": "com.listenify.face.modular",
          "displayName": "Legacy Template",
          "fileName": "legacy.watchface",
          "fileSizeBytes": 42,
          "origin": "userImported",
          "validatedAt": "2027-01-01T00:00:00Z"
        }
        """
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let descriptor = try decoder.decode(WFKNativeTemplateDescriptor.self, from: Data(json.utf8))
        XCTAssertEqual(descriptor.id, "legacy.template")
        XCTAssertEqual(descriptor.presetIDs, ["com.listenify.face.modular"])
        XCTAssertEqual(descriptor.distributionSource, .userImported)
        XCTAssertEqual(descriptor.faceFamily, .other)
        XCTAssertEqual(descriptor.resourceVersion, 1)
        XCTAssertEqual(descriptor.validationStatus, .unvalidated)
        XCTAssertNil(descriptor.sha256)
        XCTAssertEqual(descriptor.releaseStatus, .published)
        XCTAssertTrue(descriptor.restrictions.requiresPhysicalDeviceValidation)
    }

    func testRegistryDeduplicatesKeysAndSupportsMultipleVariants() {
        let base = WFKNativeTemplateDescriptor(
            id: "template.modular",
            presetID: "com.listenify.face.modular",
            displayName: "Modular v1",
            fileName: "Listenify-Modular.watchface",
            fileSizeBytes: 100,
            origin: .bundled,
            presetIDs: ["com.listenify.face.modular", "com.listenify.face.rewind"],
            resourceVersion: 1,
            distributionSource: .bundled
        )
        let v2 = WFKNativeTemplateDescriptor(
            id: "template.modular",
            presetID: "com.listenify.face.modular",
            displayName: "Modular v2",
            fileName: "Listenify-Modular.watchface",
            fileSizeBytes: 120,
            origin: .downloaded,
            presetIDs: ["com.listenify.face.modular"],
            resourceVersion: 2,
            distributionSource: .remote
        )
        let variant = WFKNativeTemplateDescriptor(
            id: "template.modular.se",
            presetID: "com.listenify.face.modular",
            displayName: "Modular SE",
            fileName: "Listenify-Modular-SE.watchface",
            fileSizeBytes: 110,
            origin: .userImported,
            resourceVersion: 1,
            distributionSource: .userImported
        )
        let registry = WFKNativeTemplateRegistry(descriptors: [base, v2, variant, base])
        XCTAssertEqual(registry.descriptors.count, 3)
        XCTAssertEqual(registry.versions(ofTemplateID: "template.modular"), [2, 1])
        XCTAssertEqual(registry.descriptor(id: "template.modular")?.resourceVersion, 2)
        XCTAssertEqual(registry.descriptor(id: "template.modular", version: 1, source: .bundled)?.displayName, "Modular v1")
        XCTAssertEqual(registry.descriptors(forPresetID: "com.listenify.face.rewind").count, 1)
        XCTAssertEqual(registry.descriptors(forPresetID: "com.listenify.face.modular").count, 3)
        XCTAssertEqual(WFKNativeTemplateRegistry.key(for: base), "bundled|template.modular|v1|Listenify-Modular.watchface")
        XCTAssertEqual(WFKNativeTemplateResolver.candidateKey(for: base), WFKNativeTemplateRegistry.key(for: base))
    }
}
