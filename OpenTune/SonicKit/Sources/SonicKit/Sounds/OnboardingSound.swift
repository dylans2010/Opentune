import Foundation

/// The onboarding's sounds, and the score that places them on the onboarding
/// animation's own timeline.
///
/// The score functions take the times the animation reports and return what
/// to play at which of them; nothing here keeps time of its own.
public enum OnboardingSound {
    // MARK: Sounds

    /// Air and a barely-there open fifth, fading in from nothing: the room
    /// before anything happens in it.
    public static func atmosphere(sampleRate: Double) -> SonicBuffer {
        var mix = SonicBuffer(frameCount: 0, sampleRate: sampleRate)
        mix.mix(SignatureSound.air(duration: 7.5, low: 1400, high: 7500, peak: 0.22, seed: 11, sampleRate: sampleRate), gain: 0.5)
        mix.mix(SignatureSound.warmPad(midis: [50, 57], duration: 7.5, attack: 1.8, release: 4.0, cutoff: 1500, seed: 12, sampleRate: sampleRate))
        let wet = ReverbProcessor(decay: 3.0, mix: 0.35).process(mix)
        return DynamicsProcessor.master(wet, peak: 0.16, fadeOut: 0.6)
    }

    /// How long the rise takes to reach the note it lands on: the time the
    /// mark takes to come up.
    public static let markRiseDuration = 0.55

    /// The mark coming up: a harmonic sweep from A3 to the A4 the motif starts
    /// on, arriving as the mark does, onto a low D that swells and settles.
    public static func markRise(sampleRate: Double) -> SonicBuffer {
        var mix = SonicBuffer(frameCount: 0, sampleRate: sampleRate)
        // The sweep's swell peaks 72% of the way through it.
        mix.mix(SignatureSound.harmonicSweep(from: 57, to: 69, duration: markRiseDuration / 0.72, seed: 15, sampleRate: sampleRate), gain: 0.8)
        mix.mix(mono: SignatureSound.subResonance(midi: 38, duration: 1.9, attack: 0.5, sampleRate: sampleRate), at: 0.12, gain: 0.45)
        let wet = ReverbProcessor(decay: 2.2, mix: 0.28).process(mix)
        return DynamicsProcessor.master(wet, peak: 0.3, fadeOut: 0.4)
    }

    /// The mark gathering into a point of glass: a scatter of high shimmer
    /// around one soft D6.
    public static func glassTurn(sampleRate: Double) -> SonicBuffer {
        var mix = SignatureSound.shimmer(duration: 1.6, count: 12, seed: 21, sampleRate: sampleRate)
        mix.mix(mono: SignatureSound.glassTone(midi: 86, duration: 1.4, brightness: 0.3, seed: 22, sampleRate: sampleRate), at: 0.25, gain: 0.35)
        let wet = ReverbProcessor(decay: 2.6, damping: 6500, mix: 0.4).process(mix)
        return DynamicsProcessor.master(wet, peak: 0.2, fadeOut: 0.5)
    }

    /// How long the bloom takes to reach its fullest: the time the light takes to rise.
    public static let bloomRise = 3.0

    /// The light rising behind the greeting: a G chord with an added ninth,
    /// which the motif's notes hang over without resolving.
    public static func bloom(sampleRate: Double) -> SonicBuffer {
        var mix = SonicBuffer(frameCount: 0, sampleRate: sampleRate)
        mix.mix(SignatureSound.warmPad(midis: [55, 62, 69, 71], duration: 7.0, attack: bloomRise, release: 3.4, cutoff: 2600, seed: 31, sampleRate: sampleRate))
        mix.mix(SignatureSound.air(duration: 7.0, low: 2000, high: 8000, peak: 0.43, seed: 32, sampleRate: sampleRate), gain: 0.35)
        let wet = ReverbProcessor(decay: 3.2, mix: 0.35).process(mix)
        return DynamicsProcessor.master(wet, peak: 0.26, fadeOut: 0.8)
    }

