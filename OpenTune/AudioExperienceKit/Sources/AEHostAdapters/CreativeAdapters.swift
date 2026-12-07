import Foundation
import AEFoundation
import AEIntelligence
import AEOptimization
import AEStudio

// MARK: - Sing

/// Resolves stems for Sing through the SDK's single separation pipeline.
///
/// Native studio stems always win; the adapter never runs a second model and never relabels an
/// estimated separation as a studio multitrack.
public struct AESingStemAdapter: Sendable {
    private let orchestrator: AEUnifiedSeparationOrchestrator

    public init(provider: (any AESourceSeparatorProvider)? = nil) {
        orchestrator = AEUnifiedSeparationOrchestrator(provider: provider)
    }

    public func resolveStems(
        for request: AESeparationRequest,
        destination: URL? = nil,
        progress: @Sendable (Double) -> Void = { _ in }
    ) async throws(AEError) -> AESeparationResult {
        try await orchestrator.separate(request: request, destination: destination, progress: progress)
    }
}

// MARK: - Lyrics

/// Keeps synchronized lyrics aligned when the practice engine changes playback speed.
///
/// A speed of `0.5x` makes every moment arrive twice as late in wall-clock time, so the stored
/// superclock ticks are divided by the speed. Ticks are never resampled through floating seconds.
public struct AELyricTimingAdapter: Sendable {
    public init() {}

    public func rescaled(_ lines: [AETimedLyricLine], playbackSpeed: Double) -> [AETimedLyricLine] {
        let speed = min(max(playbackSpeed, 0.5), 2.0)
        guard abs(speed - 1) > 1e-9 else { return lines }
        return lines.map { line in
            var copy = line
            copy.startTicks = Int64((Double(line.startTicks) / speed).rounded())
            copy.endTicks = line.endTicks.map { Int64((Double($0) / speed).rounded()) }
            return copy
        }
    }

    /// The lyric line that is current at a playback position, if any.
    public func activeLine(in lines: [AETimedLyricLine], atTicks ticks: Int64) -> AETimedLyricLine? {
        lines.last { line in
            guard line.startTicks <= ticks else { return false }
            if let end = line.endTicks { return ticks < end }
            return true
        }
    }
}

// MARK: - DJ Voice

/// Ducking settings for the dedicated voice bus.
public struct AEDuckConfiguration: Codable, Sendable, Hashable {
    public var midBandReductionDB: Double
    public var broadbandReductionDB: Double
    public var attackMilliseconds: Double
    public var holdMilliseconds: Double
    public var releaseMilliseconds: Double

    public init(
        midBandReductionDB: Double = 12,
        broadbandReductionDB: Double = 4,
        attackMilliseconds: Double = 25,
        holdMilliseconds: Double = 150,
        releaseMilliseconds: Double = 500
    ) {
        self.midBandReductionDB = min(max(midBandReductionDB, 0), 24)
        self.broadbandReductionDB = min(max(broadbandReductionDB, 0), 24)
        self.attackMilliseconds = max(1, attackMilliseconds)
        self.holdMilliseconds = max(0, holdMilliseconds)
        self.releaseMilliseconds = max(1, releaseMilliseconds)
    }
}

/// A sample-accurate ducking envelope for the decks while DJ Voice speaks.
///
/// This is the control signal only: it is applied by the dual-deck mixer, not by a second
/// compressor. The envelope is one-pole attack/release with a hold stage.
public struct AEDuckEnvelope: Sendable {
    public let configuration: AEDuckConfiguration
    private var currentReductionDB: Double = 0
    private var holdRemainingSamples: Int = 0

    public init(configuration: AEDuckConfiguration = AEDuckConfiguration()) {
        self.configuration = configuration
    }

    public var reductionDB: Double { currentReductionDB }

    /// Advances the envelope by one sample and returns the mid-band reduction in dB (negative).
    public mutating func midBandGainDB(isSpeaking: Bool, sampleRate: Double) -> Double {
        advance(isSpeaking: isSpeaking, sampleRate: sampleRate)
        return -currentReductionDB * (configuration.midBandReductionDB / max(configuration.midBandReductionDB, 1e-9))
    }

