import Foundation

public struct SonicTimeline: Sendable, Equatable {
    public struct Entry: Sendable, Equatable {
        public var cue: SonicCue
        public var offset: Double
        public var gain: Float

        public init(_ cue: SonicCue, at offset: Double = 0, gain: Float = 1) {
            self.cue = cue
            self.offset = max(offset, 0)
            self.gain = gain
        }
    }

    public var entries: [Entry]

    public init(_ entries: [Entry] = []) {
        self.entries = entries
    }

    public static let silent = SonicTimeline()

    public var isEmpty: Bool { entries.isEmpty }
    public var cues: [SonicCue] { entries.map(\.cue) }
}
