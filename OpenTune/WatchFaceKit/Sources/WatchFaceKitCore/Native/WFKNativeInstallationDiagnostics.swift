import Foundation

/// Sanitized diagnostic view of native template preparation and installation.
///
/// It contains identifiers, statuses, versions and sanitized relative paths
/// only. It never includes authentication tokens, account identifiers, full
/// container paths, artwork or music library data.
public struct WFKNativeInstallationDiagnosticsSnapshot: Codable, Hashable, Sendable {
    public var selectedPresetID: String?
    public var resolvedTemplateID: String?
    public var templateSource: String?
    public var resourceFileName: String?
    /// Sanitized location: at most the last two path components, prefixed
    /// with `…/`. Never the full app container path.
    public var resourceURL: String?
    public var resourceAvailable: Bool
    public var integrityStatus: String?
    public var compatibilityStatus: String
    public var templateVersion: Int?
    public var releaseStatus: String?
    public var downloadStatus: String
    public var installationState: String
    public var systemErrorDomain: String?
    public var systemErrorCode: Int?
    public var complicationRegistrationStatus: String
    public var templateRegistryCount: Int
    public var featureEnabled: Bool
    public var generatedAt: Date
    public var notes: [String]

    public init(
        selectedPresetID: String? = nil,
        resolvedTemplateID: String? = nil,
        templateSource: String? = nil,
        resourceFileName: String? = nil,
        resourceURL: String? = nil,
        resourceAvailable: Bool = false,
        integrityStatus: String? = nil,
        compatibilityStatus: String = "unknown",
        templateVersion: Int? = nil,
        releaseStatus: String? = nil,
        downloadStatus: String = "idle",
        installationState: String = "idle",
        systemErrorDomain: String? = nil,
        systemErrorCode: Int? = nil,
        complicationRegistrationStatus: String = "unknown",
        templateRegistryCount: Int = 0,
        featureEnabled: Bool = false,
        generatedAt: Date = Date(),
        notes: [String] = []
    ) {
        self.selectedPresetID = selectedPresetID
        self.resolvedTemplateID = resolvedTemplateID
        self.templateSource = templateSource
        self.resourceFileName = resourceFileName
        self.resourceURL = resourceURL
        self.resourceAvailable = resourceAvailable
        self.integrityStatus = integrityStatus
        self.compatibilityStatus = compatibilityStatus
        self.templateVersion = templateVersion
        self.releaseStatus = releaseStatus
        self.downloadStatus = downloadStatus
        self.installationState = installationState
        self.systemErrorDomain = systemErrorDomain
        self.systemErrorCode = systemErrorCode
        self.complicationRegistrationStatus = complicationRegistrationStatus
        self.templateRegistryCount = templateRegistryCount
        self.featureEnabled = featureEnabled
        self.generatedAt = generatedAt
        self.notes = notes
    }

    /// Keeps at most the last two path components. Handles both `/` and `\`.
    public static func sanitizePath(_ path: String) -> String {
        let parts = path
            .split(whereSeparator: { $0 == "/" || $0 == "\\" })
            .map(String.init)
            .filter { !$0.isEmpty && $0 != "." && $0 != ".." }
        guard !parts.isEmpty else { return "…" }
        return "…/" + parts.suffix(2).joined(separator: "/")
    }

    /// Sanitized path for a file URL, or the file name when no URL is known.
    public static func sanitizedLocation(fileURL: URL?, fileName: String?) -> String? {
        if let fileURL, fileURL.isFileURL {
            return sanitizePath(fileURL.path)
        }
        if let fileName, !fileName.isEmpty {
            return sanitizePath(fileName)
        }
        return nil
    }

    /// Stable JSON suitable for copying into a bug report. Contains only the
    /// fields above; callers must not add credentials.
    public func sanitizedJSON() -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        encoder.dateEncodingStrategy = .iso8601
        guard let data = try? encoder.encode(self),
              let text = String(data: data, encoding: .utf8) else {
            return "{}"
        }
        return text
    }
}

