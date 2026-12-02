import Foundation
import Testing
@testable import OpenTuneCore

private func syncTestDirectory() -> URL {
    FileManager.default.temporaryDirectory
        .appendingPathComponent("local-sync-tests-\(UUID().uuidString)", isDirectory: true)
}

@Test func librarySyncMergerMergesSongsKeepingMoreCompleteMetadata() {
    let localSong = Song(
        videoId: "vid-1",
        title: "Track One",
        artist: "Artist A",
        thumbnailUrl: nil,
        durationText: "3:15",
        albumName: nil
    )
    let remoteSongBetter = Song(
        videoId: "vid-1",
        title: "Track One",
        artist: "Artist A",
        thumbnailUrl: "https://example.com/art1.jpg",
        durationText: "3:15",
        artistId: "UC123",
        albumId: "MPRE123",
        albumName: "Album Alpha",
        isExplicit: true,
        genre: "Electronic",
        releaseYear: 2024
    )
    let remoteOnlySong = Song(
        videoId: "vid-2",
        title: "Track Two",
        artist: "Artist B"
    )

    let local = LibraryDocument(
        songs: [localSong],
        playlists: [],
        likedIds: ["vid-1"],
        recent: ["vid-1"]
    )
    let remote = LibraryDocument(
        songs: [remoteSongBetter, remoteOnlySong],
        playlists: [],
        likedIds: ["vid-1", "vid-2"],
        recent: ["vid-2", "vid-1"]
    )

    let merged = LibrarySyncMerger.merge(local: local, remote: remote)

    #expect(merged.songs.map(\.videoId) == ["vid-1", "vid-2"])
    #expect(merged.songs[0].thumbnailUrl == "https://example.com/art1.jpg")
    #expect(merged.songs[0].albumName == "Album Alpha")
    #expect(merged.songs[0].genre == "Electronic")
    #expect(merged.songs[0].releaseYear == 2024)
    #expect(merged.likedIds == ["vid-1", "vid-2"])
    #expect(merged.recent == ["vid-1", "vid-2"])
}

@Test func librarySyncMergerMergesPlaylistsPreservingOrderAndNewerMetadata() {
    let earlier = Date(timeIntervalSince1970: 1_700_000_000)
    let later = Date(timeIntervalSince1970: 1_700_001_000)

    let localPlaylist = LibraryPlaylist(
        id: "pl-1",
        name: "Old Name",
        description: "Old Desc",
        songIds: ["s1", "s2"],
        createdAt: earlier,
        updatedAt: earlier
    )
    let remotePlaylist = LibraryPlaylist(
        id: "pl-1",
        name: "New Name",
        description: "New Desc",
        songIds: ["s2", "s3", "s1", "s4"],
        createdAt: earlier,
        updatedAt: later
    )
    let remoteOnlyPlaylist = LibraryPlaylist(
        id: "pl-2",
        name: "Remote Only",
        description: nil,
        songIds: ["s5"],
        createdAt: later,
        updatedAt: later
    )

    let local = LibraryDocument(playlists: [localPlaylist])
    let remote = LibraryDocument(playlists: [remotePlaylist, remoteOnlyPlaylist])

    let merged = LibrarySyncMerger.merge(local: local, remote: remote)

    #expect(merged.playlists.count == 2)
    #expect(merged.playlists[0].id == "pl-1")
    #expect(merged.playlists[0].name == "New Name")
    #expect(merged.playlists[0].description == "New Desc")
    #expect(merged.playlists[0].songIds == ["s1", "s2", "s3", "s4"])
    #expect(merged.playlists[0].updatedAt == later)
    #expect(merged.playlists[1].id == "pl-2")
    #expect(merged.playlists[1].songIds == ["s5"])
}

