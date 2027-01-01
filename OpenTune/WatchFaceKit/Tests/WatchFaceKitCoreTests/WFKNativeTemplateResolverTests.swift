import XCTest
import WatchFaceKitCore

final class WFKNativeTemplateResolverTests: XCTestCase {
    private let preset = "com.listenify.face.modular"
    private let se2 = WFKDeviceProfile(name: "Test SE", modelIdentifier: "Watch6,12", watchOSVersion: "10.2", isPaired: true)

    private func makeTemporaryDirectory() throws -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("wfk-resolver-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    private func descriptor(
        id: String,
        fileName: String,
        bytes: String,
        presetIDs: [String]? = nil,
        source: WFKNativeTemplateSource,
        version: Int = 1,
        family: WFKNativeFaceFamily = .modular,
        minimumWatchOS: String = "10.0",
        models: [WFKWatchModel]? = nil,
        release: WFKNativeTemplateReleaseStatus = .published,
        restrictions: WFKNativeTemplateRestrictions = WFKNativeTemplateRestrictions(),
        checksumOverride: String? = nil
    ) -> WFKNativeTemplateDescriptor {
        let data = Data(bytes.utf8)
        return WFKNativeTemplateDescriptor(
            id: id,
            presetID: preset,
            displayName: "Template \(id)",
            fileName: fileName,
            fileSizeBytes: Int64(data.count),
            origin: source == .bundled ? .bundled : source == .cached ? .downloaded : .userImported,
            presetIDs: presetIDs ?? [preset],
            faceFamily: family,
            resourceVersion: version,
            minimumWatchOSVersion: minimumWatchOS,
            supportedModels: models,
            distributionSource: source,
            sha256: checksumOverride ?? WFKSHA256.hex(data),
            validationStatus: .unvalidated,
            restrictions: restrictions,
            releaseStatus: release
        )
    }

    private struct LocalFixture {
        let directory: URL
        var files: [String: URL] = [:]

        mutating func add(_ descriptor: WFKNativeTemplateDescriptor, bytes: String) throws -> URL {
            let url = directory.appendingPathComponent(descriptor.fileName)
            try Data(bytes.utf8).write(to: url)
            files[WFKNativeTemplateResolver.candidateKey(for: descriptor)] = url
            return url
        }
    }

    private func inspect(_ descriptors: [WFKNativeTemplateDescriptor], fileURLs: [String: URL]) -> [String: WFKNativeTemplateValidationReport] {
        var reports: [String: WFKNativeTemplateValidationReport] = [:]
        for descriptor in descriptors where descriptor.distributionSource.isLocalResource {
            let key = WFKNativeTemplateResolver.candidateKey(for: descriptor)
            reports[key] = WFKNativeTemplateValidator.inspect(descriptor: descriptor, fileURL: fileURLs[key])
        }
        return reports
    }

    func testNoDescriptorsIsUnsupportedAndNeverInstallable() {
        let resolution = WFKNativeTemplateResolver.resolve(
            presetID: preset,
            device: se2,
            descriptors: [],
            inspections: [:],
            fileURLs: [:]
        )
        XCTAssertEqual(resolution.status, .unsupported)
        XCTAssertFalse(resolution.isInstallable)
        XCTAssertNil(resolution.fileURL)
        XCTAssertNil(resolution.template)
    }

    func testRegistryEntryAloneIsNeverInstallable() {
        let entry = descriptor(id: "template.modular", fileName: "Listenify-Modular.watchface", bytes: "bytes", source: .userImported)
        // No inspection report and no file URL: metadata alone must not pass.
        let resolution = WFKNativeTemplateResolver.resolve(
            presetID: preset,
            device: se2,
            descriptors: [entry],
            inspections: [:],
            fileURLs: [:]
        )
        XCTAssertEqual(resolution.status, .missingResource)
        XCTAssertFalse(resolution.isInstallable)
        XCTAssertNil(resolution.fileURL)
    }

    func testMissingFileIsReportedAsMissingResource() {
        let entry = descriptor(id: "template.modular", fileName: "Listenify-Modular.watchface", bytes: "bytes", source: .bundled)
        let reports = inspect([entry], fileURLs: [:])
        let resolution = WFKNativeTemplateResolver.resolve(
            presetID: preset,
            device: se2,
            descriptors: [entry],
            inspections: reports,
            fileURLs: [:]
        )
        XCTAssertEqual(resolution.status, .missingResource)
        XCTAssertFalse(resolution.isInstallable)
        XCTAssertTrue(resolution.issues.contains { $0.kind == .nativeTemplateMissing })
    }

