import Foundation

// MARK: - Cache

/// Minimal async cache contract used by the SDK and implemented by the host.
public protocol AECacheStore: Sendable {
    func data(forKey key: String) async throws(AEError) -> Data?
    func setData(_ data: Data, forKey key: String) async throws(AEError)
    func removeData(forKey key: String) async throws(AEError)
    func totalBytes() async -> Int64
}

// MARK: - Separation

/// Host-provided source separation. The SDK never ships or duplicates an ML pipeline.
public protocol AESourceSeparatorProvider: Sendable {
    var modelIdentifier: String { get }
    var modelVersion: String { get }
    var availableStemRoles: [String] { get }
    var requiresExplicitConsent: Bool { get }

    /// Separates `url` into stems written into `destination`, reporting normalized progress.
    func separate(
        url: URL,
        requestedStems: [String],
        destination: URL,
        progress: @Sendable (Double) -> Void
    ) async throws(AEError) -> [String: URL]
}

// MARK: - Hardware

/// A truthful description of the current output route.
public struct AEHardwareRoute: Codable, Sendable, Hashable, Identifiable {
    public enum Transport: String, Codable, Sendable, Hashable {
        case builtInSpeaker
        case builtInReceiver
        case wiredHeadphones
        case bluetooth
        case airPlay
        case carAudio
        case usbDAC
        case thunderbolt
        case hdmi
        case aggregate
        case unknown

        public var displayName: String {
            switch self {
            case .builtInSpeaker: "Built-in Speaker"
            case .builtInReceiver: "Built-in Receiver"
            case .wiredHeadphones: "Wired Headphones"
            case .bluetooth: "Bluetooth Wireless"
            case .airPlay: "AirPlay"
            case .carAudio: "Car Audio"
            case .usbDAC: "USB DAC"
            case .thunderbolt: "Thunderbolt Audio"
            case .hdmi: "HDMI"
            case .aggregate: "Aggregate Device"
            case .unknown: "Unknown Output"
            }
        }

        public var isWireless: Bool {
            self == .bluetooth || self == .airPlay
        }
    }

    public var id: String
    public var name: String
    public var transport: Transport
    public var nominalSampleRate: Double
    public var availableSampleRates: [Double]
    public var channelCount: Int
    public var isExclusive: Bool
    public var supportsHardwareVolume: Bool
    /// Codec reported by the platform for wireless routes, when the OS exposes it.
    public var transportCodec: String?

    public init(
        id: String,
        name: String,
        transport: Transport,
        nominalSampleRate: Double,
        availableSampleRates: [Double] = [],
        channelCount: Int = 2,
        isExclusive: Bool = false,
        supportsHardwareVolume: Bool = false,
        transportCodec: String? = nil
    ) {
        self.id = id
        self.name = name
        self.transport = transport
        self.nominalSampleRate = nominalSampleRate
        self.availableSampleRates = availableSampleRates
        self.channelCount = channelCount
        self.isExclusive = isExclusive
        self.supportsHardwareVolume = supportsHardwareVolume
        self.transportCodec = transportCodec
    }

    public var displayName: String {
        "\(name) · \(transport.displayName) · \(Int(nominalSampleRate)) Hz · \(channelCount) ch"
    }
}

/// Hardware discovery and control.
public protocol AEHardwareProvider: Sendable {
    func currentRoute() async -> AEHardwareRoute?
    func availableRoutes() async -> [AEHardwareRoute]
    /// Requests a nominal rate change on macOS. Returns the resulting rate.
    @discardableResult
    func requestSampleRate(_ sampleRate: Double) async throws(AEError) -> Double
    func setExclusiveAccess(_ enabled: Bool) async throws(AEError)
}

// MARK: - Host bridge

/// Host callbacks. All methods are fire-and-forget; the SDK never blocks audio on them.
public protocol AEHostBridge: Sendable {
    func nowPlayingDidChange(_ track: AETrackDescriptor?) async
    func signalPathDidChange(_ report: AESignalPathReport) async
    func optimizationStateDidChange(trackID: String, state: AEOptimizationState) async
    func log(_ event: AEDiagnosticEvent) async
}

public extension AEHostBridge {
    func nowPlayingDidChange(_ track: AETrackDescriptor?) async {}
    func signalPathDidChange(_ report: AESignalPathReport) async {}
    func optimizationStateDidChange(trackID: String, state: AEOptimizationState) async {}
    func log(_ event: AEDiagnosticEvent) async {}
}

/// Optional host library hooks so the SDK can read metadata without importing the host.
public protocol AEHostLibraryHook: Sendable {
    /// Absolute locations of playable originals for a track identifier.
    func localURLs(forTrackID trackID: String) async -> [URL]
    /// A stable content identity for the track, when the host already computed one.
    func contentIdentifier(forTrackID trackID: String) async -> String?
    /// Lyrics lines with superclock timing, when the host has them.
    func synchronizedLyrics(forTrackID trackID: String) async -> [AETimedLyricLine]
}

public extension AEHostLibraryHook {
    func localURLs(forTrackID trackID: String) async -> [URL] { [] }
    func contentIdentifier(forTrackID trackID: String) async -> String? { nil }
    func synchronizedLyrics(forTrackID trackID: String) async -> [AETimedLyricLine] { [] }
}

/// One timed lyric line shared between the host and the SDK.
public struct AETimedLyricLine: Codable, Sendable, Hashable, Identifiable {
    public var id: String
    public var text: String
    public var startTicks: Int64
    public var endTicks: Int64?
    public var locale: String?

    public init(id: String = UUID().uuidString, text: String, startTicks: Int64, endTicks: Int64? = nil, locale: String? = nil) {
        self.id = id
        self.text = text
        self.startTicks = startTicks
        self.endTicks = endTicks
        self.locale = locale
    }
}
