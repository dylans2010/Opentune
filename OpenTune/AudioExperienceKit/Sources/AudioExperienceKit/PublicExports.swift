import Foundation

@_exported import AEFoundation

public enum AudioExperienceBrand {
    public static let technologyName = "Audio Experience"
    public static let optimizationBadgeText = "Listenify Optimized"
    public static let containerExtension = "ae"
    public static let containerUTType = "com.opentune.audio-experience"
}

public typealias AudioExperienceConfiguration = AEConfiguration
public typealias AudioExperienceProcessingMode = AEProcessingMode
public typealias AudioExperienceError = AEError
public typealias AudioExperienceProvenance = AESourceProvenance
public typealias AudioExperienceSignalPath = AESignalPathReport
public typealias AudioExperienceTelemetry = AERealtimeTelemetry

public enum AudioExperienceVersion {
    public static var sdk: String { AEVersionInfo.sdkVersion }
    public static var containerSpec: String { AEVersionInfo.containerSpecVersion }
    public static var codecSpec: String { AEVersionInfo.codecSpecVersion }
    public static var summary: String { AEVersionInfo.summary }
    public static var buildFlags: [String] { AEVersionInfo.buildFlags }
}

public struct AEDefaultHostBridge: AEHostBridge {
    public init() {}
}

public actor AEConfigurationStore {
    public private(set) var url: URL
    private var cached: AEConfiguration?

    public init(url: URL) {
        self.url = url
    }

    public func load() -> AEConfiguration {
        if let cached { return cached }
        guard let data = try? Data(contentsOf: url),
              let decoded = try? JSONDecoder().decode(AEConfiguration.self, from: data)
        else {
            cached = .default
            return .default
        }
        cached = decoded
        return decoded
    }

    public func save(_ configuration: AEConfiguration) throws(AEError) {
        do {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.sortedKeys]
            let data = try encoder.encode(configuration)
            try data.write(to: url, options: [.atomic])
            cached = configuration
        } catch {
            throw .io("Unable to persist the Audio Experience configuration.", url: url)
        }
    }
}