    func testPriorityBundledThenCachedThenRemoteThenImported() throws {
        let directory = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        var fixture = LocalFixture(directory: directory)

        let bundled = descriptor(id: "template.bundled", fileName: "Listenify-Bundled-v1.watchface", bytes: "bundled-bytes", source: .bundled)
        let cached = descriptor(id: "template.cached", fileName: "template.cached-v1.watchface", bytes: "cached-bytes", source: .cached)
        let remote = descriptor(id: "template.remote", fileName: "Listenify-Remote.watchface", bytes: "remote-bytes", source: .remote, version: 1)
        let imported = descriptor(id: "template.imported", fileName: "imported-file.watchface", bytes: "imported-bytes", source: .userImported)

        _ = try fixture.add(bundled, bytes: "bundled-bytes")
        _ = try fixture.add(cached, bytes: "cached-bytes")
        _ = try fixture.add(imported, bytes: "imported-bytes")
        let all = [bundled, cached, remote, imported]
        let reports = inspect(all, fileURLs: fixture.files)

        // 1. Bundled wins.
        let withBundled = WFKNativeTemplateResolver.resolve(
            presetID: preset, device: se2, descriptors: all, inspections: reports, fileURLs: fixture.files, remoteDownloadAllowed: true
        )
        XCTAssertEqual(withBundled.status, .ready)
        XCTAssertEqual(withBundled.source, .bundled)
        XCTAssertEqual(withBundled.template?.id, "template.bundled")
        XCTAssertTrue(withBundled.isInstallable)
        XCTAssertNotNil(withBundled.fileURL)

        // 2. Without bundled, cached wins.
        let withoutBundled = WFKNativeTemplateResolver.resolve(
            presetID: preset, device: se2, descriptors: [cached, remote, imported], inspections: reports, fileURLs: fixture.files, remoteDownloadAllowed: true
        )
        XCTAssertEqual(withoutBundled.status, .ready)
        XCTAssertEqual(withoutBundled.source, .cached)
        XCTAssertEqual(withoutBundled.template?.id, "template.cached")

        // 3. Without local copies, the trusted remote catalog is selected for automatic download.
        let remoteOnly = WFKNativeTemplateResolver.resolve(
            presetID: preset, device: se2, descriptors: [remote, imported], inspections: reports, fileURLs: fixture.files, remoteDownloadAllowed: true
        )
        XCTAssertEqual(remoteOnly.status, .downloadRequired)
        XCTAssertEqual(remoteOnly.source, .remote)
        XCTAssertEqual(remoteOnly.template?.id, "template.remote")
        XCTAssertFalse(remoteOnly.isInstallable)
        XCTAssertNil(remoteOnly.fileURL)

        // 4. With remote downloads unavailable, the validated imported template is used.
        let importedFallback = WFKNativeTemplateResolver.resolve(
            presetID: preset, device: se2, descriptors: [remote, imported], inspections: reports, fileURLs: fixture.files, remoteDownloadAllowed: false
        )
        XCTAssertEqual(importedFallback.status, .ready)
        XCTAssertEqual(importedFallback.source, .userImported)
        XCTAssertEqual(importedFallback.template?.id, "template.imported")
        XCTAssertTrue(importedFallback.isInstallable)

        // 5. Only the imported template, nothing else.
        let importedOnly = WFKNativeTemplateResolver.resolve(
            presetID: preset, device: se2, descriptors: [imported], inspections: reports, fileURLs: fixture.files, remoteDownloadAllowed: true
        )
        XCTAssertEqual(importedOnly.status, .ready)
        XCTAssertEqual(importedOnly.source, .userImported)
    }

