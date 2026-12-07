import Foundation

// MARK: - EQ band

/// One parametric EQ band. Dynamic parameters are ignored unless `isDynamic` is set.
public struct AEEQBand: Codable, Sendable, Hashable, Identifiable {
    public enum FilterType: String, Codable, Sendable, CaseIterable, Hashable {
        case highPass
        case lowPass
        case lowShelf
        case highShelf
        case peaking
        case notch
        case tiltShelf
        case allPass

        public var displayName: String {
            switch self {
            case .highPass: "High-Pass"
            case .lowPass: "Low-Pass"
            case .lowShelf: "Low Shelf"
            case .highShelf: "High Shelf"
            case .peaking: "Peaking"
            case .notch: "Notch"
            case .tiltShelf: "Tilt Shelf"
            case .allPass: "All-Pass"
            }
        }
    }

    public enum ChannelTarget: String, Codable, Sendable, CaseIterable, Hashable {
        case stereo
        case dualMono
        case midSide
    }

    public var id: UUID
    public var type: FilterType
    public var frequency: Double
    public var gainDB: Double
    public var q: Double
    public var slopeDBPerOctave: Double
    public var isEnabled: Bool
    public var isDynamic: Bool
    public var thresholdDB: Double
    public var attackMilliseconds: Double
    public var releaseMilliseconds: Double
    public var ratio: Double
    public var rangeDB: Double
    public var channelTarget: ChannelTarget

    public init(
        id: UUID = UUID(),
        type: FilterType,
        frequency: Double,
        gainDB: Double = 0,
        q: Double = 0.707,
        slopeDBPerOctave: Double = 12,
        isEnabled: Bool = true,
        isDynamic: Bool = false,
        thresholdDB: Double = -24,
        attackMilliseconds: Double = 10,
        releaseMilliseconds: Double = 120,
        ratio: Double = 2,
        rangeDB: Double = 6,
        channelTarget: ChannelTarget = .stereo
    ) {
        self.id = id
        self.type = type
        self.frequency = frequency
        self.gainDB = gainDB
        self.q = q
        self.slopeDBPerOctave = slopeDBPerOctave
        self.isEnabled = isEnabled
        self.isDynamic = isDynamic
        self.thresholdDB = thresholdDB
        self.attackMilliseconds = attackMilliseconds
        self.releaseMilliseconds = releaseMilliseconds
        self.ratio = ratio
        self.rangeDB = rangeDB
        self.channelTarget = channelTarget
    }

    private enum CodingKeys: String, CodingKey {
        case id, type, frequency, gainDB, q, slopeDBPerOctave, isEnabled, isDynamic
        case thresholdDB, attackMilliseconds, releaseMilliseconds, ratio, rangeDB, channelTarget
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        type = try c.decodeIfPresent(FilterType.self, forKey: .type) ?? .peaking
        frequency = try c.decodeIfPresent(Double.self, forKey: .frequency) ?? 1_000
        gainDB = try c.decodeIfPresent(Double.self, forKey: .gainDB) ?? 0
        q = try c.decodeIfPresent(Double.self, forKey: .q) ?? 0.707
        slopeDBPerOctave = try c.decodeIfPresent(Double.self, forKey: .slopeDBPerOctave) ?? 12
        isEnabled = try c.decodeIfPresent(Bool.self, forKey: .isEnabled) ?? true
        isDynamic = try c.decodeIfPresent(Bool.self, forKey: .isDynamic) ?? false
        thresholdDB = try c.decodeIfPresent(Double.self, forKey: .thresholdDB) ?? -24
        attackMilliseconds = try c.decodeIfPresent(Double.self, forKey: .attackMilliseconds) ?? 10
        releaseMilliseconds = try c.decodeIfPresent(Double.self, forKey: .releaseMilliseconds) ?? 120
        ratio = try c.decodeIfPresent(Double.self, forKey: .ratio) ?? 2
        rangeDB = try c.decodeIfPresent(Double.self, forKey: .rangeDB) ?? 6
        channelTarget = try c.decodeIfPresent(ChannelTarget.self, forKey: .channelTarget) ?? .stereo
    }
}

