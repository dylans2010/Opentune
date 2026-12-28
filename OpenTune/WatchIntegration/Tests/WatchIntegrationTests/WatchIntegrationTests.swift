import Testing
import Foundation
@testable import WatchIntegration

@Suite("Pairing state machine")
struct PairingStateMachineTests {
    @Test("Happy path reaches paired")
    func happyPath() {
        var record = LCWPairingRecord()
        let events: [LCWPairingEvent] = [
            .beginSetup, .systemPairingFound, .handshakeCompleted, .confirmationAccepted,
            .authorizationSucceeded, .registrationSucceeded, .playbackModeChosen, .musicChosen,
            .automaticSyncChosen, .storageChosen, .preparationFinished, .syncStarted,
            .syncVerified,
        ]
        for event in events {
            guard case .success(let next) = record.applying(event) else {
                Issue.record("Transition failed at \(event)")
                return
            }
            record = next
        }
        #expect(record.state == .paired)
        #expect(record.state.isPaired)
    }

    @Test("Invalid transitions are refused")
    func invalidTransitions() {
        #expect(LCWPairingStateMachine.transition(from: .notConfigured, on: .confirmationAccepted) == nil)
        #expect(LCWPairingStateMachine.transition(from: .paired, on: .confirmationAccepted) == nil)
        #expect(LCWPairingStateMachine.transition(from: .revoked, on: .syncVerified) == nil)
    }

    @Test("Missing watch and missing app are separate states")
    func discoveryStates() {
        #expect(LCWPairingStateMachine.transition(from: .checkingSystemPairing, on: .systemPairingMissing) == .watchNotPaired)
        #expect(LCWPairingStateMachine.transition(from: .notConfigured, on: .watchAppMissing) == nil)
        #expect(LCWPairingStateMachine.transition(from: .checkingSystemPairing, on: .watchAppMissing) == .watchAppNotInstalled)
        #expect(LCWPairingStateMachine.transition(from: .watchAppNotInstalled, on: .watchAppInstalled) == .waitingForWatch)
    }

    @Test("Unreachable watch keeps the pairing")
    func unreachableKeepsPairing() {
        let paired = LCWPairingStateMachine.transition(from: .paired, on: .connectionLost)
        #expect(paired == .disconnected)
        #expect(paired?.isPaired == true)
        #expect(LCWPairingStateMachine.transition(from: .disconnected, on: .connectionRestored) == .paired)
    }

    @Test("Pending sync is not the same as synced")
    func pendingSync() {
        #expect(LCWPairingStateMachine.transition(from: .paired, on: .syncPending) == .pairedWithPendingSync)
        #expect(LCWPairingStateMachine.transition(from: .pairedWithPendingSync, on: .allSynced) == .paired)
        #expect(LCWPairingStateMachine.transition(from: .syncing, on: .syncVerified) == .paired)
    }

    @Test("Revocation clears the device")
    func revocation() throws {
        let record = LCWPairingRecord(state: .paired, device: LCWDeviceInfo(
            installationID: "watch-1",
            deviceName: "Apple Watch",
            systemVersion: "9.6",
            appVersion: "2.0.2",
            buildNumber: "2.0.2"
        ))
        let next = try record.applying(.revocation).get()
        #expect(next.state == .revoked)
        #expect(next.device == nil)
    }

    @Test("Setup flow visibility")
    func setupFlow() {
        #expect(LCWPairingStateMachine.showsSetupFlow(.selectingMusic))
        #expect(!LCWPairingStateMachine.showsSetupFlow(.paired))
        #expect(!LCWPairingStateMachine.showsSetupFlow(.disconnected))
    }
}

