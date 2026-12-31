import Foundation

/// A `.watchface` package that passed structural validation. Listenify never
/// reads or rewrites the proprietary contents; it only checks what Apple
/// documents as safe for an app to check (file type, location, size).
public struct WFKValidatedNativeFace: Codable, Hashable, Sendable {
    public var fileName: String
    public var fileSizeBytes: Int64
    public var validatedAt: Date

    public init(fileName: String, fileSizeBytes: Int64, validatedAt: Date = Date()) {
        self.fileName = fileName
        self.fileSizeBytes = fileSizeBytes
        self.validatedAt = validatedAt
    }
}

/// Validation for imported files and shared designs. Everything here is
/// Foundation-only so it can run off the main actor and in tests.
public enum WFKPackageValidator {
    // MARK: Safe names

    /// Accepts only a single file name component made of safe characters.
    public static func isSafeFileName(_ name: String) -> Bool {
        guard !name.isEmpty, name.count <= 128 else { return false }
        guard name != ".", name != ".." else { return false }
        guard !name.contains("/"), !name.contains("\\"), !name.contains(":"), !name.contains("\0") else { return false }
        guard !name.hasPrefix(".") else { return false }
        let allowed = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-_.")
        return name.unicodeScalars.allSatisfy { allowed.contains($0) }
    }

    /// Returns a safe display file name, or nil when the name is unusable.
    public static func safeFileName(from name: String, fallbackExtension: String) -> String? {
        let last = name.split(whereSeparator: { $0 == "/" || $0 == "\\" }).last.map(String.init) ?? name
        let trimmed = last.trimmingCharacters(in: .whitespacesAndNewlines)
        guard isSafeFileName(trimmed) else { return nil }
        if (trimmed as NSString).pathExtension.isEmpty {
            return "\(trimmed).\(fallbackExtension)"
        }
        return trimmed
    }

    // MARK: File checks

