import Foundation

/// Result of validating a manifest.
public enum WLREManifestValidationError: Error, LocalizedError, Equatable, Sendable {
    case digestMismatch(expected: String, actual: String)
    case unsupportedVersion(Int)
    case manifestMismatch
    case accountMismatch
    case deviceMismatchInManifest
    case revisionMismatch(expected: Int64, actual: Int64)
    case pageIndexOutOfRange(Int)
    case pageCountMismatch(expected: Int, actual: Int)
    case recordCountMismatch(expected: Int, actual: Int)
    case duplicateRecord(String)
    case malformedPage
    case malformedRoot
    case missingPages([Int])

    public var errorDescription: String? {
        switch self {
        case .digestMismatch: return "A library part did not match its digest."
        case .unsupportedVersion(let version): return "Unsupported library manifest version \(version)."
        case .manifestMismatch: return "The library part belongs to a different manifest."
        case .accountMismatch: return "The library manifest belongs to a different account."
        case .deviceMismatchInManifest: return "The library manifest targets a different Apple Watch."
        case .revisionMismatch(let expected, let actual): return "Library revision mismatch: expected \(expected), got \(actual)."
        case .pageIndexOutOfRange(let index): return "Library page index \(index) is out of range."
        case .pageCountMismatch(let expected, let actual): return "Library page count mismatch: expected \(expected), got \(actual)."
        case .recordCountMismatch(let expected, let actual): return "Library page record count mismatch: expected \(expected), got \(actual)."
        case .duplicateRecord(let key): return "Duplicate library record \(key)."
        case .malformedPage: return "A library page could not be read."
        case .malformedRoot: return "A library manifest index could not be read."
        case .missingPages(let pages): return "Missing library pages: \(pages.map(String.init).joined(separator: ", "))."
        }
    }
}

// MARK: - Asset identity and deduplication

public struct WLREAssetIdentity: Codable, Sendable, Equatable, Hashable {
    public var assetID: String
    public var version: String
    public var format: String
    public var providerID: String
    public var sourceID: String
    public var contentDigest: String?
}

/// Stable asset identity rules.
///
/// An asset is never identified by title, artist, file name, signed URL or
/// playlist position. The asset identity combines the provider, the canonical
/// source identifier and the format. The asset version combines an explicit
/// version with the verified content digest, so an expired signed URL never
/// forces a previously verified file to be downloaded again.
public enum WLREAssetIdentityResolver {
    public static func normalizeFormat(_ format: String?) -> String {
        let cleaned = (format ?? "").lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
        return cleaned.isEmpty ? "bin" : cleaned
    }

    public static func assetID(providerID: String, sourceID: String, format: String) -> String {
        let provider = providerID.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
        let normalizedFormat = normalizeFormat(format)
        let key = "wlre.asset.v1|\(provider)|\(sourceID)|\(normalizedFormat)"
        return WLREDigest.sha256Hex(of: key)
    }

    public static func version(explicit: String?, contentDigest: String?) -> String {
        let base = (explicit?.isEmpty == false ? explicit! : "1")
        guard let contentDigest, !contentDigest.isEmpty else { return base }
        return "\(base).\(contentDigest.prefix(16))"
    }

    public static func resolve(
        providerID: String,
        sourceID: String,
        format: String?,
        explicitVersion: String? = nil,
        contentDigest: String? = nil
    ) -> WLREAssetIdentity {
        let normalizedFormat = normalizeFormat(format)
        let safeProvider = providerID.isEmpty ? "listenify" : providerID
        let digest = contentDigest.flatMap { WLREDigest.isValidSHA256Hex($0) ? $0 : nil }
        return WLREAssetIdentity(
            assetID: assetID(providerID: safeProvider, sourceID: sourceID, format: normalizedFormat),
            version: version(explicit: explicitVersion, contentDigest: digest),
            format: normalizedFormat,
            providerID: safeProvider,
            sourceID: sourceID,
            contentDigest: digest
        )
    }
}

