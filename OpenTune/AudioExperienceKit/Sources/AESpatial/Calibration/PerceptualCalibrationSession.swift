import Foundation
import AEFoundation

/// What a calibration trial is testing.
public enum AECalibrationAxis: String, Codable, Sendable, CaseIterable, Hashable {
    case frontBack
    case elevation

    public var prompt: String {
        switch self {
        case .frontBack: "Which rendering places the source in front of you more clearly?"
        case .elevation: "Which rendering places the overhead source higher and more clearly?"
        }
    }
}

/// One A/B trial. `preferredProfileID` stays nil until the listener answers.
public struct AECalibrationTrial: Codable, Sendable, Hashable, Identifiable {
    public var id: UUID
    public var axis: AECalibrationAxis
    public var firstProfileID: String
    public var secondProfileID: String
    public var preferredProfileID: String?
    public var presentedAt: Date

    public init(
        id: UUID = UUID(),
        axis: AECalibrationAxis,
        firstProfileID: String,
        secondProfileID: String,
        preferredProfileID: String? = nil,
        presentedAt: Date = Date()
    ) {
        self.id = id
        self.axis = axis
        self.firstProfileID = firstProfileID
        self.secondProfileID = secondProfileID
        self.preferredProfileID = preferredProfileID
        self.presentedAt = presentedAt
    }
}

/// A perceptual localisation calibration session.
///
/// The session records real listener choices; it never invents them. A profile is only recommended
/// after the minimum number of answered trials, and the score reports the raw win rate.
public struct AEPerceptualCalibrationSession: Codable, Sendable, Hashable {
    public var profileIDs: [String]
    public var trials: [AECalibrationTrial]
    public var minimumTrialsForRecommendation: Int

    public init(
        profileIDs: [String],
        trials: [AECalibrationTrial] = [],
        minimumTrialsForRecommendation: Int = 6
    ) {
        self.profileIDs = profileIDs
        self.trials = trials
        self.minimumTrialsForRecommendation = max(2, minimumTrialsForRecommendation)
    }

    public var answeredTrials: [AECalibrationTrial] { trials.filter { $0.preferredProfileID != nil } }

    public mutating func present(_ trial: AECalibrationTrial) throws(AEError) {
        guard profileIDs.contains(trial.firstProfileID), profileIDs.contains(trial.secondProfileID) else {
            throw AEError(code: .invalidArgument, message: "Calibration trial references an unknown profile.")
        }
        guard trial.firstProfileID != trial.secondProfileID else {
            throw AEError(code: .invalidArgument, message: "A/B calibration needs two different profiles.")
        }
        trials.append(trial)
    }

    public mutating func answer(trialID: UUID, preferredProfileID: String?) throws(AEError) {
        guard let index = trials.firstIndex(where: { $0.id == trialID }) else {
            throw AEError(code: .notFound, message: "Calibration trial not found.")
        }
        if let preferredProfileID {
            guard profileIDs.contains(preferredProfileID) else {
                throw AEError(code: .invalidArgument, message: "Answer references an unknown profile.")
            }
        }
        trials[index].preferredProfileID = preferredProfileID
    }

    /// Win rate per profile over answered trials. Ties (nil answers) are excluded.
    public var scores: [String: Double] {
        var wins = Dictionary(uniqueKeysWithValues: profileIDs.map { ($0, 0.0) })
        var counts = Dictionary(uniqueKeysWithValues: profileIDs.map { ($0, 0.0) })
        for trial in answeredTrials {
            guard let preferred = trial.preferredProfileID else { continue }
            wins[preferred, default: 0] += 1
            counts[trial.firstProfileID, default: 0] += 1
            counts[trial.secondProfileID, default: 0] += 1
        }
        var result: [String: Double] = [:]
        for id in profileIDs {
            let total = counts[id] ?? 0
            result[id] = total > 0 ? (wins[id] ?? 0) / total : 0
        }
        return result
    }

    /// The best profile, or nil when there is not enough evidence.
    public var recommendedProfileID: String? {
        guard answeredTrials.count >= minimumTrialsForRecommendation else { return nil }
        guard let best = scores.max(by: { $0.value < $1.value }) else { return nil }
        return best.value > 0.5 ? best.key : nil
    }

    public var evidenceSummary: String {
        "\(answeredTrials.count) answered of \(trials.count) trials. "
            + "Recommendation requires \(minimumTrialsForRecommendation)."
    }
}