// MARK: - Limiter

/// True-peak limiter configuration.
public struct AELimiterConfiguration: Codable, Sendable, Hashable {
    public var isEnabled: Bool
    public var ceilingDBTP: Double
    public var lookaheadMilliseconds: Double
    public var releaseMilliseconds: Double
    public var oversamplingFactor: Int

    public init(
        isEnabled: Bool = true,
        ceilingDBTP: Double = -1.0,
        lookaheadMilliseconds: Double = 3.0,
        releaseMilliseconds: Double = 120,
        oversamplingFactor: Int = 4
    ) {
        self.isEnabled = isEnabled
        self.ceilingDBTP = ceilingDBTP
        self.lookaheadMilliseconds = lookaheadMilliseconds
        self.releaseMilliseconds = releaseMilliseconds
        self.oversamplingFactor = oversamplingFactor
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        isEnabled = try c.decodeIfPresent(Bool.self, forKey: .isEnabled) ?? true
        ceilingDBTP = try c.decodeIfPresent(Double.self, forKey: .ceilingDBTP) ?? -1.0
        lookaheadMilliseconds = try c.decodeIfPresent(Double.self, forKey: .lookaheadMilliseconds) ?? 3.0
        releaseMilliseconds = try c.decodeIfPresent(Double.self, forKey: .releaseMilliseconds) ?? 120
        oversamplingFactor = try c.decodeIfPresent(Int.self, forKey: .oversamplingFactor) ?? 4
    }
}

// MARK: - DSP configuration

/// Everything the render graph compiler needs. Sent to the real-time engine as an immutable snapshot.
public struct AEDSPConfiguration: Codable, Sendable, Hashable {
    public enum Precision: String, Codable, Sendable, CaseIterable, Hashable {
        case float32
        case float64

        public var displayName: String {
            switch self {
            case .float32: "32-bit float"
            case .float64: "64-bit float"
            }
        }
    }

    public enum DitherMode: String, Codable, Sendable, CaseIterable, Hashable {
        case off
        case tpdf
        case noiseShaped

        public var displayName: String {
            switch self {
            case .off: "Off"
            case .tpdf: "TPDF"
            case .noiseShaped: "Noise Shaped"
            }
        }
    }

    public enum LoudnessMode: String, Codable, Sendable, CaseIterable, Hashable {
        case off
        case track
        case album

        public var displayName: String {
            switch self {
            case .off: "Off"
            case .track: "Track"
            case .album: "Album"
            }
        }
    }

    public var precision: Precision
    public var oversamplingFactor: Int
    public var isLinearPhaseEQ: Bool
    public var eqBands: [AEEQBand]
    public var limiter: AELimiterConfiguration
    public var isISO226Enabled: Bool
    public var isCrossfeedEnabled: Bool
    public var crossfeedAmount: Double
    public var isDynamicRangeManagementEnabled: Bool
    public var isBassEnhancementEnabled: Bool
    public var dither: DitherMode
    public var loudnessMode: LoudnessMode
    public var targetLUFS: Double
    public var preampDB: Double
    public var headphoneProfileID: String?
    public var audiogramCompensationDB: [Double]
    public var volume: Double