/// Groups logical tracks that can share one physical file. Deduplication never
/// crosses account or licensing boundaries: the caller passes only assets in
/// the same scope.
public enum WLREAssetDeduplicationEngine {
    /// Unique physical transfers keyed by the strongest identity we have:
    /// verified content digest when present, otherwise asset id + version.
    public static func transferGroups(_ assets: [WLREDesiredAsset]) -> [String: [WLREDesiredAsset]] {
        var groups: [String: [WLREDesiredAsset]] = [:]
        for asset in assets where asset.eligibility.isEligible {
            let key: String
            if let sha = asset.expectedSHA256, WLREDigest.isValidSHA256Hex(sha) {
                key = "sha|\(sha)"
            } else {
                key = "asset|\(asset.assetID)|\(asset.assetVersion)"
            }
            groups[key, default: []].append(asset)
        }
        return groups
    }

    /// Bytes required when every transfer group is counted once.
    public static func deduplicatedEligibleBytes(_ assets: [WLREDesiredAsset]) -> Int64 {
        let groups = transferGroups(assets)
        var total: Int64 = 0
        for (_, members) in groups {
            let bytes = members.compactMap(\.expectedByteCount).max() ?? 0
            total = WLREStorageMath.addingClamped(total, bytes)
        }
        return total
    }

    /// Groups that still need a physical transfer: no member is already
    /// available offline.
    public static func missingTransferGroups(_ assets: [WLREDesiredAsset], offlineAssetIDs: Set<String>) -> [[WLREDesiredAsset]] {
        transferGroups(assets).values.filter { group in
            !group.contains { offlineAssetIDs.contains($0.assetID) }
        }
    }
}

// MARK: - Manifest builder (streaming, paginated)

public struct WLREManifestPageDigestInput: Codable, Sendable, Equatable {
    public var manifestID: UUID
    public var libraryRevision: Int64
    public var pageIndex: Int
    public var entityType: WLRELibraryEntityType
    public var records: [WLRELibraryEntityRecord]
}

public struct WLREManifestRootDigestInput: Codable, Sendable, Equatable {
    public var protocolVersion: Int
    public var manifestID: UUID
    public var accountID: String
    public var targetDeviceID: String
    public var libraryRevision: Int64
    public var expectedEntityCount: Int
    public var expectedUniqueAssetCount: Int
    public var expectedPlaylistCount: Int
    public var expectedPageCount: Int
    public var expectedEligibleAudioBytes: Int64
    public var pageIndex: [WLREManifestPageReference]
    public var desiredAssetDigest: String
}

public enum WLREManifestDigest {
    public static func pageDigest(manifestID: UUID, libraryRevision: Int64, pageIndex: Int, entityType: WLRELibraryEntityType, records: [WLRELibraryEntityRecord]) throws -> String {
        try WLREDigest.sha256Hex(canonical: WLREManifestPageDigestInput(
            manifestID: manifestID,
            libraryRevision: libraryRevision,
            pageIndex: pageIndex,
            entityType: entityType,
            records: records
        ))
    }

    public static func rootDigest(
        protocolVersion: Int,
        manifestID: UUID,
        accountID: String,
        targetDeviceID: String,
        libraryRevision: Int64,
        expectedEntityCount: Int,
        expectedUniqueAssetCount: Int,
        expectedPlaylistCount: Int,
        expectedPageCount: Int,
        expectedEligibleAudioBytes: Int64,
        pageIndex: [WLREManifestPageReference],
        desiredAssetDigest: String
    ) throws -> String {
        try WLREDigest.sha256Hex(canonical: WLREManifestRootDigestInput(
            protocolVersion: protocolVersion,
            manifestID: manifestID,
            accountID: accountID,
            targetDeviceID: targetDeviceID,
            libraryRevision: libraryRevision,
            expectedEntityCount: expectedEntityCount,
            expectedUniqueAssetCount: expectedUniqueAssetCount,
            expectedPlaylistCount: expectedPlaylistCount,
            expectedPageCount: expectedPageCount,
            expectedEligibleAudioBytes: expectedEligibleAudioBytes,
            pageIndex: pageIndex,
            desiredAssetDigest: desiredAssetDigest
        ))
    }