    /// Advances the envelope by one sample and returns the broadband gain in dB (negative).
    public mutating func broadbandGainDB(isSpeaking: Bool, sampleRate: Double) -> Double {
        advance(isSpeaking: isSpeaking, sampleRate: sampleRate)
        let ratio = configuration.broadbandReductionDB / max(configuration.midBandReductionDB, 1e-9)
        return -currentReductionDB * min(1, ratio)
    }

    public mutating func reset() {
        currentReductionDB = 0
        holdRemainingSamples = 0
    }

    private mutating func advance(isSpeaking: Bool, sampleRate: Double) {
        guard sampleRate > 0 else { return }
        if isSpeaking {
            holdRemainingSamples = Int(configuration.holdMilliseconds / 1_000 * sampleRate)
            let coefficient = 1 - exp(-1 / (configuration.attackMilliseconds / 1_000 * sampleRate))
            currentReductionDB += (configuration.midBandReductionDB - currentReductionDB) * coefficient
        } else if holdRemainingSamples > 0 {
            holdRemainingSamples -= 1
        } else {
            let coefficient = 1 - exp(-1 / (configuration.releaseMilliseconds / 1_000 * sampleRate))
            currentReductionDB -= currentReductionDB * coefficient
        }
        currentReductionDB = min(max(currentReductionDB, 0), configuration.midBandReductionDB)
    }
}

// MARK: - Transition Studio

/// Plans a transition from the SDK's cached musical intelligence.
public struct AETransitionAdapter: Sendable {
    public init() {}

    public func profile(
        for track: AETrackDescriptor,
        intelligence: AEMusicalIntelligence,
        hasNativeStems: Bool = false
    ) -> AETrackTransitionProfile {
        AETrackTransitionProfile(
            track: track,
            intelligence: intelligence,
            hasNativeStems: hasNativeStems,
            leadingSilenceSeconds: intelligence.sections.first.map { max(0, $0.startSeconds) },
            trailingSilenceSeconds: intelligence.sections.last.map { max(0, intelligence.durationSeconds - $0.endSeconds) }
        )
    }

    public func plan(
        outgoing: AETrackDescriptor,
        outgoingIntelligence: AEMusicalIntelligence,
        incoming: AETrackDescriptor,
        incomingIntelligence: AEMusicalIntelligence,
        settings: AETransitionSettings = .standard
    ) throws(AEError) -> AETransitionPlan {
        let from = profile(for: outgoing, intelligence: outgoingIntelligence)
        let to = profile(for: incoming, intelligence: incomingIntelligence)
        return try AETransitionPlanner.plan(outgoing: from, incoming: to, settings: settings)
    }

    public func compatibility(
        outgoing: AEMusicalIntelligence,
        incoming: AEMusicalIntelligence
    ) -> AECompatibilityVector {
        CompatibilityScorer.score(
            outgoing: AETrackTransitionProfile(track: AETrackDescriptor(id: outgoing.contentDigest, title: ""), intelligence: outgoing),
            incoming: AETrackTransitionProfile(track: AETrackDescriptor(id: incoming.contentDigest, title: ""), intelligence: incoming)
        )
    }
}

// MARK: - DJ

/// Read-only DJ view of analysed cue points. The DJ never invents cues that analysis did not find.
public struct AEDJAdapter: Sendable {
    public init() {}

    public func cuePoints(for intelligence: AEMusicalIntelligence) -> [AEDJCuePoint] {
        intelligence.cuePoints
    }

    public func loopablePhrases(for intelligence: AEMusicalIntelligence) -> [AEDJCuePoint] {
        intelligence.cuePoints.filter { $0.kind == .loopPhrase }
    }

    public func energy(atSeconds seconds: Double, intelligence: AEMusicalIntelligence) -> Double? {
        guard !intelligence.sections.isEmpty else { return nil }
        let section = intelligence.sections.first { seconds >= $0.startSeconds && seconds < $0.endSeconds }
        return section?.energy
    }
}
