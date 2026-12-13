import Foundation

/// Discounts rank positions that are less likely to be tapped.
///
/// On a phone the first two or three results get most taps. Offline evaluation
/// and the position-bias log need the same discount to compare fairly. This
/// type returns the probability that a result at a position is examined, from
/// a simple power curve with an optional list-length correction.
enum SKRPositionBiasDiscount {
    /// Probability of examination at 1-based `position`, `0...1`.
    static func examinationProbability(position: Int, exponent: Double = 1.0, minimum: Double = 0.02) -> Double {
        guard position > 0 else { return 0 }
        let value = 1 / pow(Double(position), max(exponent, 0.05))
        return max(minimum, min(1, value))
    }

    /// Discounts a click count at a position, correcting it to what it would
    /// be if every result were equally visible.
    static func correctedClicks(clicks: Int, position: Int, exponent: Double = 1.0) -> Double {
        Double(clicks) / max(examinationProbability(position: position, exponent: exponent), 0.02)
    }

    /// Inverse-propensity weight for logged training events.
    static func inversePropensityWeight(position: Int, exponent: Double = 1.0) -> Double {
        1 / max(examinationProbability(position: position, exponent: exponent), 0.02)
    }

    /// Expected clicks for a score list assuming the power curve, used to
    /// sanity-check a ranked page before it ships.
    static func expectedClicks(scores: [Double], exponent: Double = 1.0) -> Double {
        scores.enumerated().reduce(0) { total, pair in
            let position = pair.offset + 1
            let probability = examinationProbability(position: position, exponent: exponent)
            return total + min(max(pair.element, 0), 1) * probability
        }
    }
}
