import Foundation

/// Every sound SonicKit can generate. A cue is rendered once per synthesis
/// configuration and cached under `cacheName`.
public enum SonicCue: Hashable, Sendable {
    /// The whole OpenTune signature as one piece.
    case signature
    case onboardingAtmosphere
    case onboardingMarkRise
    case onboardingGlassTurn
    case onboardingBloom
    case onboardingReducedWelcome
    /// One note of the signature motif, 0 through 4.
    case motifNote(Int)
    case pageTransition(Int)
    case pageReveal(Int)
    case finaleWord(Int)
    case completionRise
    case completionChord

    public var cacheName: String {
        switch self {
        case .signature: "signature"
        case .onboardingAtmosphere: "onboarding-atmosphere"
        case .onboardingMarkRise: "onboarding-mark-rise"
        case .onboardingGlassTurn: "onboarding-glass-turn"
        case .onboardingBloom: "onboarding-bloom"
        case .onboardingReducedWelcome: "onboarding-reduced-welcome"
        case .motifNote(let index): "motif-note-\(index)"
        case .pageTransition(let variant): "page-transition-\(variant)"
        case .pageReveal(let variant): "page-reveal-\(variant)"
        case .finaleWord(let index): "finale-word-\(index)"
        case .completionRise: "completion-rise"
        case .completionChord: "completion-chord"
        }
    }

    /// Synthesizes the cue. Pure and deterministic: the same cue at the same
    /// sample rate is the same audio, sample for sample.
    public func render(sampleRate: Double) -> SonicBuffer {
        switch self {
        case .signature: SignatureSound.render(sampleRate: sampleRate)
        case .onboardingAtmosphere: OnboardingSound.atmosphere(sampleRate: sampleRate)
        case .onboardingMarkRise: OnboardingSound.markRise(sampleRate: sampleRate)
        case .onboardingGlassTurn: OnboardingSound.glassTurn(sampleRate: sampleRate)
        case .onboardingBloom: OnboardingSound.bloom(sampleRate: sampleRate)
        case .onboardingReducedWelcome: OnboardingSound.reducedWelcome(sampleRate: sampleRate)
        case .motifNote(let index): SignatureSound.motifNote(index, sampleRate: sampleRate)
        case .pageTransition(let variant): TransitionSound.pageTransition(variant, sampleRate: sampleRate)
        case .pageReveal(let variant): TransitionSound.pageReveal(variant, sampleRate: sampleRate)
        case .finaleWord(let index): TransitionSound.finaleWord(index, sampleRate: sampleRate)
        case .completionRise: CompletionSound.rise(sampleRate: sampleRate)
        case .completionChord: CompletionSound.chord(sampleRate: sampleRate)
        }
    }

    /// Every cue the onboarding can ask for, in the order it first needs them.
    public static let onboarding: [SonicCue] =
        [.onboardingMarkRise, .onboardingAtmosphere, .onboardingGlassTurn, .onboardingBloom]
        + (0..<4).map(SonicCue.motifNote)
        + (0..<TransitionSound.variantCount).flatMap { [.pageTransition($0), .pageReveal($0)] }
        + (0..<TransitionSound.wordCount).map(SonicCue.finaleWord)
        + [.completionRise, .completionChord]

    /// What the onboarding plays with Reduce Motion on.
    public static let reducedOnboarding: [SonicCue] =
        [.onboardingReducedWelcome]
        + (0..<TransitionSound.variantCount).map(SonicCue.pageReveal)
        + [.completionChord]
}