    /// Canonical digest of a desired asset list: one line per asset, sorted by
    /// asset id and version, so ordering never changes the digest.
    public static func desiredAssetDigest(_ assets: [WLREDesiredAsset]) -> String {
        var lines: [String] = assets.map { asset in
            "\(asset.assetID)|\(asset.assetVersion)|\(asset.expectedSHA256 ?? "")|\(asset.eligibility.rawValue)|\(asset.expectedByteCount ?? 0)"
        }
        lines.sort()
        var hasherLines = ""
        for line in lines {
            hasherLines += line
            hasherLines += "\n"
        }
        return WLREDigest.sha256Hex(of: hasherLines)
    }
}

/// Builds a manifest root and bounded pages in one streaming pass.
///
/// Records are appended in deterministic order. Whenever the pending page
/// reaches the record cap or the measured serialized size target, the page is
/// sealed (digest calculated and optionally emitted) and memory is released.
/// A library of any size never needs one giant encoded object.
public final class WLREManifestBuilder {
    public enum BuilderError: Error, LocalizedError {
        case alreadyFinished
        case emptyManifest
        case encodingFailed

        public var errorDescription: String? {
            switch self {
            case .alreadyFinished: return "The manifest builder already finished."
            case .emptyManifest: return "The manifest has no records."
            case .encodingFailed: return "A manifest page could not be encoded."
            }
        }
    }

    public let manifestID: UUID
    public let accountID: String
    public let targetDeviceID: String
    public let libraryRevision: Int64
    public let pageTargetBytes: Int
    public let pageMaximumRecords: Int
    public let createdAt: Date

    private var pending: [WLRELibraryEntityRecord] = []
    private var pendingType: WLRELibraryEntityType?
    private var pendingBytes = 0
    private var pendingIndex = 0
    private var pageReferences: [WLREManifestPageReference] = []
    private var seenKeys = Set<String>()
    private var entityCount = 0
    private var playlistCount = 0
    private var eligibleBytes: Int64 = 0
    private var desiredByKey: [String: WLREDesiredAsset] = [:]
    private var finished = false

    public init(
        manifestID: UUID = UUID(),
        accountID: String,
        targetDeviceID: String,
        libraryRevision: Int64,
        createdAt: Date = Date(),
        pageTargetBytes: Int = WLREConstants.manifestPageTargetBytes,
        pageMaximumRecords: Int = WLREConstants.manifestPageMaximumRecords
    ) {
        self.manifestID = manifestID
        self.accountID = accountID
        self.targetDeviceID = targetDeviceID
        self.libraryRevision = libraryRevision
        self.createdAt = createdAt
        self.pageTargetBytes = max(8 * 1024, pageTargetBytes)
        self.pageMaximumRecords = max(1, pageMaximumRecords)
    }

    /// Appends one record. `emit` receives each sealed page with its canonical
    /// encoded bytes so the caller can persist it before the build continues.
    public func append(
        _ record: WLRELibraryEntityRecord,
        emit: ((WLREManifestPage, Data) throws -> Void)? = nil
    ) throws {
        guard !finished else { throw BuilderError.alreadyFinished }
        let key = record.canonicalKey
        guard seenKeys.insert(key).inserted else { return }

        if let pendingType, pendingType != record.entityType, !pending.isEmpty {
            try sealPage(emit: emit)
        }
        let estimated = (try? WLRECodec.encode(record).count) ?? 512
        if !pending.isEmpty, pendingBytes + estimated > pageTargetBytes || pending.count >= pageMaximumRecords {
            try sealPage(emit: emit)
        }
        pendingType = record.entityType
        pending.append(record)
        pendingBytes += estimated
        entityCount += 1
        if record.entityType == .playlist { playlistCount += 1 }
        if record.entityType == .audioAsset, let eligibility = record.eligibility, eligibility.isEligible, !eligibility.isPermanentlyUnavailable {
            eligibleBytes = WLREStorageMath.addingClamped(eligibleBytes, record.byteCount ?? 0)
        }
        if record.entityType == .audioAsset,
           let assetID = record.assetID ?? Optional(record.entityID),
           let version = record.assetVersion {
            let desired = WLREDesiredAsset(
                assetID: assetID,
                trackID: record.trackID ?? record.entityID,
                assetVersion: version,
                eligibility: record.eligibility ?? .temporarilyUnavailable,
                expectedByteCount: record.byteCount,
                expectedSHA256: record.sha256,
                format: record.assetFormat,
                sourceKey: record.artworkURL
            )
            let desiredKey = "\(desired.assetID)|\(desired.assetVersion)"
            desiredByKey[desiredKey] = desired
        }
    }