@Suite("Pairing session")
struct PairingSessionTests {
    @Test("Session expires")
    func expiry() {
        let session = LCWPairingSession(
            initiatorInstallationID: "iphone-1",
            responderInstallationID: "watch-1",
            createdAt: Date(timeIntervalSince1970: 0),
            expiresAt: Date(timeIntervalSince1970: 10)
        )
        #expect(session.isExpired(at: Date(timeIntervalSince1970: 11)))
        #expect(throws: LCWPairingError.sessionExpired) {
            try session.confirm(code: session.confirmationCode, responderInstallationID: "watch-1", accountScope: nil, at: Date(timeIntervalSince1970: 11))
        }
    }

    @Test("Wrong code and wrong watch are refused")
    func mismatch() {
        let session = LCWPairingSession(
            initiatorInstallationID: "iphone-1",
            responderInstallationID: "watch-1",
            expiresAt: Date().addingTimeInterval(60)
        )
        #expect(throws: LCWPairingError.confirmationMismatch) {
            try session.confirm(code: "000000", responderInstallationID: "watch-1", accountScope: nil)
        }
        #expect(throws: LCWPairingError.confirmationMismatch) {
            try session.confirm(code: session.confirmationCode, responderInstallationID: "watch-2", accountScope: nil)
        }
        #expect(throws: Never.self) {
            try session.confirm(code: session.confirmationCode, responderInstallationID: "watch-1", accountScope: nil)
        }
    }

    @Test("Account mismatch blocks confirmation")
    func accountMismatch() {
        let session = LCWPairingSession(
            initiatorInstallationID: "iphone-1",
            responderInstallationID: "watch-1",
            accountScope: "scopeA",
            expiresAt: Date().addingTimeInterval(60)
        )
        #expect(throws: LCWPairingError.accountMismatch) {
            try session.confirm(code: session.confirmationCode, responderInstallationID: "watch-1", accountScope: "scopeB")
        }
    }

    @Test("Codes and proofs are deterministic for the same input")
    func cryptoHelpers() {
        let secret = Data([1, 2, 3, 4])
        #expect(LCWSecurity.sessionProof(secret: secret, nonce: "n", installationID: "i")
            == LCWSecurity.sessionProof(secret: secret, nonce: "n", installationID: "i"))
        #expect(!LCWSecurity.secureEquals("123456", "123457"))
        #expect(LCWSecurity.secureEquals("123456", "123456"))
        #expect(LCWSecurity.confirmationCode().count == 6)
        #expect(LCWSecurity.accountScope(forAccountIdentifier: "user", salt: "s").count == 64)
    }
}

@Suite("Protocol envelope")
struct EnvelopeTests {
    private let identity = "watch-1"

    @Test("Round trip through the WatchConnectivity dictionary")
    func roundTrip() throws {
        let envelope = try LCWEnvelope(
            type: .playbackSnapshot,
            originInstallationID: identity,
            destinationInstallationID: "iphone-1",
            revision: 7,
            body: LCWPlaybackSnapshot(isPlaying: true, position: 12, sourceDeviceName: "iPhone")
        )
        let dictionary = try LCWCodec.dictionary(for: envelope)
        let decoded = try LCWCodec.envelope(from: dictionary)
        #expect(decoded.messageID == envelope.messageID)
        #expect(decoded.revision == 7)
        let snapshot = try decoded.decodePayload(LCWPlaybackSnapshot.self)
        #expect(snapshot.position == 12)
        #expect(snapshot.isPlaying)
    }

