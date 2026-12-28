import Foundation

/// Every failure the engine reports. Messages are user-presentable; they never
/// contain pairing codes, secrets or tokens.
public enum WSEError: Error, Equatable, Sendable, LocalizedError {
    // Transport and validation
    case sessionUnsupported
    case sessionNotActivated
    case notReachable
    case timeout
    case malformedEnvelope
    case unsupportedProtocolVersion(Int)
    case expired
    case accountMismatch
    case unknownDevice(String)
    case unexpectedDestination(String)
    case payloadTooLarge(Int)
    case duplicateMessage
    case staleRevision(Int64)
    case notPaired
    case unauthorized

    // Pairing
    case noActivePairingCode
    case pairingCodeExpired
    case pairingCodeMismatch
    case pairingCodeUsed
    case tooManyVerificationAttempts
    case pairingSessionExpired
    case pairingSessionNotFound
    case pairingRevoked
    case invalidPairingResponse

    // Snapshot and import
    case snapshotNotFound
    case snapshotIncompatible(String)
    case snapshotChecksumMismatch
    case snapshotSizeMismatch(expected: Int64, actual: Int64)
    case snapshotTooLarge(Int64)
    case snapshotSegmentMissing(Int)
    case snapshotSegmentMismatch(Int)
    case snapshotMalformed
    case snapshotRecordMismatch(String)
    case insufficientStorage(needed: Int64, available: Int64)

    // Compression
    case compressionFailed
    case compressionUnsupported

    // Synchronization
    case journalGap(Int64)
    case mutationRejected(String)
    case missingDependency(String)
    case storageUnavailable
    case transactionFailed

    // Transfer queue
    case transferSourceMissing
    case transferFailed(String)

    public var errorDescription: String? {
        switch self {
        case .sessionUnsupported: return "WatchConnectivity is not supported on this device."
        case .sessionNotActivated: return "The watch connection is not active yet."
        case .notReachable: return "The Apple Watch is not reachable right now."
        case .timeout: return "The other device did not answer in time."
        case .malformedEnvelope: return "The message could not be read."
        case .unsupportedProtocolVersion: return "Update Listenify on both devices to sync."
        case .expired: return "The request expired. Try again."
        case .accountMismatch: return "This Apple Watch belongs to another Listenify account."
        case .unknownDevice: return "This device is not paired with Listenify."
        case .unexpectedDestination: return "The message was addressed to another device."
        case .payloadTooLarge: return "The message is too large."
        case .duplicateMessage: return "This message was already handled."
        case .staleRevision: return "A newer library state is already here."
        case .notPaired: return "Pair the Apple Watch first."
        case .unauthorized: return "Listenify could not authorize this device."
        case .noActivePairingCode: return "Generate a pairing code on your iPhone first."
        case .pairingCodeExpired: return "The pairing code expired. Generate a new code."
        case .pairingCodeMismatch: return "The code did not match. Check both screens."
        case .pairingCodeUsed: return "This pairing code was already used."
        case .tooManyVerificationAttempts: return "Too many wrong codes. Generate a new code."
        case .pairingSessionExpired: return "The pairing session expired. Start again."
        case .pairingSessionNotFound: return "The pairing session was not found."
        case .pairingRevoked: return "This Apple Watch was removed from Listenify."
        case .invalidPairingResponse: return "The pairing answer could not be read."
        case .snapshotNotFound: return "The library snapshot is not available."
        case .snapshotIncompatible(let reason): return "The library snapshot is not compatible: \(reason)"
        case .snapshotChecksumMismatch: return "The library snapshot was corrupted during transfer."
        case .snapshotSizeMismatch: return "The library snapshot size does not match."
        case .snapshotTooLarge: return "The library snapshot is larger than Listenify accepts."
        case .snapshotSegmentMissing: return "Part of the library snapshot is missing."
        case .snapshotSegmentMismatch: return "A library snapshot part was corrupted."
        case .snapshotMalformed: return "The library snapshot could not be read."
        case .snapshotRecordMismatch(let what): return "The library snapshot failed its check: \(what)."
        case .insufficientStorage(let needed, let available):
            return "\(ByteCountFormatter.string(fromByteCount: needed, countStyle: .file)) needed, \(ByteCountFormatter.string(fromByteCount: available, countStyle: .file)) free."
        case .compressionFailed: return "The library could not be compressed."
        case .compressionUnsupported: return "This compression format is not supported."
        case .journalGap: return "The recent changes are no longer available. A fresh library copy is needed."
        case .mutationRejected(let reason): return "A change was not accepted: \(reason)"
        case .missingDependency(let id): return "A change refers to a missing item (\(id))."
        case .storageUnavailable: return "Listenify storage is not available."
        case .transactionFailed: return "The library could not be saved."
        case .transferSourceMissing: return "A file for transfer is missing."
        case .transferFailed(let message): return message
        }
    }
}

/// Result of checking one pairing code.
public enum WSEPairingCodeValidation: Equatable, Sendable {
    case valid
    case invalidCode
    case expired
    case noActiveCode
    case alreadyUsed
    case tooManyAttempts
}

/// A mutation rejection carried back to the sending device.
public struct WSEMutationRejection: Codable, Sendable, Equatable {
    public var mutationID: String
    public var reason: String

    public init(mutationID: String, reason: String) {
        self.mutationID = mutationID
        self.reason = reason
    }
}
