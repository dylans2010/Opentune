//===--- GlassIntroEvent.swift - GlassIntroKit ------------------------------===//
//
// This file is not part of the upstream GlassIntroKit project. It was added
// to OpenTune's vendored copy of GlassIntroKit 0.2.0 and is licensed under
// the Apache License, Version 2.0, like the rest of the package.
//
// See LICENSE for license information
//
//===----------------------------------------------------------------------===//

/// A moment of the intro, reported as it happens on the intro's own clock.
///
/// Every time in an event is in seconds from the moment the event is
/// delivered, taken from the same timeline the pictures are drawn from, so
/// a listener can schedule against it without keeping a clock of its own.
public nonisolated enum GlassIntroEvent: Equatable, Sendable {
    /// The intro started playing over the app.
    case began(GlassIntroBeginning)
    /// The mark starts to come up on the frosted glass, over `duration`.
    case markAppeared(duration: Double)
    /// The welcome turned to a page: the first page as the welcome begins,
    /// and each page after it as its button is pressed.
    case pageTurned(GlassIntroPageTurn)
    /// The light behind the first page's picture rises out of the black,
    /// starting `start` seconds from now and taking `duration`.
    case lightRising(start: Double, duration: Double)
    /// The last page's button was pressed and the ending started.
    case finaleBegan(GlassIntroFinale)
    /// The intro is over.
    case ended(GlassIntroEnding)
}

/// How the intro starts.
public nonisolated struct GlassIntroBeginning: Equatable, Sendable {
    /// Whether the welcome's pages follow the mark.
    public let presentsWelcome: Bool
    /// Whether Reduce Motion is on: pictures are shown at rest.
    public let reducesMotion: Bool
}

/// A turn to one of the welcome's pages.
public nonisolated struct GlassIntroPageTurn: Equatable, Sendable {
    /// The page turned to; `pageCount - 1` is the last page, the one that
    /// asks to begin.
    public let index: Int
    /// How many pages the welcome has, the last page included.
    public let pageCount: Int
    /// When the page's picture begins to form, once the one before it has
    /// left or come to rest.
    public let pictureStart: Double
    /// When the page's text comes in.
    public let textTime: Double
    /// When the page's picture is at rest.
    public let settleTime: Double
    /// The greeting's writing, on a greeting page shown with motion.
    public let writing: GlassIntroWriting?
    /// Whether Reduce Motion is on: the picture is shown at rest at once.
    public let reducesMotion: Bool

    /// Whether this is the first page, turned to as the welcome begins.
    public var isFirstPage: Bool {
        index == 0
    }

    /// Whether this is the last page, the one that asks to begin.
    public var isLastPage: Bool {
        index == pageCount - 1
    }
}

/// The greeting being written: the mark, or the seed, gathers into the pen's
/// point, and the point writes the word.
public nonisolated struct GlassIntroWriting: Equatable, Sendable {
    /// When the picture starts to gather into the pen's point.
    public let gatherStart: Double
    /// When the pen starts to write.
    public let start: Double
    /// When the word is written.
    public let end: Double
}

/// The ending: the words turning in, the black, and the mark filling with
/// colour.
public nonisolated struct GlassIntroFinale: Equatable, Sendable {
    /// When each word sets off toward the viewer.
    public let wordStarts: [Double]
    /// How long a word takes to arrive.
    public let wordArrival: Double
    /// When the picture behind the words starts to go to black.
    public let blackStart: Double
    /// When the mark starts to grow, in glass.
    public let markStart: Double
    /// When colour starts to spread through the mark.
    public let colourStart: Double
    /// How long the colour takes to fill the mark.
    public let colourDuration: Double
    /// When the ending's picture is at rest.
    public let end: Double
    /// Whether Reduce Motion is on: the ending is shown at rest at once.
    public let reducesMotion: Bool
}

/// How the intro came to an end.
public nonisolated enum GlassIntroEnding: Equatable, Sendable {
    /// It played through and handed over to the app.
    case finished
    /// The Skip button, Escape on a Mac, or the VoiceOver escape gesture.
    case skipped
    /// Its view went away before it ended.
    case interrupted
}