    func testIntegrityMismatchAndMissingChecksumBlockInstallation() throws {
        let directory = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        var fixture = LocalFixture(directory: directory)

        let tampered = descriptor(id: "template.tampered", fileName: "Listenify-Tampered.watchface", bytes: "original-bytes", source: .userImported)
        let tamperedURL = try fixture.add(tampered, bytes: "original-bytes")
        try Data("tampered-bytes".utf8).write(to: tamperedURL)
        let tamperedReports = inspect([tampered], fileURLs: fixture.files)
        let tamperedResolution = WFKNativeTemplateResolver.resolve(
            presetID: preset, device: se2, descriptors: [tampered], inspections: tamperedReports, fileURLs: fixture.files
        )
        XCTAssertEqual(tamperedResolution.status, .integrityFailure)
        XCTAssertFalse(tamperedResolution.isInstallable)
        XCTAssertNil(tamperedResolution.fileURL)
        XCTAssertTrue(tamperedResolution.issues.contains { $0.kind == .templateUnavailable })

        let noChecksum = descriptor(id: "template.nochecksum", fileName: "Listenify-NoChecksum.watchface", bytes: "no-checksum-bytes", source: .bundled, checksumOverride: "")
        let noChecksumURL = directory.appendingPathComponent(noChecksum.fileName)
        try Data("no-checksum-bytes".utf8).write(to: noChecksumURL)
        let noChecksumURLs = [WFKNativeTemplateResolver.candidateKey(for: noChecksum): noChecksumURL]
        let noChecksumReports = inspect([noChecksum], fileURLs: noChecksumURLs)
        let noChecksumResolution = WFKNativeTemplateResolver.resolve(
            presetID: preset, device: se2, descriptors: [noChecksum], inspections: noChecksumReports, fileURLs: noChecksumURLs
        )
        XCTAssertEqual(noChecksumResolution.status, .integrityFailure)
        XCTAssertFalse(noChecksumResolution.isInstallable)

        // A corrupted bundled copy does not block a valid imported variant.
        let validImported = descriptor(id: "template.valid", fileName: "Listenify-Valid.watchface", bytes: "valid-bytes", source: .userImported)
        _ = try fixture.add(validImported, bytes: "valid-bytes")
        let mixedDescriptors = [tampered, validImported]
        let mixedReports = inspect(mixedDescriptors, fileURLs: fixture.files)
        let mixed = WFKNativeTemplateResolver.resolve(
            presetID: preset, device: se2, descriptors: mixedDescriptors, inspections: mixedReports, fileURLs: fixture.files
        )
        XCTAssertEqual(mixed.status, .ready)
        XCTAssertEqual(mixed.template?.id, "template.valid")
        XCTAssertEqual(mixed.source, .userImported)
    }

    func testWatchOSAndModelCompatibilityFiltering() throws {
        let directory = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        var fixture = LocalFixture(directory: directory)
        let entry = descriptor(id: "template.modular", fileName: "Listenify-Modular.watchface", bytes: "modular-bytes", source: .bundled, minimumWatchOS: "10.0")
        _ = try fixture.add(entry, bytes: "modular-bytes")
        let reports = inspect([entry], fileURLs: fixture.files)

        // Known watchOS 8.7 is below both the template minimum and watchOS 9.
        let oldWatch = WFKDeviceProfile(name: "Old", modelIdentifier: "Watch5,9", watchOSVersion: "8.7", isPaired: true)
        let oldResult = WFKNativeTemplateResolver.resolve(
            presetID: preset, device: oldWatch, descriptors: [entry], inspections: reports, fileURLs: fixture.files
        )
        XCTAssertEqual(oldResult.status, .incompatible)
        XCTAssertFalse(oldResult.isInstallable)
        XCTAssertTrue(oldResult.issues.contains { $0.kind == .watchOSVersion })

        // Known watchOS 9.6 is below the template's watchOS 10 minimum.
        let watchOS9 = WFKDeviceProfile(name: "SE", modelIdentifier: "Watch6,12", watchOSVersion: "9.6", isPaired: true)
        let os9Result = WFKNativeTemplateResolver.resolve(
            presetID: preset, device: watchOS9, descriptors: [entry], inspections: reports, fileURLs: fixture.files
        )
        XCTAssertEqual(os9Result.status, .incompatible)
        XCTAssertTrue(os9Result.issues.contains { $0.kind == .watchOSVersion })

        // Known incompatible model blocks.
        let restricted = descriptor(
            id: "template.ultra", fileName: "Listenify-Ultra.watchface", bytes: "ultra-bytes", source: .userImported, models: [.ultra1, .ultra2]
        )
        _ = try fixture.add(restricted, bytes: "ultra-bytes")
        let restrictedReports = inspect([restricted], fileURLs: fixture.files)
        let modelResult = WFKNativeTemplateResolver.resolve(
            presetID: preset, device: se2, descriptors: [restricted], inspections: restrictedReports, fileURLs: fixture.files
        )
        XCTAssertEqual(modelResult.status, .incompatible)
        XCTAssertTrue(modelResult.issues.contains { $0.kind == .watchModel })

        // Unknown model and unknown watchOS are non-blocking notes.
        let unknownModel = WFKDeviceProfile(name: "Mystery", modelIdentifier: "Watch99,9", watchOSVersion: "10.2", isPaired: true)
        let unknownModelResult = WFKNativeTemplateResolver.resolve(
            presetID: preset, device: unknownModel, descriptors: [entry], inspections: reports, fileURLs: fixture.files
        )
        XCTAssertEqual(unknownModelResult.status, .ready)
        XCTAssertTrue(unknownModelResult.isInstallable)
        XCTAssertTrue(unknownModelResult.issues.contains { $0.kind == .deviceUnknown && !$0.isBlocking })

        let unknownOS = WFKDeviceProfile(name: "SE", modelIdentifier: "Watch6,12", watchOSVersion: "—", isPaired: true)
        let unknownOSResult = WFKNativeTemplateResolver.resolve(
            presetID: preset, device: unknownOS, descriptors: [entry], inspections: reports, fileURLs: fixture.files
        )
        XCTAssertEqual(unknownOSResult.status, .ready)
        XCTAssertTrue(unknownOSResult.isInstallable)
        XCTAssertTrue(unknownOSResult.issues.contains { $0.kind == .deviceUnknown && !$0.isBlocking })

        // A paired watch is required for native installation.
        let unpaired = WFKDeviceProfile(name: "SE", modelIdentifier: "Watch6,12", watchOSVersion: "10.2", isPaired: false)
        let unpairedResult = WFKNativeTemplateResolver.resolve(
            presetID: preset, device: unpaired, descriptors: [entry], inspections: reports, fileURLs: fixture.files
        )
        XCTAssertEqual(unpairedResult.status, .incompatible)
        XCTAssertTrue(unpairedResult.issues.contains { $0.kind == .pairedDeviceUnavailable })
    }