/// Builds diagnostics snapshots from the resolver output and the installation
/// state machine. Pure and deterministic so tests can check redaction.
public enum WFKNativeInstallationDiagnosticsBuilder {
    public static func snapshot(
        presetID: String?,
        resolution: WFKNativeTemplateResolution?,
        state: WFKNativeInstallationState,
        device: WFKDeviceProfile?,
        featureEnabled: Bool,
        registryCount: Int,
        downloadProgress: Double? = nil,
        complicationRegistrationStatus: String,
        now: Date = Date()
    ) -> WFKNativeInstallationDiagnosticsSnapshot {
        let template = resolution?.template
        let fileURL = resolution?.fileURL
        let failure = state.failure
        let integration: String?
        if let template {
            integration = template.validationStatus.rawValue
        } else if let candidate = resolution?.candidates.first {
            integration = candidate.validationStatus.rawValue
        } else {
            integration = nil
        }
        let compatibility: String
        if let resolution {
            compatibility = resolution.status == .incompatible || resolution.status == .unsupported || resolution.status == .missingResource || resolution.status == .integrityFailure || resolution.status == .revoked
                ? "\(resolution.status.rawValue): \(resolution.summary)"
                : "\(resolution.status.rawValue)"
        } else {
            compatibility = "unresolved"
        }
        let downloadStatus: String
        if let progress = downloadProgress {
            downloadStatus = "downloading \(Int((min(max(progress, 0), 1) * 100).rounded()))%"
        } else if let progress = state.progress {
            downloadStatus = "downloading \(Int((min(max(progress, 0), 1) * 100).rounded()))%"
        } else if let source = resolution?.source, source == .cached {
            downloadStatus = "cached"
        } else if let source = resolution?.source, source == .bundled {
            downloadStatus = "bundled"
        } else if resolution?.status == .downloadRequired {
            downloadStatus = "download required"
        } else {
            downloadStatus = "idle"
        }
        var notes: [String] = []
        if let device {
            notes.append("watchPaired=\(device.isPaired ? "true" : "false")")
            if device.hasKnownWatchOSVersion {
                notes.append("watchOS=\(device.watchOSVersion)")
            } else {
                notes.append("watchOS=unknown")
            }
            notes.append("watchModel=\(device.model.hasKnownIdentityForDiagnostics ? device.model.rawValue : "unknown")")
        } else {
            notes.append("watch=none")
        }
        if let summary = resolution?.summary {
            notes.append(summary)
        }
        return WFKNativeInstallationDiagnosticsSnapshot(
            selectedPresetID: presetID,
            resolvedTemplateID: template?.id,
            templateSource: resolution?.source?.rawValue ?? template?.distributionSource.rawValue,
            resourceFileName: fileURL?.lastPathComponent ?? template?.fileName,
            resourceURL: WFKNativeInstallationDiagnosticsSnapshot.sanitizedLocation(fileURL: fileURL, fileName: template?.fileName),
            resourceAvailable: resolution?.isInstallable ?? false,
            integrityStatus: integration,
            compatibilityStatus: compatibility,
            templateVersion: template?.resourceVersion,
            releaseStatus: template?.releaseStatus.rawValue,
            downloadStatus: downloadStatus,
            installationState: state.diagnosticName,
            systemErrorDomain: failure?.systemError?.domain,
            systemErrorCode: failure?.systemError?.code,
            complicationRegistrationStatus: complicationRegistrationStatus,
            templateRegistryCount: registryCount,
            featureEnabled: featureEnabled,
            generatedAt: now,
            notes: notes
        )
    }
}

private extension WFKWatchModel {
    /// `.unknown` is the only value that means the model could not be read.
    var hasKnownIdentityForDiagnostics: Bool { self != .unknown }
}
