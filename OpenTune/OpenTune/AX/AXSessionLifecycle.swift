import Combine
import Foundation
import OpenTuneCore

typealias AXSessionCoordinator = DJSession

enum AXSessionState: String, Sendable, Equatable {
    case inactive
    case initializing
    case analyzingContext
    case generatingQueue
    case preparingTracks
    case preparingNarration
    case ready
    case speaking
    case playing
    case replenishingQueue
    case preparingNextSession
    case transitioning
    case paused
    case recovering
    case ending
    case failed
}

enum AXVoiceSubstate: String, Sendable {
    case idle
    case preparing
    case generating
    case ready
    case speaking
    case paused
    case failed
    case muted

    init(_ state: DJVoiceState) {
        switch state {
        case .idle, .cancelled: self = .idle
        case .preparing: self = .preparing
        case .generating: self = .generating
        case .ready: self = .ready
        case .speaking: self = .speaking
        case .paused: self = .paused
        case .failed: self = .failed
        }
    }
}

enum AXMusicSubstate: String, Sendable {
    case idle
    case preparing
    case playing
    case paused
    case stopped
}

enum AXQueueSubstate: String, Sendable {
    case empty
    case generating
    case ready
    case replenishing
    case exhausted
}

enum AXCacheSubstate: String, Sendable {
    case idle
    case preparing
    case healthy
    case constrained
}

@MainActor
final class AXSessionStateMachine: ObservableObject {
    @Published private(set) var state: AXSessionState = .inactive
    @Published private(set) var voice: AXVoiceSubstate = .idle
    @Published private(set) var music: AXMusicSubstate = .idle
    @Published private(set) var queue: AXQueueSubstate = .empty
    @Published private(set) var cache: AXCacheSubstate = .idle
    @Published private(set) var lastFailure: String?

    private(set) var generation = 0
    private var stateEnteredAt = Date()

    var isActive: Bool {
        state != .inactive && state != .ending && state != .failed
    }

    var isSpeaking: Bool { voice == .speaking }

    @discardableResult
    func beginSession() -> Int {
        generation += 1
        lastFailure = nil
        transition(to: .initializing)
        voice = .idle
        music = .idle
        queue = .empty
        cache = .idle
        return generation
    }

    @discardableResult
    func transition(to next: AXSessionState) -> Bool {
        guard Self.allowed(from: state, to: next) else { return false }
        state = next
        stateEnteredAt = Date()
        return true
    }

    func setVoice(_ substate: AXVoiceSubstate) {
        voice = substate
        if substate == .speaking, state == .playing || state == .ready || state == .transitioning {
            _ = transition(to: .speaking)
        } else if substate == .idle, state == .speaking {
            _ = transition(to: .playing)
        }
    }

    func setMusic(_ substate: AXMusicSubstate) {
        music = substate
        if substate == .paused, state == .playing || state == .speaking {
            _ = transition(to: .paused)
        } else if substate == .playing, state == .paused {
            _ = transition(to: .playing)
        }
    }

    func setQueue(_ substate: AXQueueSubstate) {
        queue = substate
        if substate == .exhausted, isActive {
            fail("The queue ran out of playable tracks.")
        }
    }

    func setCache(_ substate: AXCacheSubstate) { cache = substate }

    func recover() {
        guard isActive else { return }
        _ = transition(to: .recovering)
    }

    func resumePlaying() {
        guard state == .recovering || state == .paused || state == .ready else { return }
        _ = transition(to: .playing)
    }

    func end() {
        _ = transition(to: .ending)
        state = .inactive
        voice = .idle
        music = .stopped
        queue = .empty
        cache = .idle
    }

    func fail(_ reason: String) {
        lastFailure = reason
        state = .failed
    }

    func validate(generation token: Int) -> Bool {
        token == generation
    }

    private static func allowed(from: AXSessionState, to: AXSessionState) -> Bool {
        guard from != to else { return true }
        switch from {
        case .inactive:
            return to == .initializing
        case .initializing:
            return [.analyzingContext, .ending, .failed].contains(to)
        case .analyzingContext:
            return [.generatingQueue, .ending, .failed].contains(to)
        case .generatingQueue:
            return [.preparingTracks, .preparingNarration, .ready, .playing, .replenishingQueue, .ending, .failed].contains(to)
        case .preparingTracks, .preparingNarration:
            return [.ready, .speaking, .playing, .ending, .recovering, .failed].contains(to)
        case .ready:
            return [.speaking, .playing, .ending, .failed].contains(to)
        case .speaking:
            return [.playing, .paused, .ending, .recovering, .failed].contains(to)
        case .playing:
            return [.speaking, .paused, .replenishingQueue, .preparingNextSession, .transitioning, .ending, .recovering, .failed].contains(to)
        case .replenishingQueue, .preparingNextSession:
            return [.playing, .ready, .transitioning, .speaking, .ending, .recovering, .failed].contains(to)
        case .transitioning:
            return [.speaking, .playing, .preparingNextSession, .ending, .recovering, .failed].contains(to)
        case .paused:
            return [.playing, .speaking, .ending, .recovering].contains(to)
        case .recovering:
            return [.playing, .speaking, .generatingQueue, .ending, .failed].contains(to)
        case .ending:
            return to == .inactive
        case .failed:
            return to == .initializing || to == .inactive
        }
    }
}

@MainActor
struct AXSessionTransitionEngine {
    enum Outcome: Sendable {
        case ready(songs: [Song], narration: String)
        case empty
    }

    private(set) var activeSegmentId: UUID?
    private(set) var transitionsCompleted = 0

    mutating func promote(_ segment: DJPlannedSegment) -> Outcome {
        let songs = segment.songs.filter { !$0.isLocalTrack }
        guard !songs.isEmpty else { return .empty }
        activeSegmentId = segment.id
        transitionsCompleted += 1
        return .ready(songs: songs, narration: segment.userText)
    }
}