    func testDistributionRequirementIsInformationalNotBlocking() throws {
        let directory = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        var fixture = LocalFixture(directory: directory)
        let entry = descriptor(
            id: "template.modular", fileName: "Listenify-Modular.watchface", bytes: "modular-bytes", source: .bundled,
            restrictions: WFKNativeTemplateRestrictions(
                requiresAppStoreDistribution: true,
                requiresPhysicalDeviceValidation: true,
                notes: ["Needs TestFlight or App Store for Listenify complications."]
            )
        )
        _ = try fixture.add(entry, bytes: "modular-bytes")
        let reports = inspect([entry], fileURLs: fixture.files)
        let compatibility = WFKCompatibilityEngine.evaluateNativeTemplate(entry, device: se2)
        XCTAssertTrue(compatibility.isCompatible)
        XCTAssertTrue(compatibility.issues.contains { $0.kind == .distribution && !$0.isBlocking })

        let resolution = WFKNativeTemplateResolver.resolve(
            presetID: preset, device: se2, descriptors: [entry], inspections: reports, fileURLs: fixture.files
        )
        XCTAssertEqual(resolution.status, .ready)
        XCTAssertTrue(resolution.isInstallable)
        XCTAssertFalse(resolution.issues.contains { $0.isBlocking })
    }

