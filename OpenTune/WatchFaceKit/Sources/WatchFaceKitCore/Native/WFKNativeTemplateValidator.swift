import Foundation

/// One problem found when validating a template resource.
public enum WFKNativeTemplateValidationIssue: String, Codable, Hashable, Sendable {
    case missingResource
    case unreadable
    case unsafeFileName
    case unsupportedExtension
    case symbolicLink
    case emptyResource
    case tooLarge
    case unsupportedResourceType
    case checksumMissing
    case checksumMalformed
    case checksumMismatch
    case sizeMismatch

    public var message: String {
        switch self {
        case .missingResource: return "The template file is not available on this device."
        case .unreadable: return "The template file could not be read."
        case .unsafeFileName: return "The template file name is not safe."
        case .unsupportedExtension: return "The template file is not a .watchface file."
        case .symbolicLink: return "The template resource is a symbolic link."
        case .emptyResource: return "The template file is empty."
        case .tooLarge: return "The template file is larger than the supported limit."
        case .unsupportedResourceType: return "The template resource is not a file or watch face package."
        case .checksumMissing: return "The template has no recorded checksum."
        case .checksumMalformed: return "The recorded template checksum is not valid."
        case .checksumMismatch: return "The template file does not match its recorded checksum."
        case .sizeMismatch: return "The template file size does not match the template catalog."
        }
    }
}

/// Result of inspecting one template resource on disk. `status` is what the
/// resolver and registry use to decide whether a template may be offered.
public struct WFKNativeTemplateValidationReport: Codable, Hashable, Sendable {
    public var descriptorID: String
    public var fileName: String
    public var status: WFKNativeTemplateValidationStatus
    public var resourceAvailable: Bool
    public var expectedSHA256: String?
    public var actualSHA256: String?
    public var expectedSizeBytes: Int64?
    public var actualSizeBytes: Int64?
    public var issues: [WFKNativeTemplateValidationIssue]

    public init(
        descriptorID: String,
        fileName: String,
        status: WFKNativeTemplateValidationStatus,
        resourceAvailable: Bool,
        expectedSHA256: String? = nil,
        actualSHA256: String? = nil,
        expectedSizeBytes: Int64? = nil,
        actualSizeBytes: Int64? = nil,
        issues: [WFKNativeTemplateValidationIssue] = []
    ) {
        self.descriptorID = descriptorID
        self.fileName = fileName
        self.status = status
        self.resourceAvailable = resourceAvailable
        self.expectedSHA256 = expectedSHA256
        self.actualSHA256 = actualSHA256
        self.expectedSizeBytes = expectedSizeBytes
        self.actualSizeBytes = actualSizeBytes
        self.issues = issues
    }

    public var isValidated: Bool { status == .validated }
}

