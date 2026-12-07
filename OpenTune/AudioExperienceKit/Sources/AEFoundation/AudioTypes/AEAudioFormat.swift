import Foundation

// MARK: - Sample formats

/// Integer or floating point PCM sample encodings supported by Audio Experience.
///
/// Integer formats are stored right-aligned in `Int32` containers; the unused high bits are
/// required to be zero for valid buffers (they are sign-extended on conversion).
public enum AESampleFormat: String, Codable, Sendable, CaseIterable, Hashable {
    case int16
    case int24
    case int32
    case float32

    public var bitDepth: Int {
        switch self {
        case .int16: 16
        case .int24: 24
        case .int32, .float32: 32
        }
    }

    public var bytesPerSample: Int { bitDepth / 8 }

    public var isInteger: Bool {
        switch self {
        case .float32: false
        default: true
        }
    }

    public var isFloatingPoint: Bool { !isInteger }

    /// A human readable label that never overstates fidelity.
    public var displayName: String {
        switch self {
        case .int16: "16-bit"
        case .int24: "24-bit"
        case .int32: "32-bit integer"
        case .float32: "32-bit float"
        }
    }

    /// The integer range representable by this format (ignored for float).
    public var integerRange: ClosedRange<Int64> {
        switch self {
        case .int16: -32_768...32_767
        case .int24: -8_388_608...8_388_607
        case .int32: -2_147_483_648...2_147_483_647
        case .float32: -2_147_483_648...2_147_483_647
        }
    }
}

// MARK: - Channel layouts

/// Channel topologies understood by the container, codec and spatial engine.
///
/// Ambisonic layouts are ACN ordered and SN3D normalized.
public enum AEChannelLayout: Codable, Sendable, Hashable {
    case mono
    case stereo
    case stereo21
    case quad
    case surround51
    case surround71
    case surround514
    case surround714
    case ambisonic(order: Int)
    case discrete(count: Int)

    public var channelCount: Int {
        switch self {
        case .mono: 1
        case .stereo: 2
        case .stereo21: 3
        case .quad: 4
        case .surround51: 6
        case .surround71: 8
        case .surround514: 10
        case .surround714: 12
        case .ambisonic(let order): (order + 1) * (order + 1)
        case .discrete(let count): count
        }
    }

    /// Speaker labels in canonical order.
    public var labels: [String] {
        switch self {
        case .mono: ["M"]
        case .stereo: ["L", "R"]
        case .stereo21: ["L", "R", "LFE"]
        case .quad: ["FL", "FR", "BL", "BR"]
        case .surround51: ["FL", "FR", "C", "LFE", "SL", "SR"]
        case .surround71: ["FL", "FR", "C", "LFE", "BL", "BR", "SL", "SR"]
        case .surround514: ["FL", "FR", "C", "LFE", "SL", "SR", "TFL", "TFR", "TRL", "TRR"]
        case .surround714: ["FL", "FR", "C", "LFE", "BL", "BR", "SL", "SR", "TFL", "TFR", "TRL", "TRR"]
        case .ambisonic(let order): Self.ambisonicLabels(order: order)
        case .discrete(let count): (0..<max(0, count)).map { "CH\($0 + 1)" }
        }
    }

    private static func ambisonicLabels(order: Int) -> [String] {
        let names = ["W", "Y", "Z", "X", "V", "T", "R", "S", "U", "Q", "O", "M", "K", "L", "N", "P"]
        return (0..<((order + 1) * (order + 1))).map { index in
            index < names.count ? "ACN\(index) \(names[index])" : "ACN\(index)"
        }
    }

    public var isAmbisonic: Bool {
        if case .ambisonic = self { return true }
        return false
    }

    public var ambisonicOrder: Int? {
        if case .ambisonic(let order) = self { return order }
        return nil
    }

    /// A short, upgradeable integer identifier used by the binary container.
    public var registryCode: UInt16 {
        switch self {
        case .mono: 1
        case .stereo: 2
        case .stereo21: 3
        case .quad: 4
        case .surround51: 5
        case .surround71: 6
        case .surround514: 7
        case .surround714: 8
        case .ambisonic(let order): UInt16(100 + max(0, min(order, 3)))
        case .discrete(let count): UInt16(200 + max(0, min(count, 128)))
        }
    }

    public init?(registryCode: UInt16, channelCount: Int) {
        switch registryCode {
        case 1: self = .mono
        case 2: self = .stereo
        case 3: self = .stereo21
        case 4: self = .quad
        case 5: self = .surround51
        case 6: self = .surround71
        case 7: self = .surround514
        case 8: self = .surround714
        case 101...103: self = .ambisonic(order: Int(registryCode - 100))
        case 200...328: self = .discrete(count: channelCount)
        default: return nil
        }
    }
}

// MARK: - Format

/// A complete PCM stream description.
public struct AEAudioFormat: Codable, Sendable, Hashable {
    public var sampleRate: Double
    public var sampleFormat: AESampleFormat
    public var channelLayout: AEChannelLayout
    /// Identifier such as `AELC`, `ALAC`, `FLAC`, `LPCM`, `AAC`, `MP3`.
    public var codec: String

    public init(
        sampleRate: Double,
        sampleFormat: AESampleFormat,
        channelLayout: AEChannelLayout,
        codec: String = "LPCM"
    ) {
        self.sampleRate = sampleRate
        self.sampleFormat = sampleFormat
        self.channelLayout = channelLayout
        self.codec = codec
    }

    public var channelCount: Int { channelLayout.channelCount }

    public var isValid: Bool {
        sampleRate >= 8_000 && sampleRate <= 768_000
            && (1...128).contains(channelCount)
            && !codec.isEmpty
    }

    public func validated() throws(AEError) -> AEAudioFormat {
        guard isValid else {
            throw AEError(
                code: .invalidArgument,
                message: "Unsupported audio format (\(sampleRate) Hz, \(sampleFormat.rawValue), \(channelCount) ch)."
            )
        }
        return self
    }

    public static let cdStereo = AEAudioFormat(sampleRate: 44_100, sampleFormat: .int16, channelLayout: .stereo)
    public static let hiResStereo = AEAudioFormat(sampleRate: 96_000, sampleFormat: .int24, channelLayout: .stereo)
}
