import Foundation

/// One problem found while fingerprinting or verifying a template resource.
public enum WFKTemplateIntegrityIssue: String, Codable, Hashable, Sendable {
    case checksumMissing
    case checksumMalformed
    case checksumMismatch
    case sizeMismatch
    case emptyResource
    case tooLarge
    case unreadable
    case missingFile
    case symbolicLink
    case unsupportedResourceType

    public var message: String {
        switch self {
        case .checksumMissing:
            return "The template has no recorded SHA-256 checksum."
        case .checksumMalformed:
            return "The recorded template checksum is not a valid SHA-256 value."
        case .checksumMismatch:
            return "The template file does not match its recorded checksum."
        case .sizeMismatch:
            return "The template file size does not match the template catalog."
        case .emptyResource:
            return "The template file is empty."
        case .tooLarge:
            return "The template file is larger than the supported limit."
        case .unreadable:
            return "The template file could not be read."
        case .missingFile:
            return "The template file is missing."
        case .symbolicLink:
            return "The template resource is a symbolic link, which is not accepted."
        case .unsupportedResourceType:
            return "The template resource is not a file or a watch face package."
        }
    }
}

/// Result of fingerprinting or verifying one watch face template resource.
public struct WFKTemplateIntegrityResult: Codable, Hashable, Sendable {
    public var isValid: Bool
    public var expectedSHA256: String?
    public var actualSHA256: String?
    public var expectedSizeBytes: Int64?
    public var actualSizeBytes: Int64?
    public var issue: WFKTemplateIntegrityIssue?

    public init(
        isValid: Bool,
        expectedSHA256: String? = nil,
        actualSHA256: String? = nil,
        expectedSizeBytes: Int64? = nil,
        actualSizeBytes: Int64? = nil,
        issue: WFKTemplateIntegrityIssue? = nil
    ) {
        self.isValid = isValid
        self.expectedSHA256 = expectedSHA256
        self.actualSHA256 = actualSHA256
        self.expectedSizeBytes = expectedSizeBytes
        self.actualSizeBytes = actualSizeBytes
        self.issue = issue
    }
}

/// Fingerprint of a template resource. A single-file `.watchface` is hashed by
/// its bytes. A directory package is hashed deterministically over its sorted
/// regular files so every device and the registration tool agree on one value.
public struct WFKTemplateFingerprint: Codable, Hashable, Sendable {
    public var sha256: String
    public var sizeBytes: Int64
    public var isDirectory: Bool

    public init(sha256: String, sizeBytes: Int64, isDirectory: Bool) {
        self.sha256 = sha256
        self.sizeBytes = sizeBytes
        self.isDirectory = isDirectory
    }
}

/// Integrity checks shared by the registry, download manager and cache.
/// Listenify never reads the internal structure of `.watchface` packages; it
/// only fingerprints the bytes Apple's Watch app exported.
public enum WFKTemplateIntegrityValidator {
    /// Canonical checksum string: lower-case, trimmed, exactly 64 hex digits.
    public static func normalizeChecksum(_ raw: String?) -> String? {
        guard let raw else { return nil }
        let value = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard value.count == 64, value.unicodeScalars.allSatisfy({ scalar in
            (scalar.value >= 48 && scalar.value <= 57) || (scalar.value >= 97 && scalar.value <= 102)
        }) else { return nil }
        return value
    }

    public static func sha256Hex(_ data: Data) -> String {
        WFKSHA256.hex(data)
    }

    /// Computes the fingerprint of a local file or directory package.
    /// Throws `WFKError.invalidNativeFacePackage` for unreadable or unsafe
    /// resources (symbolic links, empty resources, oversized resources).
    public static func fingerprint(at url: URL) throws -> WFKTemplateFingerprint {
        guard url.isFileURL else {
            throw WFKError.invalidNativeFacePackage("not a local file URL")
        }
        let values: URLResourceValues
        do {
            values = try url.resourceValues(forKeys: [
                .isSymbolicLinkKey, .isDirectoryKey, .isRegularFileKey, .fileSizeKey,
            ])
        } catch {
            throw WFKError.invalidNativeFacePackage("file is missing")
        }
        guard values.isSymbolicLink != true else {
            throw WFKError.invalidNativeFacePackage("symbolic links are not accepted")
        }
        if values.isDirectory == true {
            return try fingerprintDirectory(at: url)
        }
        guard values.isRegularFile == true else {
            throw WFKError.invalidNativeFacePackage("resource is not a file or package")
        }
        let data: Data
        do {
            data = try Data(contentsOf: url, options: [.mappedIfSafe])
        } catch {
            throw WFKError.invalidNativeFacePackage("file could not be read")
        }
        guard !data.isEmpty else {
            throw WFKError.invalidNativeFacePackage("package is empty")
        }
        guard data.count <= WFKConstants.maxNativeFaceBytes else {
            throw WFKError.importTooLarge(limitBytes: WFKConstants.maxNativeFaceBytes, actualBytes: data.count)
        }
        return WFKTemplateFingerprint(sha256: sha256Hex(data), sizeBytes: Int64(data.count), isDirectory: false)
    }

