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
        // The watch plays downloaded audio through its own WPEPlaybackEngine
        // (AVPlayer + AVAudioSession), so independent and offline playback are
        // real. Provider streams are still resolved on the iPhone — the watch
        // never claims it can stream.
        capabilities.supportsIndependentPlayback = true
        capabilities.supportsStreaming = false
        capabilities.supportsOfflinePlayback = true
        // The Digital Crown drives system volume during local playback and
        // companion volume through SwiftUI's digitalCrownRotation otherwise.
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

    /// Free space on the watch's data volume, measured through
    /// `WSEStorageCapacityManager`. Returns 0 only when every capacity API
    /// failed — callers that make keep/discard decisions must use
    /// `storageMeasurement()` and treat nil as *unknown*, not empty.
    static func availableStorage() -> Int64 {
        storageMeasurement().availableBytes ?? 0
    }

    /// Full capacity reading for the volume holding the app's stores.
    static func storageMeasurement(capacityOf url: URL? = nil) -> WSEStorageMeasurement {
        WSEStorageCapacityManager.shared.measure(capacityOf: url)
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
