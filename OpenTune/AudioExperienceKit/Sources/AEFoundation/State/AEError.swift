import Foundation

/// The single error type crossing public API boundaries.
///
/// It is a struct so typed throws stay ergonomic and `Codable` for diagnostics exports.
public struct AEError: Error, Sendable, Hashable, Codable, CustomStringConvertible, LocalizedError {
    public enum Code: String, Codable, Sendable, Hashable {
        case invalidArgument
        case malformedContainer
        case unsupportedFormat
        case ioFailure
        case cancelled
        case verificationFailed
        case integrityFailure
        case capabilityUnavailable
        case limitExceeded
        case invalidState
        case notFound
        case internalFailure
    }

    public let code: Code
    public let message: String
    public let context: [String: String]

    public init(code: Code, message: String, context: [String: String] = [:]) {
        self.code = code
        self.message = message
        self.context = context
    }

    public var description: String { "\(code.rawValue): \(message)" }
    public var errorDescription: String? { message }

    public static func invalid(_ message: String, file: String = #fileID, line: Int = #line) -> AEError {
        AEError(code: .invalidArgument, message: message, context: ["site": "\(file):\(line)"])
    }

    public static func malformed(_ message: String) -> AEError {
        AEError(code: .malformedContainer, message: message)
    }

    public static func unsupported(_ message: String) -> AEError {
        AEError(code: .unsupportedFormat, message: message)
    }

    public static func invalidState(_ message: String) -> AEError {
        AEError(code: .invalidState, message: message)
    }

    public static func cancelled() -> AEError {
        AEError(code: .cancelled, message: "The operation was cancelled.")
    }

    public static func io(_ message: String, url: URL? = nil) -> AEError {
        AEError(code: .ioFailure, message: message, context: url.map { ["path": $0.lastPathComponent] } ?? [:])
    }

    public static func capability(_ message: String) -> AEError {
        AEError(code: .capabilityUnavailable, message: message)
    }

    public static func limit(_ message: String) -> AEError {
        AEError(code: .limitExceeded, message: message)
    }
}

/// Resource ceilings applied to every untrusted input.
public enum AELimits {
    public static let maximumChunkPayloadBytes = 512 * 1024 * 1024
    public static let maximumChunkCount = 4_096
    public static let maximumStreamCount = 128
    public static let maximumObjectCount = 256
    public static let maximumStemCount = 64
    public static let maximumArtworkBytes = 16 * 1024 * 1024
    public static let maximumMetadataBytes = 8 * 1024 * 1024
    public static let maximumSeekEntries = 1_000_000
    public static let maximumLPCOrder = 32
    public static let maximumBlockSize = 16_384
    public static let maximumDecompressionRatio = 32
    public static let maximumSampleRate: Double = 768_000
    public static let maximumChannels = 128
    public static let maximumContainerFileBytes: Int64 = 32 * 1024 * 1024 * 1024
}