    private func sealPage(emit: ((WLREManifestPage, Data) throws -> Void)?) throws {
        guard let type = pendingType, !pending.isEmpty else { return }
        let records = pending
        let index = pendingIndex
        let digest = try WLREManifestDigest.pageDigest(
            manifestID: manifestID,
            libraryRevision: libraryRevision,
            pageIndex: index,
            entityType: type,
            records: records
        )
        let page = WLREManifestPage(
            manifestID: manifestID,
            accountID: accountID,
            targetDeviceID: targetDeviceID,
            libraryRevision: libraryRevision,
            pageIndex: index,
            entityType: type,
            records: records,
            recordCount: records.count,
            digest: digest
        )
        let data = try WLRECodec.encode(page)
        try emit?(page, data)
        pageReferences.append(WLREManifestPageReference(
            pageIndex: index,
            entityType: type,
            recordCount: records.count,
            digest: digest,
            byteCount: data.count
        ))
        pendingIndex += 1
        pending = []
        pendingBytes = 0
        pendingType = nil
    }

    /// Seals the final page and returns the manifest root. `emit` still
    /// receives pages produced while flushing.
    public func finish(emit: ((WLREManifestPage, Data) throws -> Void)? = nil) throws -> WLREManifestRoot {
        guard !finished else { throw BuilderError.alreadyFinished }
        finished = true
        if !pending.isEmpty {
            try sealPage(emit: emit)
        }
        let reference = pageReferences
        let assets = Array(desiredByKey.values)
        let desiredDigest = WLREManifestDigest.desiredAssetDigest(assets)
        let rootDigest = try WLREManifestDigest.rootDigest(
            protocolVersion: WLREConstants.protocolVersion,
            manifestID: manifestID,
            accountID: accountID,
            targetDeviceID: targetDeviceID,
            libraryRevision: libraryRevision,
            expectedEntityCount: entityCount,
            expectedUniqueAssetCount: assets.count,
            expectedPlaylistCount: playlistCount,
            expectedPageCount: reference.count,
            expectedEligibleAudioBytes: eligibleBytes,
            pageIndex: reference,
            desiredAssetDigest: desiredDigest
        )
        return WLREManifestRoot(
            manifestID: manifestID,
            accountID: accountID,
            targetDeviceID: targetDeviceID,
            libraryRevision: libraryRevision,
            createdAt: createdAt,
            expectedEntityCount: entityCount,
            expectedUniqueAssetCount: assets.count,
            expectedPlaylistCount: playlistCount,
            expectedPageCount: reference.count,
            expectedEligibleAudioBytes: eligibleBytes,
            pageIndex: reference,
            rootDigest: rootDigest,
            desiredAssetDigest: desiredDigest
        )
    }

    /// Desired assets collected so far, sorted deterministically.
    public func collectedDesiredAssets() -> [WLREDesiredAsset] {
        desiredByKey.values.sorted { lhs, rhs in
            if lhs.assetID != rhs.assetID { return lhs.assetID < rhs.assetID }
            if lhs.assetVersion != rhs.assetVersion { return lhs.assetVersion < rhs.assetVersion }
            return lhs.trackID < rhs.trackID
        }
    }
}

// MARK: - Manifest assembler and validator

