import Foundation

// MARK: - DJ voice feedback
//
// Voice-specific feedback: what the listener thought of the DJ's talking.
// Two paths, kept clearly separate:
//
// 1. Permanent — `applying(_:to:)` returns a copy of the profile with the
//    feedback baked in. The caller saves that copy as the profile, so the
//    change lasts across sessions.
//
// 2. Session-only — `overlay(for:)` returns a `DJVoiceSessionOverlay`,
//    temporary state the session holds in memory. It is never persisted;
//    applying it to a profile with `applying(to:)` yields the effective
//    profile for this session only, and the stored profile is untouched.
//
// Neither path invents a new setting: every adjustment is a nudge to
// values the profile already owns (frequency, length, enabled categories,
// greeting/summary and speak flags).

public enum DJVoiceFeedbackAction: String, Codable, CaseIterable, Sendable {
    case talkLess
    case talkMore
    case shorterIntros
    case moreDetail
    case moreInsights
    case lessRepetition
    case skipCommentary
    case muteDJ

    public var title: String {
        switch self {
        case .talkLess: return "Talk less"
        case .talkMore: return "Talk more"
        case .shorterIntros: return "Shorter intros"
        case .moreDetail: return "More detail"
        case .moreInsights: return "More insights"
        case .lessRepetition: return "Less repetition"
        case .skipCommentary: return "Skip commentary"
        case .muteDJ: return "Mute DJ voice"
        }
    }
}

public enum DJVoiceFeedback {

    // MARK: - Permanent path

    /// Returns a copy of `profile` with `action` applied durably. The
    /// caller persists the returned profile.
    public static func applying(_ action: DJVoiceFeedbackAction, to profile: DJVoiceProfile) -> DJVoiceProfile {
        var updated = profile
        switch action {
        case .talkLess:
            updated.commentaryFrequency = profile.commentaryFrequency.steppedDown()
        case .talkMore:
            updated.commentaryFrequency = profile.commentaryFrequency.steppedUp()
        case .shorterIntros:
            updated.commentaryLength = profile.commentaryLength.steppedDown()
            updated.speakOverIntros = false
        case .moreDetail:
            updated.commentaryLength = profile.commentaryLength.steppedUp()
        case .moreInsights:
            updated.enabledCategories.formUnion([.listeningInsight, .listeningStats, .recommendationReason])
            if updated.commentaryFrequency == .off {
                updated.commentaryFrequency = .minimal
            }
        case .lessRepetition:
            updated.commentaryFrequency = profile.commentaryFrequency.steppedDown()
            updated.enabledCategories.subtract([.milestone])
        case .skipCommentary:
            // Skipping one commentary is session-only by nature; as a
            // permanent change the closest honest equivalent is silence.
            updated.commentaryFrequency = .off
        case .muteDJ:
            updated.commentaryFrequency = .off
            updated.sessionGreeting = false
            updated.sessionSummary = false
            updated.speakBeforeSongs = false
            updated.speakBetweenSongs = false
            updated.speakOverIntros = false
        }
        updated.updatedAt = Date()
        return updated
    }

    // MARK: - Session-only path

    /// Returns a temporary overlay for `action`. Nothing here is
    /// persisted; the session applies it to the profile in memory and
    /// discards it when the session ends.
    public static func overlay(for action: DJVoiceFeedbackAction) -> DJVoiceSessionOverlay {
        switch action {
        case .talkLess:
            return DJVoiceSessionOverlay(frequencyStep: -1)
        case .talkMore:
            return DJVoiceSessionOverlay(frequencyStep: 1)
        case .shorterIntros:
            return DJVoiceSessionOverlay(lengthStep: -1)
        case .moreDetail:
            return DJVoiceSessionOverlay(lengthStep: 1)
        case .moreInsights:
            return DJVoiceSessionOverlay(extraCategories: [.listeningInsight, .listeningStats, .recommendationReason])
        case .lessRepetition:
            return DJVoiceSessionOverlay(frequencyStep: -1, disabledCategories: [.milestone])
        case .skipCommentary:
            return DJVoiceSessionOverlay(skipNextCommentary: true)
        case .muteDJ:
            return DJVoiceSessionOverlay(muted: true)
        }
    }
}

/// Temporary, in-memory adjustments to a profile for one DJ session. Never
/// persisted and never written back to the profile store.
public struct DJVoiceSessionOverlay: Sendable, Equatable {
    /// -1 talks less for this session, +1 talks more, 0 leaves frequency
    /// alone. Applied as steps, so it composes with the stored frequency.
    public var frequencyStep: Int
    /// -1 shortens intros for this session, +1 adds detail, 0 leaves
    /// length alone.
    public var lengthStep: Int
    /// Extra categories enabled for this session only.
    public var extraCategories: Set<DJCommentaryCategory>
    /// Categories silenced for this session only.
    public var disabledCategories: Set<DJCommentaryCategory>
    /// When `true`, the whole DJ voice stays silent for this session.
    public var muted: Bool
    /// When `true`, the next commentary is skipped once, then the flag is
    /// cleared by the session (the overlay itself is a value — the session
    /// owns clearing it).
    public var skipNextCommentary: Bool

    public init(
        frequencyStep: Int = 0,
        lengthStep: Int = 0,
        extraCategories: Set<DJCommentaryCategory> = [],
        disabledCategories: Set<DJCommentaryCategory> = [],
        muted: Bool = false,
        skipNextCommentary: Bool = false
    ) {
        self.frequencyStep = min(1, max(-1, frequencyStep))
        self.lengthStep = min(1, max(-1, lengthStep))
        self.extraCategories = extraCategories
        self.disabledCategories = disabledCategories
        self.muted = muted
        self.skipNextCommentary = skipNextCommentary
    }

    public var isEmpty: Bool {
        frequencyStep == 0 && lengthStep == 0 && extraCategories.isEmpty && disabledCategories.isEmpty
            && !muted && !skipNextCommentary
    }

    /// The effective profile for this session: the stored profile with
    /// the overlay applied. The stored profile is never modified.
    public func applying(to profile: DJVoiceProfile) -> DJVoiceProfile {
        var effective = profile
        if muted {
            effective.commentaryFrequency = .off
            effective.sessionGreeting = false
            effective.sessionSummary = false
            effective.speakBeforeSongs = false
            effective.speakBetweenSongs = false
            effective.speakOverIntros = false
            return effective
        }
        if frequencyStep < 0 {
            effective.commentaryFrequency = profile.commentaryFrequency.steppedDown()
        } else if frequencyStep > 0 {
            effective.commentaryFrequency = profile.commentaryFrequency.steppedUp()
        }
        if lengthStep < 0 {
            effective.commentaryLength = profile.commentaryLength.steppedDown()
        } else if lengthStep > 0 {
            effective.commentaryLength = profile.commentaryLength.steppedUp()
        }
        effective.enabledCategories.formUnion(extraCategories)
        effective.enabledCategories.subtract(disabledCategories)
        return effective
    }
}
