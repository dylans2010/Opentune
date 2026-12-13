import Foundation

/// Temperature-scaled softmax over rank scores.
///
/// Used where a probability-like weight is wanted: section balancing, blend
/// weights between providers, and confidence reporting. A high temperature
/// flattens the distribution (uncertain), a low one sharpens it (confident).
/// The implementation subtracts the maximum first so long lists never
/// overflow `exp`.
enum SKRSoftmaxGadget {
    /// Returns weights that sum to 1 (or an empty array for empty input).
    static func weights(_ scores: [Double], temperature: Double = 1) -> [Double] {
        guard !scores.isEmpty else { return [] }
        let t = max(temperature, 0.0001)
        guard let peak = scores.max() else { return [] }
        let exps = scores.map { exp(($0 - peak) / t) }
        let total = exps.reduce(0, +)
        guard total > 0 else {
            return Array(repeating: 1.0 / Double(scores.count), count: scores.count)
        }
        return exps.map { $0 / total }
    }

    /// Normalised entropy of the weight distribution, in `0...1`.
    /// `1` means every candidate is equally likely; near `0` means one
    /// candidate carries almost all the mass.
    static func entropy(_ scores: [Double], temperature: Double = 1) -> Double {
        let w = weights(scores, temperature: temperature)
        guard w.count > 1 else { return 0 }
        let h = -w.reduce(0.0) { $0 + ($1 > 0 ? $1 * log($1) : 0) }
        return h / log(Double(w.count))
    }

    /// Chooses the temperature that brings entropy closest to `target`
    /// using a short bisection search. Pure and bounded (20 steps).
    static func temperature(matchingEntropy target: Double, scores: [Double]) -> Double {
        guard scores.count > 1 else { return 1 }
        var low = 0.01, high = 100.0
        for _ in 0..<20 {
            let mid = (low + high) / 2
            if entropy(scores, temperature: mid) > target {
                low = mid
            } else {
                high = mid
            }
        }
        return (low + high) / 2
    }
}
