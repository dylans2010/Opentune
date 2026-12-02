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

    let messages: [SyncWireMessage] = [
        .hello(deviceID: "mac-1", name: "Mac", platform: .macOS),
        .pairRequest(deviceID: "ios-1", name: "iPhone", platform: .iOS, pin: "123456"),
        .pairResponse(accepted: true, deviceID: "mac-1", name: "Mac", platform: .macOS, sharedSecret: "secret-abc"),
        .syncPayload(payload, authToken: "tok-1"),
        .syncAck(deviceID: "mac-1", syncedAt: now),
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

    if case let .hello(id, name, platform) = decoded[0] {
        #expect(id == "mac-1")
        #expect(name == "Mac")
        #expect(platform == .macOS)
    } else {
        Issue.record("Expected .hello")
    }

    if case let .pairRequest(id, name, platform, pin) = decoded[1] {
        #expect(id == "ios-1")
        #expect(name == "iPhone")
        #expect(platform == .iOS)
        #expect(pin == "123456")
    } else {
        Issue.record("Expected .pairRequest")
    }

    if case let .pairResponse(accepted, id, _, _, secret) = decoded[2] {
        #expect(accepted == true)
        #expect(id == "mac-1")
        #expect(secret == "secret-abc")
    } else {
        Issue.record("Expected .pairResponse")
    }

    if case let .syncPayload(decodedPayload, token) = decoded[3] {
        #expect(token == "tok-1")
        #expect(decodedPayload.senderDeviceID == "mac-1")
        #expect(decodedPayload.library.songs.map(\.videoId) == ["v1"])
        #expect(decodedPayload.settings?.general.language == "en")
    } else {
        Issue.record("Expected .syncPayload")
    }

    if case let .syncAck(id, syncedAt) = decoded[4] {
        #expect(id == "mac-1")
        #expect(syncedAt == now)
    } else {
        Issue.record("Expected .syncAck")
    }

    if case let .presence(decodedPresence, token) = decoded[5] {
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

    let store = PairedDeviceStore(directory: dir)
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

    // Reload from disk with a fresh store instance.
    let reloaded = PairedDeviceStore(directory: dir)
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
    let afterRemove = PairedDeviceStore(directory: dir)
    let remaining = await afterRemove.pairedDevices()
    #expect(remaining.isEmpty)
}