/// Validates template resources without inspecting or changing Apple's
/// proprietary `.watchface` contents. Checks cover what Listenify can know
/// safely: safe name, extension, readable file or package, size bounds and
/// the SHA-256 recorded in the registry.
public enum WFKNativeTemplateValidator {
    public static func inspect(
        descriptor: WFKNativeTemplateDescriptor,
        fileURL: URL?
    ) -> WFKNativeTemplateValidationReport {
        guard WFKPackageValidator.isSafeFileName(descriptor.fileName) else {
            return WFKNativeTemplateValidationReport(
                descriptorID: descriptor.id,
                fileName: descriptor.fileName,
                status: .invalidResource,
                resourceAvailable: false,
                expectedSHA256: descriptor.sha256,
                issues: [.unsafeFileName]
            )
        }
        guard (descriptor.fileName as NSString).pathExtension.lowercased() == WFKConstants.nativeFaceExtension else {
            return WFKNativeTemplateValidationReport(
                descriptorID: descriptor.id,
                fileName: descriptor.fileName,
                status: .invalidResource,
                resourceAvailable: false,
                expectedSHA256: descriptor.sha256,
                issues: [.unsupportedExtension]
            )
        }
        guard let fileURL, FileManager.default.fileExists(atPath: fileURL.path) else {
            return WFKNativeTemplateValidationReport(
                descriptorID: descriptor.id,
                fileName: descriptor.fileName,
                status: .missingResource,
                resourceAvailable: false,
                expectedSHA256: descriptor.sha256,
                issues: [.missingResource]
            )
        }

        let values = try? fileURL.resourceValues(forKeys: [
            .isSymbolicLinkKey, .isDirectoryKey, .isRegularFileKey,
        ])
        if values?.isSymbolicLink == true {
            return WFKNativeTemplateValidationReport(
                descriptorID: descriptor.id,
                fileName: descriptor.fileName,
                status: .invalidResource,
                resourceAvailable: false,
                expectedSHA256: descriptor.sha256,
                issues: [.symbolicLink]
            )
        }
        guard values?.isDirectory == true || values?.isRegularFile == true else {
            return WFKNativeTemplateValidationReport(
                descriptorID: descriptor.id,
                fileName: descriptor.fileName,
                status: .invalidResource,
                resourceAvailable: false,
                expectedSHA256: descriptor.sha256,
                issues: [.unsupportedResourceType]
            )
        }

        let rawChecksum = descriptor.sha256?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if rawChecksum.isEmpty {
            let integrity = WFKTemplateIntegrityValidator.verify(at: fileURL, expectedSHA256: nil, expectedSizeBytes: nil)
            return WFKNativeTemplateValidationReport(
                descriptorID: descriptor.id,
                fileName: descriptor.fileName,
                status: .missingChecksum,
                resourceAvailable: integrity.issue != .unreadable && integrity.issue != .symbolicLink,
                expectedSHA256: nil,
                actualSHA256: integrity.actualSHA256,
                expectedSizeBytes: descriptor.fileSizeBytes > 0 ? descriptor.fileSizeBytes : nil,
                actualSizeBytes: integrity.actualSizeBytes,
                issues: [.checksumMissing]
            )
        }

        let integrity = WFKTemplateIntegrityValidator.verify(
            at: fileURL,
            expectedSHA256: rawChecksum,
            expectedSizeBytes: descriptor.fileSizeBytes > 0 ? descriptor.fileSizeBytes : nil
        )
        if integrity.isValid {
            if let size = integrity.actualSizeBytes, size > 0,
               size <= Int64(WFKConstants.maxNativeFaceBytes) {
                return WFKNativeTemplateValidationReport(
                    descriptorID: descriptor.id,
                    fileName: descriptor.fileName,
                    status: .validated,
                    resourceAvailable: true,
                    expectedSHA256: integrity.expectedSHA256,
                    actualSHA256: integrity.actualSHA256,
                    expectedSizeBytes: descriptor.fileSizeBytes > 0 ? descriptor.fileSizeBytes : nil,
                    actualSizeBytes: integrity.actualSizeBytes,
                    issues: []
                )
            }
            let actualBytes = integrity.actualSizeBytes ?? 0
            return WFKNativeTemplateValidationReport(
                descriptorID: descriptor.id,
                fileName: descriptor.fileName,
                status: .invalidResource,
                resourceAvailable: true,
                expectedSHA256: integrity.expectedSHA256,
                actualSHA256: integrity.actualSHA256,
                expectedSizeBytes: descriptor.fileSizeBytes,
                actualSizeBytes: integrity.actualSizeBytes,
                issues: [actualBytes == 0 ? .emptyResource : .tooLarge]
            )
        }

        let issue: WFKNativeTemplateValidationIssue
        let status: WFKNativeTemplateValidationStatus
        var available = true
        switch integrity.issue {
        case .checksumMismatch:
            issue = .checksumMismatch
            status = .integrityMismatch
        case .checksumMalformed:
            issue = .checksumMalformed
            status = .integrityMismatch
        case .sizeMismatch:
            issue = .sizeMismatch
            status = .integrityMismatch
        case .checksumMissing:
            issue = .checksumMissing
            status = .missingChecksum
        case .emptyResource:
            issue = .emptyResource
            status = .invalidResource
        case .tooLarge:
            issue = .tooLarge
            status = .invalidResource
        case .missingFile:
            issue = .missingResource
            status = .missingResource
            available = false
        case .symbolicLink:
            issue = .symbolicLink
            status = .invalidResource
            available = false
        case .unreadable, .none:
            issue = .unreadable
            status = .invalidResource
            available = false
        case .unsupportedResourceType:
            issue = .unsupportedResourceType
            status = .invalidResource
            available = false
        }
        return WFKNativeTemplateValidationReport(
            descriptorID: descriptor.id,
            fileName: descriptor.fileName,
            status: status,
            resourceAvailable: available,
            expectedSHA256: integrity.expectedSHA256,
            actualSHA256: integrity.actualSHA256,
            expectedSizeBytes: descriptor.fileSizeBytes > 0 ? descriptor.fileSizeBytes : nil,
            actualSizeBytes: integrity.actualSizeBytes,
            issues: [issue]
        )
    }

    /// Quick structural check for downloaded bytes before they are cached.
    public static func validateDownload(
        data: Data,
        descriptor: WFKNativeTemplateDescriptor
    ) -> WFKTemplateIntegrityResult {
        guard WFKPackageValidator.isSafeFileName(descriptor.fileName),
              (descriptor.fileName as NSString).pathExtension.lowercased() == WFKConstants.nativeFaceExtension else {
            return WFKTemplateIntegrityResult(
                isValid: false,
                expectedSHA256: descriptor.sha256,
                expectedSizeBytes: descriptor.fileSizeBytes > 0 ? descriptor.fileSizeBytes : nil,
                actualSizeBytes: Int64(data.count),
                issue: .unsupportedResourceType
            )
        }
        return WFKTemplateIntegrityValidator.verify(
            data: data,
            expectedSHA256: descriptor.sha256,
            expectedSizeBytes: descriptor.fileSizeBytes > 0 ? descriptor.fileSizeBytes : nil
        )
    }
}