    /// Reads a design share file after checking it is a regular file inside
    /// app-controlled storage, is not a symbolic link, and fits the size limit.
    public static func readDesignShareFile(at url: URL) throws -> WFKDesignSharePackage {
        let values: URLResourceValues
        do {
            values = try url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey])
        } catch {
            throw WFKError.importRejected("file is not readable")
        }
        guard values.isSymbolicLink != true else {
            throw WFKError.importRejected("symbolic links are not accepted")
        }
        guard values.isRegularFile == true else {
            throw WFKError.importRejected("not a regular file")
        }
        let size = values.fileSize ?? 0
        guard size > 0 else { throw WFKError.importRejected("file is empty") }
        guard size <= WFKConstants.maxDesignFileBytes else {
            throw WFKError.importTooLarge(limitBytes: WFKConstants.maxDesignFileBytes, actualBytes: size)
        }
        guard url.pathExtension.lowercased() == WFKConstants.designFileExtension else {
            throw WFKError.importRejected("unexpected file extension")
        }
        guard isSafeFileName(url.lastPathComponent) else {
            throw WFKError.importRejected("unsafe file name")
        }
        let data: Data
        do {
            data = try Data(contentsOf: url, options: [.mappedIfSafe])
        } catch {
            throw WFKError.importRejected("file could not be read")
        }
        return try WFKDesignCodec.decodeSharePackage(from: data)
    }

    /// Validates a `.watchface` package before it is offered for installation.
    ///
    /// Apple does not document the internal structure of these packages, so
    /// Listenify only checks the extension, file type, size, and that the file
    /// is local and not a symbolic link. It never inspects or rewrites the
    /// package contents.
    public static func validateNativeWatchFace(at url: URL) throws -> WFKValidatedNativeFace {
        guard url.isFileURL else {
            throw WFKError.invalidNativeFacePackage("not a local file URL")
        }
        guard url.pathExtension.lowercased() == WFKConstants.nativeFaceExtension else {
            throw WFKError.invalidNativeFacePackage("extension is not .watchface")
        }
        guard isSafeFileName(url.lastPathComponent) else {
            throw WFKError.invalidNativeFacePackage("unsafe file name")
        }
        let values: URLResourceValues
        do {
            values = try url.resourceValues(forKeys: [.isSymbolicLinkKey, .isDirectoryKey, .isRegularFileKey, .fileSizeKey])
        } catch {
            throw WFKError.invalidNativeFacePackage("file is missing")
        }
        guard values.isSymbolicLink != true else {
            throw WFKError.invalidNativeFacePackage("symbolic links are not accepted")
        }
        // A .watchface file is a package (directory) on Apple platforms. A
        // regular file is accepted only if it is non-empty so unusual but
        // legitimate exports are not rejected outright.
        guard values.isDirectory == true || values.isRegularFile == true else {
            throw WFKError.invalidNativeFacePackage("not a package or file")
        }
        let size = try packageSize(at: url)
        guard size > 0 else {
            throw WFKError.invalidNativeFacePackage("package is empty")
        }
        guard size <= Int64(WFKConstants.maxNativeFaceBytes) else {
            throw WFKError.importTooLarge(limitBytes: WFKConstants.maxNativeFaceBytes, actualBytes: Int(size))
        }
        return WFKValidatedNativeFace(fileName: url.lastPathComponent, fileSizeBytes: size)
    }

    public static func packageSize(at url: URL) throws -> Int64 {
        let values = try? url.resourceValues(forKeys: [.isDirectoryKey])
        guard values?.isDirectory == true else {
            let single = try? url.resourceValues(forKeys: [.fileSizeKey])
            return Int64(single?.fileSize ?? 0)
        }
        guard let enumerator = FileManager.default.enumerator(
            at: url,
            includingPropertiesForKeys: [.fileSizeKey, .isRegularFileKey, .isSymbolicLinkKey],
            options: [.skipsHiddenFiles]
        ) else { return 0 }
        var total: Int64 = 0
        var entries = 0
        for case let file as URL in enumerator {
            entries += 1
            // Reject absurdly deep packages before walking further.
            guard entries <= 512 else { throw WFKError.invalidNativeFacePackage("package has too many entries") }
            let values = try file.resourceValues(forKeys: [.isSymbolicLinkKey, .isRegularFileKey, .fileSizeKey])
            guard values.isSymbolicLink != true else {
                throw WFKError.invalidNativeFacePackage("package contains a symbolic link")
            }
            guard values.isRegularFile == true else { continue }
            total += Int64(values.fileSize ?? 0)
            guard total <= Int64(WFKConstants.maxNativeFaceBytes) else {
                throw WFKError.importTooLarge(limitBytes: WFKConstants.maxNativeFaceBytes, actualBytes: Int(total))
            }
        }
        return total
    }

    // MARK: Share package validation

    public static func validateSharePackage(_ package: WFKDesignSharePackage, design: WFKWatchFace) throws {
        guard !design.templateID.isEmpty, WFKPresetCatalog.template(id: design.templateID) != nil else {
            throw WFKError.unsupportedFaceTemplate(design.templateID)
        }
        guard design.name.count <= WFKConstants.maxDesignNameLength else {
            throw WFKError.importRejected("name is too long")
        }
        guard WFKValidationEngine.validateStructureReport(design).isValid else {
            throw WFKError.importRejected("design values are out of range")
        }
        guard design.compatibility.renderingMode == .inAppSimulated,
              design.compatibility.nativeTemplateIdentifier == nil else {
            // Shared Listenify designs never carry native installation claims.
            throw WFKError.importRejected("shared design claims native installation")
        }
        if let embedded = package.embeddedArtwork {
            guard embedded.isValid else {
                throw WFKError.importRejected("embedded artwork is invalid or too large")
            }
            guard let reference = design.style.artwork.reference, reference.isRedistributable else {
                throw WFKError.importRejected("embedded artwork is only allowed for user-provided images")
            }
        }
        let reference = design.style.artwork.reference
        if let reference {
            if let remote = reference.remoteURLString, !remote.isEmpty {
                // Shared designs never trigger automatic downloads.
                throw WFKError.importRejected("shared design contains a remote artwork URL")
            }
            if let file = reference.localFileName, !isSafeFileName(file) {
                throw WFKError.importRejected("unsafe artwork file name")
            }
        }
    }
}