    func testRevokedDraftDeprecatedAndUpdateDetection() throws {
        let directory = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        var fixture = LocalFixture(directory: directory)

        let revoked = descriptor(id: "template.revoked", fileName: "Listenify-Revoked.watchface", bytes: "revoked-bytes", source: .userImported, release: .revoked)
        _ = try fixture.add(revoked, bytes: "revoked-bytes")
        let revokedReports = inspect([revoked], fileURLs: fixture.files)
        let revokedResult = WFKNativeTemplateResolver.resolve(
            presetID: preset, device: se2, descriptors: [revoked], inspections: revokedReports, fileURLs: fixture.files
        )
        XCTAssertEqual(revokedResult.status, .revoked)
        XCTAssertFalse(revokedResult.isInstallable)

        let draft = descriptor(id: "template.draft", fileName: "Listenify-Draft.watchface", bytes: "draft-bytes", source: .bundled, release: .draft)
        _ = try fixture.add(draft, bytes: "draft-bytes")
        let draftReports = inspect([draft], fileURLs: fixture.files)
        let draftResult = WFKNativeTemplateResolver.resolve(
            presetID: preset, device: se2, descriptors: [draft], inspections: draftReports, fileURLs: fixture.files
        )
        XCTAssertEqual(draftResult.status, .unsupported)
        XCTAssertFalse(draftResult.isInstallable)

        let old = descriptor(id: "template.modular", fileName: "Listenify-Modular-v1.watchface", bytes: "v1-bytes", source: .bundled, version: 1, release: .deprecated)
        _ = try fixture.add(old, bytes: "v1-bytes")
        let oldReports = inspect([old], fileURLs: fixture.files)
        let deprecatedOnly = WFKNativeTemplateResolver.resolve(
            presetID: preset, device: se2, descriptors: [old], inspections: oldReports, fileURLs: fixture.files
        )
        XCTAssertEqual(deprecatedOnly.status, .ready)
        XCTAssertTrue(deprecatedOnly.isInstallable)
        XCTAssertTrue(deprecatedOnly.isDeprecated)

        let newer = descriptor(id: "template.modular", fileName: "Listenify-Modular-v2.watchface", bytes: "v2-bytes", source: .remote, version: 2, release: .published)
        let withUpdate = WFKNativeTemplateResolver.resolve(
            presetID: preset, device: se2, descriptors: [old, newer], inspections: oldReports, fileURLs: fixture.files, remoteDownloadAllowed: true
        )
        XCTAssertEqual(withUpdate.status, .ready)
        XCTAssertEqual(withUpdate.source, .bundled)
        XCTAssertTrue(withUpdate.isUpdateAvailable)
        XCTAssertEqual(withUpdate.update?.resourceVersion, 2)
        XCTAssertEqual(withUpdate.update?.id, "template.modular")

        let publishedV2 = descriptor(id: "template.modular", fileName: "Listenify-Modular-v2.watchface", bytes: "v2-bytes", source: .userImported, version: 2, release: .published)
        _ = try fixture.add(publishedV2, bytes: "v2-bytes")
        let bothLocal = [old, publishedV2]
        let bothReports = inspect(bothLocal, fileURLs: fixture.files)
        let preferred = WFKNativeTemplateResolver.resolve(
            presetID: preset, device: se2, descriptors: bothLocal, inspections: bothReports, fileURLs: fixture.files
        )
        XCTAssertEqual(preferred.template?.resourceVersion, 2)
        XCTAssertFalse(preferred.isDeprecated)
    }

    func testMultipleVariantsPreferCompatiblePublishedHighestVersion() throws {
        let directory = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        var fixture = LocalFixture(directory: directory)

        let compatibleV1 = descriptor(id: "variant.a", fileName: "Listenify-Variant-A.watchface", bytes: "variant-a", source: .userImported, version: 1)
        let incompatibleV2 = descriptor(
            id: "variant.b", fileName: "Listenify-Variant-B.watchface", bytes: "variant-b", source: .userImported, version: 2, models: [.ultra1]
        )
        _ = try fixture.add(compatibleV1, bytes: "variant-a")
        _ = try fixture.add(incompatibleV2, bytes: "variant-b")
        let descriptors = [compatibleV1, incompatibleV2]
        let reports = inspect(descriptors, fileURLs: fixture.files)
        let filtered = WFKNativeTemplateResolver.resolve(
            presetID: preset, device: se2, descriptors: descriptors, inspections: reports, fileURLs: fixture.files
        )
        XCTAssertEqual(filtered.status, .ready)
        XCTAssertEqual(filtered.template?.id, "variant.a")
        XCTAssertEqual(filtered.candidates.first { $0.id == WFKNativeTemplateResolver.candidateKey(for: incompatibleV2) }?.availability, .incompatible)

        let compatibleV2 = descriptor(id: "variant.c", fileName: "Listenify-Variant-C.watchface", bytes: "variant-c", source: .userImported, version: 2)
        _ = try fixture.add(compatibleV2, bytes: "variant-c")
        let all = [compatibleV1, incompatibleV2, compatibleV2]
        let allReports = inspect(all, fileURLs: fixture.files)
        let preferred = WFKNativeTemplateResolver.resolve(
            presetID: preset, device: se2, descriptors: all, inspections: allReports, fileURLs: fixture.files
        )
        XCTAssertEqual(preferred.status, .ready)
        XCTAssertEqual(preferred.template?.resourceVersion, 2)
        XCTAssertEqual(preferred.template?.id, "variant.c")
    }
}