    /// With Reduce Motion: one soft open fifth and a single glass note, with no
    /// sweep or swell.
    public static func reducedWelcome(sampleRate: Double) -> SonicBuffer {
        var mix = SonicBuffer(frameCount: 0, sampleRate: sampleRate)
        mix.mix(SignatureSound.warmPad(midis: [62, 69], duration: 3.2, attack: 0.5, release: 2.2, cutoff: 1800, seed: 35, sampleRate: sampleRate))
        mix.mix(mono: SignatureSound.glassTone(midi: 81, duration: 1.8, brightness: 0.3, seed: 36, sampleRate: sampleRate), at: 0.25, gain: 0.4)
        let wet = ReverbProcessor(decay: 2.4, mix: 0.35).process(mix)
        return DynamicsProcessor.master(wet, peak: 0.2, fadeOut: 0.5)
    }

    // MARK: Score

    /// The onboarding starts over the app: the atmosphere fades in.
    public static func opening() -> SonicTimeline {
        SonicTimeline([.init(.onboardingAtmosphere)])
    }

    /// The mark starts to come up.
    public static func markAppeared() -> SonicTimeline {
        SonicTimeline([.init(.onboardingMarkRise)])
    }

    /// Where the motif's four notes fall between the first and the last of
    /// them: a lilt that slows into its top note.
    public static let motifPlacement: [Double] = [0, 0.3, 0.58, 1]

    /// The welcome's first page, a greeting written by hand: the mark gathers
    /// into the pen's point, the pen writes, and the page's text comes in as
    /// the last strokes are made. A scatter of glass marks the gathering; the
    /// motif climbs from the pen's first stroke to the arrival of the text.
    ///
    /// - Parameters:
    ///   - gatherStart: When the mark starts to gather into the pen's point.
    ///   - writingStart: When the pen starts to write.
    ///   - textTime: When the page's text comes in.
    public static func greeting(gatherStart: Double, writingStart: Double, textTime: Double) -> SonicTimeline {
        SonicTimeline([.init(.onboardingGlassTurn, at: gatherStart)] + motif(from: writingStart, to: textTime))
    }

    /// A first page that is not a greeting: the motif climbs from the moment
    /// the picture starts to form to the arrival of its text.
    public static func firstPage(pictureStart: Double, textTime: Double) -> SonicTimeline {
        SonicTimeline([.init(.onboardingGlassTurn, at: pictureStart)] + motif(from: pictureStart, to: textTime))
    }

    private static func motif(from start: Double, to end: Double) -> [SonicTimeline.Entry] {
        let span = max(end - start, 0)
        return motifPlacement.enumerated().map { note, share in
            .init(.motifNote(note), at: start + span * share)
        }
    }

    /// The light starts to rise behind the first picture.
    public static func lightRise(start: Double) -> SonicTimeline {
        SonicTimeline([.init(.onboardingBloom, at: start)])
    }

    /// A page after the first: a soft tonal turn now, and a single glass note
    /// as the new page's text comes in. Each page sits a step higher than the
    /// one before, so the pages climb toward the ending.
    public static func pageTurn(index: Int, textTime: Double) -> SonicTimeline {
        let variant = TransitionSound.variant(forPage: index)
        return SonicTimeline([
            .init(.pageTransition(variant)),
            .init(.pageReveal(variant), at: textTime),
        ])
    }

    /// The ending: a note of the motif as each word arrives, a rise through
    /// the black, and the home chord as colour starts to fill the mark.
    public static func finale(wordStarts: [Double], colourStart: Double) -> SonicTimeline {
        let words = wordStarts.suffix(TransitionSound.wordCount)
        // However few words there are, the last is the line's subject and
        // takes the motif's top note.
        let first = TransitionSound.wordCount - words.count
        return SonicTimeline(
            words.enumerated().map { .init(.finaleWord(first + $0.offset), at: $0.element) }
                + [
                    .init(.completionRise, at: max(colourStart - CompletionSound.riseLead, 0)),
                    .init(.completionChord, at: colourStart),
                ]
        )
    }

    // MARK: Score with Reduce Motion

    /// With Reduce Motion the first page appears at rest: one soft chord.
    public static func reducedFirstPage() -> SonicTimeline {
        SonicTimeline([.init(.onboardingReducedWelcome)])
    }

    /// With Reduce Motion a page simply appears: its glass note, nothing else.
    public static func reducedPageTurn(index: Int) -> SonicTimeline {
        SonicTimeline([.init(.pageReveal(TransitionSound.variant(forPage: index)))])
    }

    /// With Reduce Motion the ending is at rest at once: the home chord alone.
    public static func reducedFinale() -> SonicTimeline {
        SonicTimeline([.init(.completionChord, gain: 0.7)])
    }
}
