import Foundation
import WatchKit

/// Reads what this watch and this build can really do. Each check is public
/// API; anything the system does not expose stays false.
enum LWCapabilitiesDetector {
    static func detect() -> LWDeviceCapabilities {
        var capabilities = LWDeviceCapabilities()
        let info = ProcessInfo.processInfo
        capabilities.systemVersion = info.operatingSystemVersionString
            .replacingOccurrences(of: "Version ", with: "")
            .replacingOccurrences(of: " (Build ", with: " (")
        capabilities.modelIdentifier = hardwareIdentifier()
        capabilities.availableStorageBytes = availableStorage()
        // watchOS exposes no public check for cellular hardware. The watch app
        // asks the iPhone to decide what to send; it never claims a radio.
        capabilities.isCellular = false
        // Listenify resolves every provider stream on the iPhone (Innertube and
        // the AVPlayer pipeline live there). The watch therefore never streams
        // on its own and never pretends it played something.
        capabilities.supportsIndependentPlayback = false
        capabilities.supportsStreaming = false
        capabilities.supportsOfflinePlayback = false
        // The Digital Crown is public through SwiftUI's digitalCrownRotation;
        // it adjusts companion volume only, never system volume directly.
        capabilities.supportsCrownVolume = true
        return capabilities
    }

    static func hardwareIdentifier() -> String? {
        var info = utsname()
        guard uname(&info) == 0 else { return nil }
        let identifier = withUnsafeBytes(of: &info.machine) { raw -> String in
            let bytes = raw.prefix { $0 != 0 }
            return String(decoding: bytes, as: UTF8.self)
        }
        return identifier.isEmpty ? nil : identifier
    }

    /// Free space the volume reports. watchOS has no important-usage estimate,
    /// so this is the plain free capacity.
    static func availableStorage() -> Int64 {
        let url = URL(fileURLWithPath: NSHomeDirectory(), isDirectory: true)
        let values = try? url.resourceValues(forKeys: [.volumeAvailableCapacityKey])
        if let capacity = values?.volumeAvailableCapacity, capacity > 0 {
            return Int64(capacity)
        }
        return 0
    }

    static func deviceName() -> String {
        let name = WKInterfaceDevice.current().name
        return name.isEmpty ? "Apple Watch" : name
    }

    static func screenSize() -> CGSize {
        WKInterfaceDevice.current().screenBounds.size
    }

    static func appVersion() -> (version: String, build: String) {
        let bundle = Bundle.main
        let version = bundle.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "—"
        let build = bundle.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "—"
        return (version, build)
    }

    /// Public capability report sent to the iPhone, which shows it in setup.
    static func report() -> LCWCapabilities {
        let detected = detect()
        return LCWCapabilities(
            supportsCompanionPlayback: true,
            supportsIndependentPlayback: detected.supportsIndependentPlayback,
            supportsStreaming: detected.supportsStreaming,
            supportsOfflinePlayback: detected.supportsOfflinePlayback,
            supportsLyrics: true,
            supportsDJ: true,
            supportsSmartShuffle: true,
            supportsRadio: false,
            supportsComplications: false,
            supportsCrownVolume: detected.supportsCrownVolume,
            availableStorageBytes: detected.availableStorageBytes,
            audioRouteKinds: []
        )
    }
}
