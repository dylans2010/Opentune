import Foundation
import AEFoundation

/// Controls what the diagnostic bundle is allowed to contain.
///
/// Both switches default to on: even a bundle the user explicitly exports must not leak their home
/// directory or the names of their recordings unless a caller deliberately opts out.
public struct AEDiagnosticRedactionPolicy: Codable, Sendable, Hashable {
    public var redactPaths: Bool
    public var redactFileNames: Bool
    public var userHomeDirectory: String?

    public init(
        redactPaths: Bool = true,
        redactFileNames: Bool = true,
        userHomeDirectory: String? = NSHomeDirectory()
    ) {
        self.redactPaths = redactPaths
        self.redactFileNames = redactFileNames
        self.userHomeDirectory = userHomeDirectory
    }

    public static let `default` = AEDiagnosticRedactionPolicy()

    public var summary: String {
        switch (redactPaths, redactFileNames) {
        case (true, true): "paths and file names redacted"
        case (true, false): "paths redacted"
        case (false, true): "file names redacted"
        case (false, false): "no redaction"
        }
    }

    /// Keys whose values are always replaced wholesale when path redaction is on.
    private static let sensitiveKeyFragments = ["path", "file", "url", "directory", "folder", "filename"]

    public func redact(_ text: String) -> String {
        var result = text
        if redactPaths {
            if let home = userHomeDirectory, !home.isEmpty {
                result = result.replacingOccurrences(of: home, with: "~")
            }
            result = Self.replacing(pattern: #"(?:/Users|/home)/[^/\s]+"#, in: result, with: "~")
            result = Self.replacing(pattern: #"/private/(?:var|tmp)/[^\s]+"#, in: result, with: "<temporary>")
            result = Self.replacing(pattern: #"[A-Za-z]:\\Users\\[^\\\s]+"#, in: result, with: "~")
        }
        if redactFileNames {
            result = Self.replacing(
                pattern: #"[\w .'&()\-]+\.(?:wav|wave|aiff?|caf|flac|alac|m4a|mp3|aac|opus|ogg|ae|aesidecar|sofa|mlmodel|onnx|bin)\b"#,
                in: result,
                with: "<file>",
                caseInsensitive: true
            )
        }
        return result
    }

    public func redact(fields: [String: String]) -> [String: String] {
        var output: [String: String] = [:]
        for (key, value) in fields {
            let lower = key.lowercased()
            if redactPaths, Self.sensitiveKeyFragments.contains(where: { lower.contains($0) }) {
                output[key] = "<redacted>"
            } else {
                output[key] = redact(value)
            }
        }
        return output
    }

    public func redact(_ event: AEDiagnosticEvent) -> AEDiagnosticEvent {
        var copy = event
        copy.message = redact(event.message)
        copy.fields = redact(fields: event.fields)
        return copy
    }

    private static func replacing(
        pattern: String,
        in text: String,
        with template: String,
        caseInsensitive: Bool = false
    ) -> String {
        guard !text.isEmpty else { return text }
        let options: NSRegularExpression.Options = caseInsensitive ? [.caseInsensitive] : []
        guard let regex = try? NSRegularExpression(pattern: pattern, options: options) else {
            return text
        }
        let range = NSRange(text.startIndex..<text.endIndex, in: text)
        return regex.stringByReplacingMatches(in: text, options: [], range: range, withTemplate: template)
    }
}

// MARK: - System information

/// Privacy-safe environment description. Contains no serial numbers, user names or file paths.
public struct AEDiagnosticSystemInfo: Codable, Sendable, Hashable {
    public var sdkVersion: String
    public var containerSpecVersion: String
    public var codecSpecVersion: String
    public var spatialSpecVersion: String
    public var analysisVersion: String
    public var buildFlags: [String]
    public var platform: String
    public var osVersion: String
    public var architecture: String
    public var processorCount: Int
    public var physicalMemoryBytes: UInt64
    public var thermalState: String?
    public var isLowPowerMode: Bool?

    public init(
        sdkVersion: String,
        containerSpecVersion: String,
        codecSpecVersion: String,
        spatialSpecVersion: String,
        analysisVersion: String,
        buildFlags: [String],
        platform: String,
        osVersion: String,
        architecture: String,
        processorCount: Int,
        physicalMemoryBytes: UInt64,
        thermalState: String? = nil,
        isLowPowerMode: Bool? = nil
    ) {
        self.sdkVersion = sdkVersion
        self.containerSpecVersion = containerSpecVersion
        self.codecSpecVersion = codecSpecVersion
        self.spatialSpecVersion = spatialSpecVersion
        self.analysisVersion = analysisVersion
        self.buildFlags = buildFlags
        self.platform = platform
        self.osVersion = osVersion
        self.architecture = architecture
        self.processorCount = processorCount
        self.physicalMemoryBytes = physicalMemoryBytes
        self.thermalState = thermalState
        self.isLowPowerMode = isLowPowerMode
    }

    public static func current() -> AEDiagnosticSystemInfo {
        let process = ProcessInfo.processInfo
        var platform = "unknown"
        #if os(macOS)
        platform = "macOS"
        #elseif os(iOS)
        platform = "iOS"
        #elseif os(Linux)
        platform = "Linux"
        #elseif os(visionOS)
        platform = "visionOS"
        #endif

        var architecture = "unknown"
        #if arch(arm64)
        architecture = "arm64"
        #elseif arch(x86_64)
        architecture = "x86_64"
        #endif

        var thermal: String?
        var lowPower: Bool?
        #if os(macOS) || os(iOS) || os(visionOS)
        switch process.thermalState {
        case .nominal: thermal = "nominal"
        case .fair: thermal = "fair"
        case .serious: thermal = "serious"
        case .critical: thermal = "critical"
        @unknown default: thermal = "unknown"
        }
        lowPower = process.isLowPowerModeEnabled
        #endif

        return AEDiagnosticSystemInfo(
            sdkVersion: AEVersionInfo.sdkVersion,
            containerSpecVersion: AEVersionInfo.containerSpecVersion,
            codecSpecVersion: AEVersionInfo.codecSpecVersion,
            spatialSpecVersion: AEVersionInfo.spatialSpecVersion,
            analysisVersion: AEVersionInfo.analysisVersion,
            buildFlags: AEVersionInfo.buildFlags,
            platform: platform,
            osVersion: process.operatingSystemVersionString,
            architecture: architecture,
            processorCount: process.processorCount,
            physicalMemoryBytes: process.physicalMemory,
            thermalState: thermal,
            isLowPowerMode: lowPower
        )
    }
}