@Test func syncWireMessageRoundTripAndFraming() throws {
    let now = Date(timeIntervalSince1970: 1_700_000_000)
    let library = LibraryDocument(
        songs: [Song(videoId: "v1", title: "Song", artist: "Artist")],
        playlists: [LibraryPlaylist(id: "p1", name: "Mix", songIds: ["v1"], createdAt: now, updatedAt: now)],
        likedIds: ["v1"],
        recent: ["v1"],
        updatedAt: now
    )
    let payload = SyncPayload(
        library: library,
        settings: BackupSettingsSnapshot(general: .init(language: "en", region: "US")),
        sentAt: now,
        senderName: "Dylan's Mac",
        senderDeviceID: "mac-1"
    )
    let presence = RemotePlaybackPresence(
        deviceID: "ios-1",
        deviceName: "Dylan's iPhone",
        platform: .iOS,
        videoId: "v1",
        title: "Song",
        artist: "Artist",
        thumbnailURL: "https://example.com/thumb.jpg",
        isPlaying: true,
        position: 42.5,
        duration: 180.0,
        updatedAt: now
    )

    let keyPair = PairingCrypto.makeKeyPair()
    let sealedPayload = try PairingCrypto.sealSync(
        payload,
        sharedSecret: "sync-secret",
        purpose: "sync-payload"
    )
    let messages: [SyncWireMessage] = [
        .hello(deviceID: "mac-1", name: "Mac", platform: .macOS, protocolVersion: 2),
        .pairRequest(
            requestID: "req-1",
            deviceID: "ios-1",
            name: "iPhone",
            platform: .iOS,
            publicKey: keyPair.publicKey,
            protocolVersion: 2
        ),
        .pairChallenge(
            requestID: "req-1",
            deviceID: "mac-1",
            publicKey: keyPair.publicKey,
            verificationCode: "123456",
            protocolVersion: 2
        ),
        .pairResponse(
            requestID: "req-1",
            accepted: true,
            deviceID: "mac-1",
            encryptedSecret: Data("sealed".utf8),
            error: nil
        ),
        .syncPayload(sealedPayload, deviceID: "mac-1"),
        .syncAck(requestID: "req-1", deviceID: "mac-1", syncedAt: now),
        .presence(presence, authToken: "tok-2"),
    ]

    var wireBuffer = Data()
    for message in messages {
        wireBuffer.append(try LocalSyncFraming.encodeFrame(message))
    }

    // Feed in partial chunks to verify framing handles split TCP reads.
    var receiveBuffer = Data()
    var decoded: [SyncWireMessage] = []
    let chunkSize = 17
    var offset = 0
    while offset < wireBuffer.count {
        let end = min(offset + chunkSize, wireBuffer.count)
        receiveBuffer.append(wireBuffer[offset..<end])
        decoded.append(contentsOf: try LocalSyncFraming.decodeFrames(from: &receiveBuffer))
        offset = end
    }

    #expect(receiveBuffer.isEmpty)
    #expect(decoded.count == messages.count)

    if case let .hello(id, name, platform, version) = decoded[0] {
        #expect(id == "mac-1")
        #expect(name == "Mac")
        #expect(platform == .macOS)
        #expect(version == 2)
    } else {
        Issue.record("Expected .hello")
    }

    if case let .pairRequest(rid, id, name, platform, publicKey, version) = decoded[1] {
        #expect(rid == "req-1")
        #expect(id == "ios-1")
        #expect(name == "iPhone")
        #expect(platform == .iOS)
        #expect(publicKey == keyPair.publicKey)
        #expect(version == 2)
    } else {
        Issue.record("Expected .pairRequest")
    }

    if case let .pairChallenge(rid, id, _, code, version) = decoded[2] {
        #expect(rid == "req-1")
        #expect(id == "mac-1")
        #expect(code == "123456")
        #expect(version == 2)
    } else {
        Issue.record("Expected .pairChallenge")
    }

    if case let .pairResponse(rid, accepted, id, encrypted, _) = decoded[3] {
        #expect(rid == "req-1")
        #expect(accepted == true)
        #expect(id == "mac-1")
        #expect(encrypted == Data("sealed".utf8))
    } else {
        Issue.record("Expected .pairResponse")
    }

    if case let .syncPayload(sealedPayload, senderID) = decoded[4] {
        #expect(senderID == "mac-1")
        let opened = try PairingCrypto.openSync(
            SyncPayload.self,
            from: sealedPayload,
            sharedSecret: "sync-secret",
            purpose: "sync-payload"
        )
        #expect(opened.senderDeviceID == "mac-1")
        #expect(opened.library.songs.map(\.videoId) == ["v1"])
        #expect(opened.settings?.general.language == "en")
    } else {
        Issue.record("Expected .syncPayload")
    }

    if case let .syncAck(rid, id, syncedAt) = decoded[5] {
        #expect(rid == "req-1")
        #expect(id == "mac-1")
        #expect(syncedAt == now)
    } else {
        Issue.record("Expected .syncAck")
    }

    if case let .presence(decodedPresence, token) = decoded[6] {
        #expect(token == "tok-2")
        #expect(decodedPresence.id == "ios-1")
        #expect(decodedPresence.isPlaying == true)
        #expect(decodedPresence.position == 42.5)
    } else {
        Issue.record("Expected .presence")
    }
}