    @Test("Old protocol versions are refused")
    func version() throws {
        let envelope = LCWEnvelope(protocolVersion: 99, type: .ping, originInstallationID: identity)
        #expect(throws: LCWValidationError.unsupportedProtocolVersion(99)) {
            try envelope.validate(LCWValidationContext(knownInstallations: [identity]))
        }
    }

    @Test("Expired and wrong-account messages are refused")
    func expiryAndScope() {
        let expired = LCWEnvelope(
            type: .playbackCommand,
            originInstallationID: identity,
            sentAt: Date(timeIntervalSince1970: 0),
            expiresAt: Date(timeIntervalSince1970: 1)
        )
        #expect(throws: LCWValidationError.expired) {
            try expired.validate(LCWValidationContext(now: Date(timeIntervalSince1970: 5)))
        }
        let scoped = LCWEnvelope(type: .playbackCommand, originInstallationID: identity, accountScope: "other")
        #expect(throws: LCWValidationError.accountMismatch) {
            try scoped.validate(LCWValidationContext(accountScope: "mine", knownInstallations: [identity]))
        }
    }

    @Test("Unknown installations are refused except during pairing")
    func unknownInstallation() {
        let command = LCWEnvelope(type: .playbackCommand, originInstallationID: "stranger")
        #expect(throws: LCWValidationError.unknownOrigin("stranger")) {
            try command.validate(LCWValidationContext(knownInstallations: ["iphone-1"]))
        }
        let hello = LCWEnvelope(type: .pairingRequest, originInstallationID: "stranger")
        #expect(throws: Never.self) {
            try hello.validate(LCWValidationContext(knownInstallations: ["iphone-1"]))
        }
    }

    @Test("Replay guard accepts each id once")
    func replay() {
        var guardState = LCWReplayGuard()
        let first = guardState.accept("a")
        let repeatA = guardState.accept("a")
        let second = guardState.accept("b")
        #expect(first)
        #expect(!repeatA)
        #expect(second)
    }

    @Test("Revision gate ignores older state")
    func revisions() {
        var gate = LCWRevisionGate()
        let newer = gate.accept(topic: "playback", revision: 2)
        let older = gate.accept(topic: "playback", revision: 1)
        let newest = gate.accept(topic: "playback", revision: 3)
        #expect(newer)
        #expect(!older)
        #expect(newest)
    }

    @Test("Stale interactive commands are refused")
    func staleCommands() {
        let body = LCWPlaybackCommandEnvelopeBody(
            command: .next,
            issuedAt: Date(timeIntervalSince1970: 0),
            basePlaybackRevision: 1
        )
        #expect(throws: LCWValidationError.expired) {
            try body.validate(now: Date(timeIntervalSince1970: 120))
        }
        let settings = LCWPlaybackCommandEnvelopeBody(
            command: .setShuffle(true),
            issuedAt: Date(timeIntervalSince1970: 0),
            basePlaybackRevision: 1
        )
        #expect(throws: Never.self) {
            try settings.validate(now: Date(timeIntervalSince1970: 4000))
        }
    }
}

@Suite("Manifest planning")
struct ManifestTests {
    private func entry(_ id: String, revision: String = "1", state: LCWTransferState = .complete, kind: LCWAssetKind = .audio, eligibility: LCWTransferEligibility = .offline, priority: Int = 40) -> LCWManifestEntry {
        LCWManifestEntry(
            contentID: id,
            providerID: "listenify",
            kind: kind,
            contentRevision: revision,
            expectedByteSize: 1_000,
            eligibility: eligibility,
            priority: priority,
            state: state,
            trackID: id
        )
    }

    @Test("Only differences transfer")
    func incremental() {
        let desired = LCWSyncManifest(revision: 2, entries: [
            entry("a"), entry("b", revision: "2"), entry("c", state: .pending), entry("d", eligibility: .notEligible),
        ])
        let existing = [entry("a"), entry("b", revision: "1")]
        let diff = LCWManifestPlanner.diff(desired: desired, existing: existing)
        #expect(diff.valid.map(\.contentID) == ["a"])
        #expect(diff.updated.map(\.contentID) == ["b"])
        #expect(diff.missing.map(\.contentID) == ["c"])
        #expect(diff.unsupported.map(\.contentID) == ["d"])
        #expect(diff.transferQueue.map(\.contentID).sorted() == ["b", "c"])
    }

    @Test("Removed entries are the ones no longer desired")
    func removals() {
        let desired = LCWSyncManifest(revision: 3, entries: [entry("a")])
        let diff = LCWManifestPlanner.diff(desired: desired, existing: [
            entry("a"), entry("b"), entry("meta", kind: .metadata),
        ])
        #expect(diff.removed.map(\.contentID) == ["b"])
    }