public enum WLREManifestAssembler {
    /// Decodes and validates one page received from the transport.
    public static func decodeAndValidatePage(
        data: Data,
        expectedManifestID: UUID?,
        expectedRevision: Int64?,
        expectedDigest: String?
    ) throws -> WLREManifestPage {
        let page: WLREManifestPage
        do {
            page = try WLRECodec.decode(WLREManifestPage.self, from: data)
        } catch {
            throw WLREManifestValidationError.malformedPage
        }
        guard page.protocolVersion >= WLREConstants.minimumSupportedProtocolVersion,
              page.protocolVersion <= WLREConstants.protocolVersion else {
            throw WLREManifestValidationError.unsupportedVersion(page.protocolVersion)
        }
        if let expectedManifestID, page.manifestID != expectedManifestID {
            throw WLREManifestValidationError.manifestMismatch
        }
        if let expectedRevision, page.libraryRevision != expectedRevision {
            throw WLREManifestValidationError.revisionMismatch(expected: expectedRevision, actual: page.libraryRevision)
        }
        guard page.recordCount == page.records.count else {
            throw WLREManifestValidationError.recordCountMismatch(expected: page.recordCount, actual: page.records.count)
        }
        let recomputed = try WLREManifestDigest.pageDigest(
            manifestID: page.manifestID,
            libraryRevision: page.libraryRevision,
            pageIndex: page.pageIndex,
            entityType: page.entityType,
            records: page.records
        )
        guard recomputed == page.digest else {
            throw WLREManifestValidationError.digestMismatch(expected: page.digest, actual: recomputed)
        }
        if let expectedDigest, expectedDigest != page.digest {
            throw WLREManifestValidationError.digestMismatch(expected: expectedDigest, actual: page.digest)
        }
        var seen = Set<String>()
        for record in page.records {
            guard isAcceptableEntityID(record.entityID) else {
                throw WLREManifestValidationError.malformedPage
            }
            guard seen.insert(record.canonicalKey).inserted else {
                throw WLREManifestValidationError.duplicateRecord(record.canonicalKey)
            }
        }
        return page
    }

    /// Entity ids are database keys, never filesystem paths. They may contain
    /// provider punctuation but no control characters and must stay bounded.
    public static func isAcceptableEntityID(_ value: String) -> Bool {
        guard !value.isEmpty, value.count <= 512 else { return false }
        return !value.unicodeScalars.contains { $0.value < 0x20 || $0.value == 0x7F }
    }

    public static func validate(root: WLREManifestRoot, expectedAccountID: String?, expectedDeviceID: String) throws {
        guard root.protocolVersion >= WLREConstants.minimumSupportedProtocolVersion,
              root.protocolVersion <= WLREConstants.protocolVersion else {
            throw WLREManifestValidationError.unsupportedVersion(root.protocolVersion)
        }
        if let expectedAccountID, !expectedAccountID.isEmpty, root.accountID != expectedAccountID {
            throw WLREManifestValidationError.accountMismatch
        }
        guard root.targetDeviceID == expectedDeviceID else {
            throw WLREManifestValidationError.deviceMismatchInManifest
        }
        guard root.expectedPageCount == root.pageIndex.count else {
            throw WLREManifestValidationError.pageCountMismatch(expected: root.expectedPageCount, actual: root.pageIndex.count)
        }
        let sorted = root.pageIndex.sorted { $0.pageIndex < $1.pageIndex }
        for (offset, reference) in sorted.enumerated() {
            guard reference.pageIndex == offset else {
                throw WLREManifestValidationError.pageIndexOutOfRange(reference.pageIndex)
            }
            guard WLREDigest.isValidSHA256Hex(reference.digest), reference.recordCount >= 0, reference.byteCount > 0 else {
                throw WLREManifestValidationError.malformedRoot
            }
        }
        let recomputed = try WLREManifestDigest.rootDigest(
            protocolVersion: root.protocolVersion,
            manifestID: root.manifestID,
            accountID: root.accountID,
            targetDeviceID: root.targetDeviceID,
            libraryRevision: root.libraryRevision,
            expectedEntityCount: root.expectedEntityCount,
            expectedUniqueAssetCount: root.expectedUniqueAssetCount,
            expectedPlaylistCount: root.expectedPlaylistCount,
            expectedPageCount: root.expectedPageCount,
            expectedEligibleAudioBytes: root.expectedEligibleAudioBytes,
            pageIndex: root.pageIndex,
            desiredAssetDigest: root.desiredAssetDigest
        )
        guard recomputed == root.rootDigest else {
            throw WLREManifestValidationError.digestMismatch(expected: root.rootDigest, actual: recomputed)
        }
        guard root.expectedEntityCount >= 0, root.expectedUniqueAssetCount >= 0, root.expectedPlaylistCount >= 0, root.expectedEligibleAudioBytes >= 0 else {
            throw WLREManifestValidationError.malformedRoot
        }
    }

