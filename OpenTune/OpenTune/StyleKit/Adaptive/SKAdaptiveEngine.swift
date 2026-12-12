import Foundation
import SwiftUI

// MARK: - Adaptive engine
//
// Evaluates automation rules deterministically against the current
// SKStyleContext. Rules are resolved inside SKStyleResolver; this engine owns
// context tracking (fed by SKStyleKitHost) and conflict reporting.

@MainActor
@Observable
final class SKAdaptiveEngine {
    static let shared = SKAdaptiveEngine()

    /// The rule currently winning resolution, if any (for UI display).
    private(set) var activeRule: SKAutomationRule?
    private(set) var conflicts: [String] = []

    private init() {}

    /// Re-evaluate against the latest document/context. Called by the manager
    /// whenever the resolved style is rebuilt.
    func evaluate(context: SKStyleContext, rules: [SKAutomationRule], manualOverride: Bool) {
        let matching = rules
            .filter { $0.targetProfileID != nil && $0.matches(context) }
            .sorted { $0.priority > $1.priority }
        activeRule = manualOverride ? nil : matching.first

        // Conflict detection: two enabled rules at the same priority targeting
        // different profiles is ambiguous — surface it to the rule editor.
        var seen: [Int: SKAutomationRule] = [:]
        var newConflicts: [String] = []
        for rule in matching {
            if let existing = seen[rule.priority],
               existing.targetProfileID != rule.targetProfileID {
                newConflicts.append(
                    String(localized: "\(existing.name) and \(rule.name) share priority \(rule.priority) but select different styles.")
                )
            } else {
                seen[rule.priority] = rule
            }
        }
        conflicts = newConflicts
    }

    /// Preview: which rules would fire for a hypothetical context.
    func previewMatches(context: SKStyleContext, rules: [SKAutomationRule]) -> [SKAutomationRule] {
        rules.filter { $0.matches(context) }.sorted { $0.priority > $1.priority }
    }
}

// MARK: - Automation engine
//
// Scheduled and temporary activations + a 30 s re-evaluation tick so
// time-windowed rules and expiring overrides take effect without user action.

@MainActor
@Observable
final class SKAutomationEngine {
    static let shared = SKAutomationEngine()

    private(set) var running = false
    private var tickTask: Task<Void, Never>?

    private init() {}

    func start() {
        guard !running else { return }
        running = true
        tickTask = Task { @MainActor in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(30))
                guard !Task.isCancelled else { return }
                SKStyleManager.shared.updateContext { ctx in
                    // Refresh the clock fields the rules test.
                    let hour = Calendar.current.component(.hour, from: Date())
                    if ctx.hourOfDay != hour { ctx.hourOfDay = hour }
                }
            }
        }
    }

    func stop() {
        running = false
        tickTask?.cancel()
        tickTask = nil
    }

    /// Activate a profile temporarily — the pin expires automatically.
    func activateTemporarily(profileID: String, for duration: TimeInterval) {
        let manager = SKStyleManager.shared
        manager.applyProfile(id: profileID)
        manager.pinManualOverride(until: Date().addingTimeInterval(duration))
    }

    /// Creates a scheduled rule skeleton — used by the rule editor.
    func scheduledRule(name: String, profileID: String, startHour: Int, endHour: Int) -> SKAutomationRule {
        var rule = SKAutomationRule(name: name)
        rule.targetProfileID = profileID
        rule.scheduleStartHour = startHour
        rule.scheduleEndHour = endHour
        rule.conditions = [SKAdaptiveCondition(kind: .timeOfDay)]
        rule.conditions[0].min = Double(startHour)
        rule.conditions[0].max = Double(endHour)
        return rule
    }
}