    public init(
        precision: Precision = .float64,
        oversamplingFactor: Int = 4,
        isLinearPhaseEQ: Bool = false,
        eqBands: [AEEQBand] = [],
        limiter: AELimiterConfiguration = AELimiterConfiguration(),
        isISO226Enabled: Bool = false,
        isCrossfeedEnabled: Bool = false,
        crossfeedAmount: Double = 0.3,
        isDynamicRangeManagementEnabled: Bool = false,
        isBassEnhancementEnabled: Bool = false,
        dither: DitherMode = .tpdf,
        loudnessMode: LoudnessMode = .off,
        targetLUFS: Double = -14,
        preampDB: Double = 0,
        headphoneProfileID: String? = nil,
        audiogramCompensationDB: [Double] = [],
        volume: Double = 1
    ) {
        self.precision = precision
        self.oversamplingFactor = oversamplingFactor
        self.isLinearPhaseEQ = isLinearPhaseEQ
        self.eqBands = eqBands
        self.limiter = limiter
        self.isISO226Enabled = isISO226Enabled
        self.isCrossfeedEnabled = isCrossfeedEnabled
        self.crossfeedAmount = crossfeedAmount
        self.isDynamicRangeManagementEnabled = isDynamicRangeManagementEnabled
        self.isBassEnhancementEnabled = isBassEnhancementEnabled
        self.dither = dither
        self.loudnessMode = loudnessMode
        self.targetLUFS = targetLUFS
        self.preampDB = preampDB
        self.headphoneProfileID = headphoneProfileID
        self.audiogramCompensationDB = audiogramCompensationDB
        self.volume = volume
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        precision = try c.decodeIfPresent(Precision.self, forKey: .precision) ?? .float64
        oversamplingFactor = try c.decodeIfPresent(Int.self, forKey: .oversamplingFactor) ?? 4
        isLinearPhaseEQ = try c.decodeIfPresent(Bool.self, forKey: .isLinearPhaseEQ) ?? false
        eqBands = try c.decodeIfPresent([AEEQBand].self, forKey: .eqBands) ?? []
        limiter = try c.decodeIfPresent(AELimiterConfiguration.self, forKey: .limiter) ?? AELimiterConfiguration()
        isISO226Enabled = try c.decodeIfPresent(Bool.self, forKey: .isISO226Enabled) ?? false
        isCrossfeedEnabled = try c.decodeIfPresent(Bool.self, forKey: .isCrossfeedEnabled) ?? false
        crossfeedAmount = try c.decodeIfPresent(Double.self, forKey: .crossfeedAmount) ?? 0.3
        isDynamicRangeManagementEnabled = try c.decodeIfPresent(Bool.self, forKey: .isDynamicRangeManagementEnabled) ?? false
        isBassEnhancementEnabled = try c.decodeIfPresent(Bool.self, forKey: .isBassEnhancementEnabled) ?? false
        dither = try c.decodeIfPresent(DitherMode.self, forKey: .dither) ?? .tpdf
        loudnessMode = try c.decodeIfPresent(LoudnessMode.self, forKey: .loudnessMode) ?? .off
        targetLUFS = try c.decodeIfPresent(Double.self, forKey: .targetLUFS) ?? -14
        preampDB = try c.decodeIfPresent(Double.self, forKey: .preampDB) ?? 0
        headphoneProfileID = try c.decodeIfPresent(String.self, forKey: .headphoneProfileID)
        audiogramCompensationDB = try c.decodeIfPresent([Double].self, forKey: .audiogramCompensationDB) ?? []
        volume = try c.decodeIfPresent(Double.self, forKey: .volume) ?? 1
    }

    /// The configuration with every optional processor disabled. Original Audio uses this.
    public static var bypass: AEDSPConfiguration {
        var config = AEDSPConfiguration(limiter: AELimiterConfiguration(isEnabled: false), dither: .off, volume: 1)
        config.oversamplingFactor = 1
        return config
    }

    public var hasActiveProcessing: Bool {
        isISO226Enabled || isCrossfeedEnabled || isDynamicRangeManagementEnabled
            || isBassEnhancementEnabled || loudnessMode != .off
            || limiter.isEnabled || !eqBands.isEmpty
            || !audiogramCompensationDB.isEmpty || preampDB != 0
    }

    public func sanitized() -> AEDSPConfiguration {
        var copy = self
        copy.oversamplingFactor = [1, 2, 4, 8].contains(oversamplingFactor) ? oversamplingFactor : 4
        copy.eqBands = eqBands.map { band in
            var sanitized = band
            sanitized.frequency = min(max(band.frequency, 10), 24_000)
            sanitized.gainDB = min(max(band.gainDB, -36), 36)
            sanitized.q = min(max(band.q, 0.1), 24)
            sanitized.rangeDB = min(max(band.rangeDB, 0), 24)
            return sanitized
        }
        copy.targetLUFS = min(max(targetLUFS, -40), -5)
        copy.volume = min(max(volume, 0), 1)
        copy.limiter.ceilingDBTP = min(max(limiter.ceilingDBTP, -12), 0)
        return copy
    }
}