    @Test("Failed local entries are re-sent")
    func corrupted() {
        let desired = LCWSyncManifest(revision: 4, entries: [entry("a")])
        let diff = LCWManifestPlanner.diff(desired: desired, existing: [entry("a", state: .failed)])
        #expect(diff.corrupted.map(\.contentID) == ["a"])
        #expect(diff.transferQueue.count == 1)
    }

    @Test("Priority ordering puts essentials first")
    func priorityOrder() {
        let desired = LCWSyncManifest(revision: 5, entries: [
            entry("art", priority: LCWTransferPriority.remainingArtwork),
            entry("song", priority: LCWTransferPriority.selectedAudio),
            entry("meta", kind: .metadata, priority: LCWTransferPriority.libraryMetadata),
        ])
        let diff = LCWManifestPlanner.diff(desired: desired, existing: [])
        #expect(diff.transferQueue.map(\.contentID) == ["meta", "song", "art"])
    }

    @Test("Storage shortfall uses the safety margin")
    func storage() {
        let available: Int64 = 1_000_000_000
        #expect(LCWStorageMath.usableBytes(available: available) < available)
        #expect(LCWStorageMath.fits(required: 100, available: available, limit: 50) == false)
        #expect(LCWStorageMath.fits(required: 100, available: available, limit: 1_000_000_000) == true)
        let diff = LCWManifestDiff(missing: [
            LCWManifestEntry(contentID: "big", providerID: "p", kind: .audio, contentRevision: "1", expectedByteSize: 2_000_000_000, eligibility: .offline)
        ])
        #expect(LCWManifestPlanner.storageShortfall(diff: diff, availableBytes: available, limitBytes: .max) > 0)
    }

    @Test("Job bookkeeping is idempotent")
    func job() {
        var job = LCWSyncJob(manifestRevision: 1, pendingIDs: ["a", "b"], expectedBytes: 2_000)
        let completed = job.markComplete("a", bytes: 1_000)
        let duplicate = job.markComplete("a", bytes: 1_000)
        #expect(completed)
        #expect(!duplicate)
        #expect(job.verifiedBytes == 1_000)
        #expect(!job.isFinished)
        job.markFailed("b")
        #expect(job.isFinished)
        #expect(job.failedIDs == ["b"])
    }
}

@Suite("Playback snapshot")
struct PlaybackTests {
    @Test("Position interpolates while playing and stops while paused")
    func interpolation() {
        let track = LCWTrackSnapshot(id: "s1", title: "Song", artist: "Artist", album: "Album", duration: 200)
        let playing = LCWPlaybackSnapshot(track: track, isPlaying: true, position: 10, timestamp: Date(timeIntervalSince1970: 100), sourceDeviceName: "iPhone")
        #expect(playing.interpolatedPosition(at: Date(timeIntervalSince1970: 105)) == 15)
        let paused = LCWPlaybackSnapshot(track: track, isPlaying: false, position: 10, timestamp: Date(timeIntervalSince1970: 100), sourceDeviceName: "iPhone")
        #expect(paused.interpolatedPosition(at: Date(timeIntervalSince1970: 200)) == 10)
        #expect(playing.interpolatedPosition(at: Date(timeIntervalSince1970: 400)) == 200)
    }

    @Test("Lyrics line lookup uses the timeline")
    func lyrics() {
        let snapshot = LCWLyricsSnapshot(
            trackID: "s1",
            lines: [
                LCWLyricLine(id: "0", text: "One", start: 0, end: 5),
                LCWLyricLine(id: "1", text: "Two", start: 5, end: 10),
            ],
            isSynchronized: true,
            source: "listenify"
        )
        #expect(snapshot.lineIndex(at: 1) == 0)
        #expect(snapshot.lineIndex(at: 7) == 1)
        #expect(snapshot.lineIndex(at: -1) == nil)
    }
}