    public static func validate(page: WLREManifestPage, against root: WLREManifestRoot) throws {
        guard page.manifestID == root.manifestID else { throw WLREManifestValidationError.manifestMismatch }
        guard page.libraryRevision == root.libraryRevision else {
            throw WLREManifestValidationError.revisionMismatch(expected: root.libraryRevision, actual: page.libraryRevision)
        }
        guard page.accountID == root.accountID else { throw WLREManifestValidationError.accountMismatch }
        guard page.targetDeviceID == root.targetDeviceID else { throw WLREManifestValidationError.deviceMismatchInManifest }
        guard page.pageIndex >= 0, page.pageIndex < root.pageIndex.count else {
            throw WLREManifestValidationError.pageIndexOutOfRange(page.pageIndex)
        }
        let expected = root.pageIndex[page.pageIndex]
        guard expected.digest == page.digest else {
            throw WLREManifestValidationError.digestMismatch(expected: expected.digest, actual: page.digest)
        }
        guard expected.recordCount == page.records.count else {
            throw WLREManifestValidationError.recordCountMismatch(expected: expected.recordCount, actual: page.records.count)
        }
        guard expected.entityType == page.entityType else { throw WLREManifestValidationError.malformedPage }
        let recomputed = try WLREManifestDigest.pageDigest(
            manifestID: page.manifestID,
            libraryRevision: page.libraryRevision,
            pageIndex: page.pageIndex,
            entityType: page.entityType,
            records: page.records
        )
        guard recomputed == page.digest else {
            throw WLREManifestValidationError.digestMismatch(expected: page.digest, actual: recomputed)
        }
    }

    public static func missingPages(root: WLREManifestRoot, received: Set<Int>) -> [WLREManifestPageReference] {
        root.pageIndex.filter { !received.contains($0.pageIndex) }
    }

    /// Desired assets derived from committed manifest records. Each track with
    /// an audio asset produces one desired asset; duplicate asset references
    /// are preserved as separate track rows and later de-duplicated by the
    /// deduplication engine.
    public static func desiredAssets(from entities: [WLRELibraryEntityRecord]) -> [WLREDesiredAsset] {
        var result: [WLREDesiredAsset] = []
        for record in entities where record.entityType == .audioAsset {
            guard let assetID = record.assetID ?? Optional(record.entityID), let version = record.assetVersion else { continue }
            result.append(WLREDesiredAsset(
                assetID: assetID,
                trackID: record.trackID ?? record.entityID,
                assetVersion: version,
                eligibility: record.eligibility ?? .temporarilyUnavailable,
                expectedByteCount: record.byteCount,
                expectedSHA256: record.sha256,
                format: record.assetFormat,
                sourceKey: record.artworkURL
            ))
        }
        return result
    }
}

// MARK: - Manifest page encoding for the wire

public enum WLREManifestWire {
    /// Manifest pages travel as files when they are larger than the inline
    /// bound and as user info otherwise. `encode` always produces the exact
    /// canonical bytes that were digested.
    public static func encode(_ page: WLREManifestPage) throws -> Data {
        try WLRECodec.encode(page)
    }

    public static func encode(_ root: WLREManifestRoot) throws -> Data {
        try WLRECodec.encode(root)
    }

    public static func fitsInline(_ data: Data) -> Bool {
        data.count <= WLREConstants.maximumMessageBytes - 2_048
    }
}
