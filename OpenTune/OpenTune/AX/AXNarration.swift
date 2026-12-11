import Foundation
import OpenTuneCore

struct AXNarrationContextEngine {
    func segmentPlanContext(
        direction: DJDirection,
        profile: DJVoiceProfile,
        memory: MusicMemorySnapshot,
        segmentCount: Int,
        isOpening: Bool
    ) -> DJSegmentPlanContext {
        DJSegmentPlanContext(
            modeTitle: direction.title,
            personalityTitle: profile.personality.title,
            language: profile.language,
            customInstructions: profile.customInstructions,
            facts: DJSegmentPlanner.listenerFacts(memory: memory),
            memory: memory,
            segmentCount: segmentCount,
            isOpening: isOpening,
            commentaryLength: profile.commentaryLength,
            commentaryFrequency: profile.commentaryFrequency
        )
    }
}

enum AXNarrationPlanner {
    static func segments(
        for picks: [DJPick],
        context: DJSegmentPlanContext
    ) async -> [DJPlannedSegment] {
        let candidates = picks.map(\.song).filter { !$0.isLocalTrack }
        guard !candidates.isEmpty else { return [] }
        let planned = await DJSegmentPlanner.plan(candidates: candidates, context: context)
        return planned.isEmpty ? DJSegmentPlanner.fallback(candidates: candidates, context: context) : planned
    }

    static func narrationText(for segment: DJPlannedSegment) -> String {
        DJSegmentPlanner.sanitizedSpeech(segment.userText)
    }
}

struct AXNarrationEngine {
    enum Opportunity: Sendable, Equatable {
        case sessionOpening
        case segmentBoundary
        case directionChange
        case feedbackRecovery
    }

    func shouldNarrate(
        _ opportunity: Opportunity,
        frequency: DJCommentaryFrequency,
        sessionGreetingEnabled: Bool
    ) -> Bool {
        guard frequency != .off else { return false }
        switch opportunity {
        case .sessionOpening:
            return sessionGreetingEnabled
        case .segmentBoundary, .directionChange:
            return true
        case .feedbackRecovery:
            return frequency != .minimal
        }
    }
}
