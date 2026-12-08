import Foundation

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

public struct DJVoiceSessionOverlay: Sendable, Equatable {
    public var frequencyStep: Int
    public var lengthStep: Int
    public var extraCategories: Set<DJCommentaryCategory>
    public var disabledCategories: Set<DJCommentaryCategory>
    public var muted: Bool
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
