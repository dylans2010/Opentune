// to OpenTune's vendored copy of GlassIntroKit 0.2.0 and is licensed under
// the Apache License, Version 2.0, like the rest of the package.
// See LICENSE for license information

public nonisolated enum GlassIntroEvent: Equatable, Sendable {
    case began(GlassIntroBeginning)
    case markAppeared(duration: Double)
    case pageTurned(GlassIntroPageTurn)
    case lightRising(start: Double, duration: Double)
    case finaleBegan(GlassIntroFinale)
    case ended(GlassIntroEnding)
}

public nonisolated struct GlassIntroBeginning: Equatable, Sendable {
    public let presentsWelcome: Bool
    public let reducesMotion: Bool
}

public nonisolated struct GlassIntroPageTurn: Equatable, Sendable {
    public let index: Int
    public let pageCount: Int
    public let pictureStart: Double
    public let textTime: Double
    public let settleTime: Double
    public let writing: GlassIntroWriting?
    public let reducesMotion: Bool

    public var isFirstPage: Bool {
        index == 0
    }

    public var isLastPage: Bool {
        index == pageCount - 1
    }
}

public nonisolated struct GlassIntroWriting: Equatable, Sendable {
    public let gatherStart: Double
    public let start: Double
    public let end: Double
}

public nonisolated struct GlassIntroFinale: Equatable, Sendable {
    public let wordStarts: [Double]
    public let wordArrival: Double
    public let blackStart: Double
    public let markStart: Double
    public let colourStart: Double
    public let colourDuration: Double
    public let end: Double
    public let reducesMotion: Bool
}

public nonisolated enum GlassIntroEnding: Equatable, Sendable {
    case finished
    case skipped
    case interrupted
}
