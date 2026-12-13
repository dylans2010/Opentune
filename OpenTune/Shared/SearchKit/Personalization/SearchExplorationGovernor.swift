import Foundation

/// Exploration budget governor: keeps the rate of unfamiliar suggestions
/// (entities the user has never opened) near a target fraction of everything
/// presented, so personalization doesn't collapse into a filter bubble but
/// novelty never floods the list either.
///
/// A rolling window records whether each presented candidate was familiar;
/// `allowsUnfamiliarSuggestion` admits one whenever the observed rate is under
/// target, and `noteExplorationAccepted` tracks how often novelty pays off.
struct SearchExplorationGovernor: Codable, Sendable {
    static let defaultTargetRate = 0.15
    static let defaultWindowSize = 40
    static let minimumSamples = 8

    var targetRate: Double
    var windowSize: Int
    private(set) var window: [Bool] // true = the presented candidate was unfamiliar
    private(set) var totalPresented: Int
    private(set) var totalUnfamiliarPresented: Int
    private(set) var acceptedExplorations: Int

    init(
        targetRate: Double = SearchExplorationGovernor.defaultTargetRate,
        windowSize: Int = SearchExplorationGovernor.defaultWindowSize,
        window: [Bool] = [],
        totalPresented: Int = 0,
        totalUnfamiliarPresented: Int = 0,
        acceptedExplorations: Int = 0
    ) {
        self.targetRate = min(1, max(0, targetRate))
        self.windowSize = max(windowSize, Self.minimumSamples)
        self.window = Array(window.suffix(self.windowSize))
        self.totalPresented = max(0, totalPresented)
        self.totalUnfamiliarPresented = max(0, totalUnfamiliarPresented)
        self.acceptedExplorations = max(0, acceptedExplorations)
    }

    private enum CodingKeys: String, CodingKey {
        case targetRate
        case windowSize
        case window
        case totalPresented
        case totalUnfamiliarPresented
        case acceptedExplorations
    }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            targetRate: try container.decodeIfPresent(Double.self, forKey: .targetRate) ?? Self.defaultTargetRate,
            windowSize: try container.decodeIfPresent(Int.self, forKey: .windowSize) ?? Self.defaultWindowSize,
            window: try container.decodeIfPresent([Bool].self, forKey: .window) ?? [],
            totalPresented: try container.decodeIfPresent(Int.self, forKey: .totalPresented) ?? 0,
            totalUnfamiliarPresented: try container.decodeIfPresent(Int.self, forKey: .totalUnfamiliarPresented) ?? 0,
            acceptedExplorations: try container.decodeIfPresent(Int.self, forKey: .acceptedExplorations) ?? 0
        )
    }

    private var unfamiliarInWindow: Int {
        window.reduce(0) { $0 + ($1 ? 1 : 0) }
    }

    /// Observed unfamiliar-suggestion rate over the rolling window; nil until
    /// enough samples exist to judge.
    var observedRate: Double? {
        guard window.count >= Self.minimumSamples else { return nil }
        return Double(unfamiliarInWindow) / Double(window.count)
    }

    /// Lifetime acceptance ratio for unfamiliar suggestions that were shown.
    var explorationHitRate: Double {
        guard totalUnfamiliarPresented > 0 else { return 0 }
        return Double(acceptedExplorations) / Double(totalUnfamiliarPresented)
    }

    /// Records one presented candidate.
    mutating func notePresented(wasUnfamiliar: Bool) {
        window.append(wasUnfamiliar)
        if window.count > windowSize { window.removeFirst(window.count - windowSize) }
        totalPresented += 1
        if wasUnfamiliar { totalUnfamiliarPresented += 1 }
    }

    /// Records that an unfamiliar suggestion was opened — pays back budget.
    mutating func noteExplorationAccepted() {
        acceptedExplorations += 1
    }

    /// How many unfamiliar suggestions the window is under its target.
    func deficit() -> Int {
        let allowed = Int((targetRate * Double(window.count)).rounded(.up))
        return max(0, allowed - unfamiliarInWindow)
    }

    /// Whether the next slot may go to an unfamiliar candidate. With too few
    /// samples the governor stays permissive; afterwards it admits only while
    /// the window is under target.
    func allowsUnfamiliarSuggestion() -> Bool {
        guard let observed = observedRate else { return true }
        return observed < targetRate || deficit() > 0
    }
}