@Test func pairedDeviceStorePersistsIdentityAndDevices() async throws {
    let dir = syncTestDirectory()
    defer { try? FileManager.default.removeItem(at: dir) }

    let secrets = InMemorySyncSecretStore()
    let store = PairedDeviceStore(directory: dir, secrets: secrets)
    let id1 = await store.localIdentity()
    #expect(!id1.isEmpty)

    let device = PairedDevice(
        id: "peer-1",
        name: "Living Room Mac",
        platform: .macOS,
        pairedAt: Date(timeIntervalSince1970: 1_700_000_000),
        lastSyncedAt: nil,
        sharedSecret: "super-secret"
    )
    await store.save(device)

    let syncDate = Date(timeIntervalSince1970: 1_700_000_500)
    await store.markSynced(id: "peer-1", date: syncDate)

    // The JSON file never contains the secret.
    let raw = try String(contentsOf: dir.appendingPathComponent("paired-devices.json"), encoding: .utf8)
    #expect(!raw.contains("super-secret"))

    // Reload from disk with a fresh store instance and the same secret store.
    let reloaded = PairedDeviceStore(directory: dir, secrets: secrets)
    let id2 = await reloaded.localIdentity()
    #expect(id2 == id1)

    let devices = await reloaded.pairedDevices()
    #expect(devices.count == 1)
    #expect(devices[0].id == "peer-1")
    #expect(devices[0].name == "Living Room Mac")
    #expect(devices[0].platform == .macOS)
    #expect(devices[0].lastSyncedAt == syncDate)
    #expect(devices[0].sharedSecret == "super-secret")

    await reloaded.remove(id: "peer-1")
    let afterRemove = PairedDeviceStore(directory: dir, secrets: secrets)
    let remaining = await afterRemove.pairedDevices()
    #expect(remaining.isEmpty)
    #expect(secrets.secret(for: "peer-1") == nil)
}

