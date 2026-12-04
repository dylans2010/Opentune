import Testing
@testable import OpenTuneCore

@Test func automaticRepeatPolicyUsesTheAfterPlaylistModeAtTheQueueBoundary() {
    #expect(AfterPlaylistMode.recommended.automaticRepeatMode(from: .all, atQueueEnd: true) == .off)
    #expect(AfterPlaylistMode.recommended.automaticRepeatMode(from: .all, atQueueEnd: false) == .all)
    #expect(AfterPlaylistMode.recommended.automaticRepeatMode(from: .one, atQueueEnd: true) == .off)
    #expect(AfterPlaylistMode.recommended.automaticRepeatMode(from: .one, atQueueEnd: false) == .one)
    #expect(AfterPlaylistMode.repeatPlaylist.automaticRepeatMode(from: .all, atQueueEnd: true) == .all)
}