    /// Deterministic digest of a directory package: for each regular file in
    /// sorted relative-path order, hash `relativePath`, 0x00, `size`, 0x00,
    /// the raw 32-byte SHA-256 of its bytes, and 0x0A.
    public static func fingerprintDirectory(at url: URL) throws -> WFKTemplateFingerprint {
        let fm = FileManager.default
        guard let enumerator = fm.enumerator(
            at: url,
            includingPropertiesForKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey],
            options: [.skipsHiddenFiles]
        ) else {
            throw WFKError.invalidNativeFacePackage("package could not be read")
        }
        let basePath = url.standardizedFileURL.path
        var entries: [(relativePath: String, fileURL: URL)] = []
        var visited = 0
        for case let fileURL as URL in enumerator {
            visited += 1
            guard visited <= 512 else {
                throw WFKError.invalidNativeFacePackage("package has too many entries")
            }
            let values: URLResourceValues
            do {
                values = try fileURL.resourceValues(forKeys: [.isSymbolicLinkKey, .isRegularFileKey])
            } catch {
                throw WFKError.invalidNativeFacePackage("package entry could not be read")
            }
            guard values.isSymbolicLink != true else {
                throw WFKError.invalidNativeFacePackage("package contains a symbolic link")
            }
            guard values.isRegularFile == true else { continue }
            let standardized = fileURL.standardizedFileURL.path
            guard standardized.hasPrefix(basePath + "/") else {
                throw WFKError.invalidNativeFacePackage("package entry is outside the package")
            }
            let relative = String(standardized.dropFirst(basePath.count + 1))
            entries.append((relative, fileURL))
        }
        entries.sort { $0.relativePath < $1.relativePath }
        guard !entries.isEmpty else {
            throw WFKError.invalidNativeFacePackage("package is empty")
        }
        var digestInput = Data()
        var total: Int64 = 0
        for entry in entries {
            let data: Data
            do {
                data = try Data(contentsOf: entry.fileURL, options: [.mappedIfSafe])
            } catch {
                throw WFKError.invalidNativeFacePackage("package entry could not be read")
            }
            total += Int64(data.count)
            guard total <= Int64(WFKConstants.maxNativeFaceBytes) else {
                throw WFKError.importTooLarge(limitBytes: WFKConstants.maxNativeFaceBytes, actualBytes: Int(total))
            }
            digestInput.append(contentsOf: entry.relativePath.utf8)
            digestInput.append(0x00)
            digestInput.append(contentsOf: String(data.count).utf8)
            digestInput.append(0x00)
            digestInput.append(WFKSHA256.hash(data))
            digestInput.append(0x0a)
        }
        guard total > 0 else {
            throw WFKError.invalidNativeFacePackage("package is empty")
        }
        return WFKTemplateFingerprint(sha256: sha256Hex(digestInput), sizeBytes: total, isDirectory: true)
    }

    /// Verifies downloaded or cached bytes against the catalog metadata.
    public static func verify(
        data: Data,
        expectedSHA256: String?,
        expectedSizeBytes: Int64? = nil
    ) -> WFKTemplateIntegrityResult {
        guard let raw = expectedSHA256, !raw.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return WFKTemplateIntegrityResult(
                isValid: false,
                expectedSHA256: nil,
                actualSHA256: data.isEmpty ? nil : sha256Hex(data),
                expectedSizeBytes: expectedSizeBytes,
                actualSizeBytes: Int64(data.count),
                issue: .checksumMissing
            )
        }
        guard let expected = normalizeChecksum(raw) else {
            return WFKTemplateIntegrityResult(
                isValid: false,
                expectedSHA256: raw,
                actualSHA256: data.isEmpty ? nil : sha256Hex(data),
                expectedSizeBytes: expectedSizeBytes,
                actualSizeBytes: Int64(data.count),
                issue: .checksumMalformed
            )
        }
        guard !data.isEmpty else {
            return WFKTemplateIntegrityResult(
                isValid: false,
                expectedSHA256: expected,
                actualSHA256: nil,
                expectedSizeBytes: expectedSizeBytes,
                actualSizeBytes: 0,
                issue: .emptyResource
            )
        }
        guard data.count <= WFKConstants.maxNativeFaceBytes else {
            return WFKTemplateIntegrityResult(
                isValid: false,
                expectedSHA256: expected,
                actualSHA256: nil,
                expectedSizeBytes: expectedSizeBytes,
                actualSizeBytes: Int64(data.count),
                issue: .tooLarge
            )
        }
        if let expectedSizeBytes, expectedSizeBytes > 0, Int64(data.count) != expectedSizeBytes {
            return WFKTemplateIntegrityResult(
                isValid: false,
                expectedSHA256: expected,
                actualSHA256: sha256Hex(data),
                expectedSizeBytes: expectedSizeBytes,
                actualSizeBytes: Int64(data.count),
                issue: .sizeMismatch
            )
        }
        let actual = sha256Hex(data)
        guard actual == expected else {
            return WFKTemplateIntegrityResult(
                isValid: false,
                expectedSHA256: expected,
                actualSHA256: actual,
                expectedSizeBytes: expectedSizeBytes,
                actualSizeBytes: Int64(data.count),
                issue: .checksumMismatch
            )
        }
        return WFKTemplateIntegrityResult(
            isValid: true,
            expectedSHA256: expected,
            actualSHA256: actual,
            expectedSizeBytes: expectedSizeBytes,
            actualSizeBytes: Int64(data.count),
            issue: nil
        )
    }

    /// Verifies a local file or directory package against catalog metadata.
    public static func verify(
        at url: URL,
        expectedSHA256: String?,
        expectedSizeBytes: Int64? = nil
    ) -> WFKTemplateIntegrityResult {
        guard FileManager.default.fileExists(atPath: url.path) else {
            return WFKTemplateIntegrityResult(
                isValid: false,
                expectedSHA256: expectedSHA256,
                expectedSizeBytes: expectedSizeBytes,
                issue: .missingFile
            )
        }
        let resourceFingerprint: WFKTemplateFingerprint
        do {
            resourceFingerprint = try Self.fingerprint(at: url)
        } catch let error as WFKError {
            let issue: WFKTemplateIntegrityIssue
            switch error {
            case .importTooLarge:
                issue = .tooLarge
            case .invalidNativeFacePackage(let reason) where reason.contains("symbolic link"):
                issue = .symbolicLink
            case .invalidNativeFacePackage(let reason) where reason.contains("empty"):
                issue = .emptyResource
            default:
                issue = .unreadable
            }
            return WFKTemplateIntegrityResult(
                isValid: false,
                expectedSHA256: expectedSHA256,
                expectedSizeBytes: expectedSizeBytes,
                issue: issue
            )
        } catch {
            return WFKTemplateIntegrityResult(
                isValid: false,
                expectedSHA256: expectedSHA256,
                expectedSizeBytes: expectedSizeBytes,
                issue: .unreadable
            )
        }
        guard let raw = expectedSHA256, !raw.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return WFKTemplateIntegrityResult(
                isValid: false,
                expectedSHA256: nil,
                actualSHA256: resourceFingerprint.sha256,
                expectedSizeBytes: expectedSizeBytes,
                actualSizeBytes: resourceFingerprint.sizeBytes,
                issue: .checksumMissing
            )
        }
        guard let expected = normalizeChecksum(raw) else {
            return WFKTemplateIntegrityResult(
                isValid: false,
                expectedSHA256: raw,
                actualSHA256: resourceFingerprint.sha256,
                expectedSizeBytes: expectedSizeBytes,
                actualSizeBytes: resourceFingerprint.sizeBytes,
                issue: .checksumMalformed
            )
        }
        if let expectedSizeBytes, expectedSizeBytes > 0, resourceFingerprint.sizeBytes != expectedSizeBytes {
            return WFKTemplateIntegrityResult(
                isValid: false,
                expectedSHA256: expected,
                actualSHA256: resourceFingerprint.sha256,
                expectedSizeBytes: expectedSizeBytes,
                actualSizeBytes: resourceFingerprint.sizeBytes,
                issue: .sizeMismatch
            )
        }
        guard resourceFingerprint.sha256 == expected else {
            return WFKTemplateIntegrityResult(
                isValid: false,
                expectedSHA256: expected,
                actualSHA256: resourceFingerprint.sha256,
                expectedSizeBytes: expectedSizeBytes,
                actualSizeBytes: resourceFingerprint.sizeBytes,
                issue: .checksumMismatch
            )
        }
        return WFKTemplateIntegrityResult(
            isValid: true,
            expectedSHA256: expected,
            actualSHA256: resourceFingerprint.sha256,
            expectedSizeBytes: expectedSizeBytes,
            actualSizeBytes: resourceFingerprint.sizeBytes,
            issue: nil
        )
    }
}