@Test func pairingCryptoDerivesSameCodeAndSealsSyncPayload() throws {
    let initiator = PairingCrypto.makeKeyPair()
    let responder = PairingCrypto.makeKeyPair()
    let requestID = "request-42"

    let initiatorSecret = try PairingCrypto.sharedSecret(
        privateKey: initiator.privateKey,
        peerPublicKey: responder.publicKey
    )
    let responderSecret = try PairingCrypto.sharedSecret(
        privateKey: responder.privateKey,
        peerPublicKey: initiator.publicKey
    )
    #expect(initiatorSecret == responderSecret)

    let transcript = PairingCrypto.transcript(
        requestID: requestID,
        initiatorPublicKey: initiator.publicKey,
        responderPublicKey: responder.publicKey
    )
    let initiatorKey = PairingCrypto.pairingKey(sharedSecret: initiatorSecret, transcript: transcript)
    let responderKey = PairingCrypto.pairingKey(sharedSecret: responderSecret, transcript: transcript)
    let initiatorCode = PairingCrypto.verificationCode(pairingKey: initiatorKey, transcript: transcript)
    let responderCode = PairingCrypto.verificationCode(pairingKey: responderKey, transcript: transcript)

    #expect(initiatorCode == responderCode)
    #expect(initiatorCode.count == 6)
    #expect(Int(initiatorCode) != nil)
    #expect(initiatorKey == responderKey)

    let secret = SyncAuth.generateSharedSecret()
    let sealed = try PairingCrypto.seal(Data(secret.utf8), key: initiatorKey, authenticating: transcript)
    let opened = try PairingCrypto.open(sealed, key: responderKey, authenticating: transcript)
    #expect(String(decoding: opened, as: UTF8.self) == secret)

    let payload = SyncPayload(
        library: LibraryDocument(songs: [Song(videoId: "v1", title: "One", artist: "A")]),
        settings: nil,
        sentAt: Date(timeIntervalSince1970: 1_700_000_000),
        senderName: "Mac",
        senderDeviceID: "mac-1"
    )
    let sealedPayload = try PairingCrypto.sealSync(payload, sharedSecret: secret, purpose: "sync-payload")
    let decoded = try PairingCrypto.openSync(
        SyncPayload.self,
        from: sealedPayload,
        sharedSecret: secret,
        purpose: "sync-payload"
    )
    #expect(decoded.library.songs.map(\.videoId) == ["v1"])
    #expect(decoded.senderDeviceID == "mac-1")
}

@Test func pairingRegistryDeduplicatesAndNeverRestartsApproval() {
    var registry = PairingSessionRegistry()

    let outgoing = registry.beginOutgoing(
        requestID: "out-1",
        peerID: "peer-1",
        peerName: "iPhone",
        platform: .iOS
    )
    #expect(outgoing.state == .requestSent)

    // A second tap reuses the in-flight request instead of starting a new one.
    let repeated = registry.beginOutgoing(
        requestID: "out-2",
        peerID: "peer-1",
        peerName: "iPhone",
        platform: .iOS
    )
    #expect(repeated.id == "out-1")
    #expect(registry.sessions["out-2"] == nil)

    #expect(registry.transition("out-1", to: .awaitingApproval, code: "123456")?.state == .awaitingApproval)
    #expect(registry.transition("out-1", to: .approved)?.state == .approved)
    #expect(registry.transition("out-1", to: .authenticating)?.state == .authenticating)
    #expect(registry.transition("out-1", to: .connecting)?.state == .connecting)
    #expect(registry.transition("out-1", to: .paired)?.state == .paired)

    let first = registry.receiveIncoming(
        requestID: "in-1",
        peerID: "peer-2",
        peerName: "Mac",
        platform: .macOS,
        code: "654321"
    )
    if case .created(let session) = first {
        #expect(session.state == .awaitingApproval)
        #expect(session.verificationCode == "654321")
    } else {
        Issue.record("Expected a new pairing session")
    }

    let duplicate = registry.receiveIncoming(
        requestID: "in-1",
        peerID: "peer-2",
        peerName: "Mac",
        platform: .macOS,
        code: "654321"
    )
    if case .duplicate(let session) = duplicate {
        #expect(session.id == "in-1")
    } else {
        Issue.record("Expected a duplicate, not a second prompt")
    }

    let busy = registry.receiveIncoming(
        requestID: "in-2",
        peerID: "peer-2",
        peerName: "Mac",
        platform: .macOS,
        code: "111111"
    )
    if case .busy(let existing) = busy {
        #expect(existing.id == "in-1")
    } else {
        Issue.record("Expected the peer's pending request to stay active")
    }

    #expect(registry.pendingIncoming?.id == "in-1")
    #expect(registry.transition("in-1", to: .approved)?.state == .approved)
    #expect(registry.pendingIncoming == nil)
}
