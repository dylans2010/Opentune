import Foundation
import AEFoundation

/// An honest capability audit: what this build can do, what it cannot, and why.
public struct AECapabilityAudit: Codable, Sendable, Hashable {
    public struct Entry: Codable, Sendable, Hashable {
        public var capability: String
        public var isSupported: Bool

        public init(capability: String, isSupported: Bool) {
            self.capability = capability
            self.isSupported = isSupported
        }
    }

    public var entries: [Entry]
    public var limitations: [String]
    public var environment: [String: String]

    public init(entries: [Entry], limitations: [String], environment: [String: String]) {
        self.entries = entries
        self.limitations = limitations
        self.environment = environment
    }

    public var supported: [String] { entries.filter(\.isSupported).map(\.capability) }
    public var unsupported: [String] { entries.filter { !$0.isSupported }.map(\.capability) }

    public var text: String {
        var lines = ["Audio Experience capabilities"]
        for entry in entries {
            lines.append("  \(entry.isSupported ? "✓" : "✗") \(entry.capability)")
        }
        if !limitations.isEmpty {
            lines.append("")
            lines.append("Limitations:")
            for limitation in limitations { lines.append("  • \(limitation)") }
        }
        return lines.joined(separator: "\n")
    }
}

/// Formats `AECapabilityMatrix` truthfully. The formatter can only repeat booleans that the
/// matrix actually contains; it never infers a capability from the platform name.
public enum AECapabilityAuditFormatter {
    private static func capabilityEntries() -> [(String, (AECapabilityMatrix) -> Bool)] {
        [
        ("AELC decode", { $0.decodeAELC }),
        ("AELC encode", { $0.encodeAELC }),
        ("ALAC decode", { $0.decodeALAC }),
        ("FLAC decode", { $0.decodeFLAC }),
        ("PCM decode", { $0.decodePCM }),
        ("Lossy decode", { $0.decodeLossy }),
        ("AEBF container read", { $0.containerRead }),
        ("AEBF container write", { $0.containerWrite }),
        ("Reed-Solomon recovery", { $0.fecRecovery }),
        ("Native stems", { $0.nativeStems }),
        ("Native spatial objects", { $0.nativeSpatialObjects }),
        ("Higher-order ambisonics", { $0.hoaRendering }),
        ("Binaural rendering", { $0.binauralRendering }),
        ("Head tracking", { $0.headTracking }),
        ("Hardware sample-rate matching", { $0.hardwareRateMatch }),
        ("Exclusive device access", { $0.exclusiveHogMode }),
        ("Musical analysis", { $0.mirAnalysis }),
        ("Stem separation", { $0.stemSeparation }),
        ("Optimization scheduling", { $0.optimizationScheduling }),
        ("Offline rendering", { $0.offlineRendering }),
        ("Hardware route known", { $0.hardwareRouteKnown }),
        ]
    }

    public static func audit(
        _ capabilities: AECapabilityMatrix,
        environment: [String: String] = AECapabilityAuditFormatter.defaultEnvironment()
    ) -> AECapabilityAudit {
        AECapabilityAudit(
            entries: capabilityEntries().map { name, accessor in
                AECapabilityAudit.Entry(capability: name, isSupported: accessor(capabilities))
            },
            limitations: capabilities.limitations,
            environment: environment
        )
    }

    public static func defaultEnvironment() -> [String: String] {
        var values: [String: String] = [
            "sdk": AEVersionInfo.sdkVersion,
            "container": AEVersionInfo.containerSpecVersion,
            "codec": AEVersionInfo.codecSpecVersion,
            "analysis": AEVersionInfo.analysisVersion,
            "build": AEVersionInfo.buildFlags.joined(separator: ","),
        ]
        #if os(macOS)
        values["platform"] = "macOS"
        #elseif os(iOS)
        values["platform"] = "iOS"
        #elseif os(Linux)
        values["platform"] = "Linux"
        #else
        values["platform"] = "unknown"
        #endif
        return values
    }
}
