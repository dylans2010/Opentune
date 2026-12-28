import Foundation

/// Validates and dispatches every inbound envelope. One router for the whole app,
/// so replay protection and revision ordering cannot disagree with each other.
@MainActor
final class LWMessageRouter: ObservableObject {
    @Published private(set) var lastReceivedType: LCWMessageType?
    @Published private(set) var lastRejection: String?
    @Published private(set) var routedCount = 0
    @Published private(set) var rejectedCount = 0

    private var handlers: [LCWMessageType: (LCWEnvelope) -> Void] = [:]
    private var replay = LCWReplayGuard()
    private var gate = LCWRevisionGate()

    var localInstallationID: String = ""
    var accountScope: String?
    var knownInstallations: Set<String> = []
    var isPaired = false

    /// Message kinds allowed before application-level pairing completes.
    private static let unpairedAllowed: Set<LCWMessageType> = [
        .hello, .helloReply, .capabilityReport, .pairingRequest, .pairingChallenge,
        .pairingResponse, .pairingApproved, .pairingRejected, .pairingCancelled,
        .authorizationGrant, .authorizationStatus, .ping, .pong,
    ]

    func register(_ types: [LCWMessageType], handler: @escaping (LCWEnvelope) -> Void) {
        for type in types {
            handlers[type] = handler
        }
    }

    func setPaired(_ paired: Bool, accountScope: String?, knownInstallations: Set<String>) {
        self.isPaired = paired
        self.accountScope = accountScope
        self.knownInstallations = knownInstallations
        if !paired {
            gate.reset()
        }
    }

    /// Routes one envelope. Returns false when it was refused; the reason is in
    /// `lastRejection` for diagnostics.
    @discardableResult
    func route(_ envelope: LCWEnvelope) -> Bool {
        let context = LCWValidationContext(
            accountScope: accountScope,
            knownInstallations: isPaired ? knownInstallations : [],
            localInstallationID: localInstallationID.isEmpty ? nil : localInstallationID
        )
        do {
            try envelope.validate(context)
        } catch {
            reject("Refused \(envelope.type.rawValue): \(describe(error))")
            LWDiagnostics.shared.increment("rejected")
            return false
        }

        guard isPaired || Self.unpairedAllowed.contains(envelope.type) else {
            reject("Refused \(envelope.type.rawValue): not paired")
            return false
        }

        guard replay.accept(envelope.messageID) else {
            reject("Ignored duplicate \(envelope.type.rawValue)")
            return false
        }

        if let topic = revisionTopic(for: envelope.type), envelope.revision > 0 {
            guard gate.accept(topic: topic, revision: envelope.revision) else {
                reject("Ignored older \(envelope.type.rawValue) revision \(envelope.revision)")
                return false
            }
        }

        guard let handler = handlers[envelope.type] else {
            reject("No handler for \(envelope.type.rawValue)")
            return false
        }

        lastReceivedType = envelope.type
        routedCount += 1
        LWDiagnostics.shared.record(.inbound, type: envelope.type, bytes: envelope.payload.count)
        LWDiagnostics.shared.set("pendingCommands", to: 0)
        handler(envelope)
        return true
    }

    func revision(for topic: String) -> Int64 {
        gate.current(topic: topic)
    }

    func reset() {
        replay = LCWReplayGuard()
        gate.reset()
        lastRejection = nil
    }

    private func revisionTopic(for type: LCWMessageType) -> String? {
        switch type {
        case .playbackSnapshot: return "playback"
        case .queueSnapshot: return "queue"
        case .librarySnapshot, .playlistSnapshot: return "library"
        case .transferManifest: return "manifest"
        case .lyricsSnapshot: return "lyrics"
        case .storageReport: return "storage"
        default: return nil
        }
    }

    private func reject(_ message: String) {
        lastRejection = message
        rejectedCount += 1
    }

    private func describe(_ error: Error) -> String {
        switch error {
        case LCWValidationError.unsupportedProtocolVersion(let version): return "protocol \(version)"
        case LCWValidationError.expired: return "expired"
        case LCWValidationError.accountMismatch: return "another account"
        case LCWValidationError.unknownOrigin: return "unknown device"
        case LCWValidationError.unexpectedDestination: return "wrong destination"
        case LCWValidationError.payloadTooLarge(let bytes): return "payload \(bytes) bytes"
        case LCWValidationError.malformedPayload: return "malformed"
        default: return "invalid"
        }
    }
}
