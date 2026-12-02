import Foundation
import Testing
@testable import OpenTuneCore

private actor MergeCollector {
    var documents: [LibraryDocument] = []
    func append(_ doc: LibraryDocument) { documents.append(doc) }
    func last() -> LibraryDocument? { documents.last }
}

@MainActor
private func waitUntil(timeout: TimeInterval = 15, _ condition: @MainActor () -> Bool) async throws {
    let deadline = Date().addingTimeInterval(timeout)
    while Date() < deadline {
        if condition() { return }
        try await Task.sleep(for: .milliseconds(100))
    }
    Issue.record("Timed out waiting for live pairing condition")
}

@Test @MainActor func livePairingAndSyncBetweenTwoTransports() async throws {
    let base = FileManager.default.temporaryDirectory.appendingPathComponent("opentune-live-\(UUID().uuidString)")
    let dirA = base.appendingPathComponent("a")
    let dirB = base.appendingPathComponent("b")
    try FileManager.default.createDirectory(at: dirA, withIntermediateDirectories: true)
    try FileManager.default.createDirectory(at: dirB, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: base) }

    let secretsA = InMemorySyncSecretStore()
    let secretsB = InMemorySyncSecretStore()
    let storeA = PairedDeviceStore(directory: dirA, secrets: secretsA)
    let storeB = PairedDeviceStore(directory: dirB, secrets: secretsB)
    let a = LocalSyncTransport(store: storeA)
    let b = LocalSyncTransport(store: storeB)

    let idA = await storeA.localIdentity()
    let idB = await storeB.localIdentity()
    #expect(idA != idB)

    let collectorB = MergeCollector()
    b.onMergeLibraryDocument = { doc in await collectorB.append(doc) }
    b.localLibraryProvider = {
        SyncPayload(
            library: LibraryDocument(
                songs: [Song(videoId: "remote-song", title: "Remote", artist: "B")],
                playlists: [],
                likedIds: ["remote-song"],
                recent: []
            ),
            settings: nil,
            senderName: "B",
            senderDeviceID: idB
        )
    }

    let collectorA = MergeCollector()
    a.onMergeLibraryDocument = { doc in await collectorA.append(doc) }
    a.localLibraryProvider = {
        SyncPayload(
            library: LibraryDocument(
                songs: [Song(videoId: "local-song", title: "Local", artist: "A")],
                playlists: [],
                likedIds: ["local-song"],
                recent: []
            ),
            settings: nil,
            senderName: "A",
            senderDeviceID: idA
        )
    }

    a.start(deviceName: "OpenTune Test A", platform: .macOS)
    b.start(deviceName: "OpenTune Test B", platform: .macOS)
    defer { a.stop(); b.stop() }

    try await waitUntil(timeout: 20) {
        a.discoveredPeers.contains(where: { $0.deviceID == idB }) &&
        b.discoveredPeers.contains(where: { $0.deviceID == idA })
    }

    guard let peer = b.discoveredPeers.first(where: { $0.deviceID == idA }) else {
        Issue.record("B did not discover A")
        return
    }
    let requestID = b.requestPair(with: peer)
    let duplicateID = b.requestPair(with: peer)
    #expect(duplicateID == requestID)
    #expect(b.pairingSessions.filter { !$0.state.isTerminal }.count == 1)

    try await waitUntil(timeout: 10) { b.outgoingPairRequest?.state == .awaitingApproval }
    try await waitUntil(timeout: 10) { a.incomingPairRequest?.id == requestID }
    #expect(a.incomingPairRequest?.verificationCode.count == 6)
    #expect(a.incomingPairRequest?.verificationCode == b.outgoingPairRequest?.verificationCode)

    a.approvePairing(requestID: requestID)
    try await waitUntil(timeout: 15) {
        a.pairedDevices.contains(where: { $0.id == idB }) &&
        b.pairedDevices.contains(where: { $0.id == idA })
    }

    // The request must still be the same one after approval, not a restarted one.
    #expect(a.pairingSession(id: requestID)?.state == .paired)
    #expect(b.pairingSession(id: requestID)?.state == .paired)

    try await waitUntil(timeout: 20) {
        b.pairedDevices.first(where: { $0.id == idA })?.lastSyncedAt != nil
    }

    let mergedB = await collectorB.last()
    #expect(mergedB?.songs.contains(where: { $0.videoId == "local-song" }) == true)
    #expect(mergedB?.songs.contains(where: { $0.videoId == "remote-song" }) == true)
}

@Test @MainActor func livePairingRejectionDoesNotLeaveAStaleRequest() async throws {
    let base = FileManager.default.temporaryDirectory.appendingPathComponent("opentune-reject-\(UUID().uuidString)")
    let dirA = base.appendingPathComponent("a")
    let dirB = base.appendingPathComponent("b")
    try FileManager.default.createDirectory(at: dirA, withIntermediateDirectories: true)
    try FileManager.default.createDirectory(at: dirB, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: base) }

    let storeA = PairedDeviceStore(directory: dirA, secrets: InMemorySyncSecretStore())
    let storeB = PairedDeviceStore(directory: dirB, secrets: InMemorySyncSecretStore())
    let a = LocalSyncTransport(store: storeA)
    let b = LocalSyncTransport(store: storeB)
    let idA = await storeA.localIdentity()
    let idB = await storeB.localIdentity()

    a.start(deviceName: "OpenTune Reject A", platform: .macOS)
    b.start(deviceName: "OpenTune Reject B", platform: .macOS)
    defer { a.stop(); b.stop() }

    try await waitUntil(timeout: 20) {
        a.discoveredPeers.contains(where: { $0.deviceID == idB }) &&
        b.discoveredPeers.contains(where: { $0.deviceID == idA })
    }
    guard let peer = b.discoveredPeers.first(where: { $0.deviceID == idA }) else {
        Issue.record("B did not discover A")
        return
    }
    let requestID = b.requestPair(with: peer)
    try await waitUntil(timeout: 10) { a.incomingPairRequest?.id == requestID }
    a.rejectPairing(requestID: requestID)
    try await waitUntil(timeout: 10) {
        a.incomingPairRequest == nil && b.pairingSession(id: requestID)?.state == .rejected
    }
    #expect(a.pairedDevices.isEmpty)
    #expect(b.pairedDevices.isEmpty)
    #expect(a.pairingSession(id: requestID)?.state == .rejected)
}
