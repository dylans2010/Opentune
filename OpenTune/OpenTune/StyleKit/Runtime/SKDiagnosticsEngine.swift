import Foundation
import SwiftUI

// MARK: - Diagnostics
//
// One report that says what the runtime applied, what each registered property
// is wired to, and which values a production consumer reports back. It holds
// style values only — no listening history, no account data, no file paths
// beyond the StyleKit storage folder.

struct SKDiagnosticEntry: Identifiable, Hashable, Sendable {
    var id: String
    var category: SKStyleCategory
    var name: String
    var status: SKCoverageStatus
    var consumers: [SKConsumerReference]
    var expected: String?
    var applied: String?
    var checkedAt: Date?
}

struct SKDiagnosticsReport: Sendable {
    var generatedAt = Date()
    var revision = 0
    var profileName = ""
    var contentHash: UInt64 = 0
    var compileCount = 0
    var recoveryCount = 0
    var lastInvalidation: SKRuntimeInvalidation?
    var lastApplyDuration: TimeInterval = 0
    var appliedConsumers: [String] = []
    var capabilities: [SKRuntimeCapability] = []
    var conflicts: [String] = []
    var unsupportedEffects: [SKEffectID] = []
    var inheritanceChains: [String: [String]] = [:]
    var inheritanceCycles: [String] = []
    var entries: [SKDiagnosticEntry] = []

    var verifiedCount: Int { entries.filter { $0.status == .verified }.count }
    var issueCount: Int { entries.filter { $0.status.isIssue }.count }

    func entries(in category: SKStyleCategory) -> [SKDiagnosticEntry] {
        entries.filter { $0.category == category }
    }

    /// Plain-text report for sharing. Contains style values only.
    var exportText: String {
        var lines: [String] = []
        lines.append("Listenify StyleKit diagnostic report")
        lines.append("Generated: \(ISO8601DateFormatter().string(from: generatedAt))")
        lines.append("Runtime revision: \(revision) · profile: \(profileName)")
        lines.append(String(format: "Compiled hash: %llu · compilations: %d", contentHash, compileCount))
        lines.append("Recoveries: \(recoveryCount) · last apply: \(String(format: "%.2f ms", lastApplyDuration * 1000))")
        if let lastInvalidation {
            lines.append("Last invalidation: \(lastInvalidation.reason.displayName) [\(lastInvalidation.categories.map(\.rawValue).sorted().joined(separator: ", "))]")
        }
        if !appliedConsumers.isEmpty {
            lines.append("Consumers applied: \(appliedConsumers.joined(separator: ", "))")
        }
        lines.append("")
        lines.append("Capabilities")
        for capability in capabilities {
            lines.append("- \(capability.title): \(capability.isSupported ? "supported" : "unavailable") — \(capability.detail)")
        }
        if !conflicts.isEmpty {
            lines.append("")
            lines.append("Rule conflicts")
            lines.append(contentsOf: conflicts.map { "- \($0)" })
        }
        if !inheritanceCycles.isEmpty {
            lines.append("")
            lines.append("Inheritance cycles: \(inheritanceCycles.joined(separator: ", "))")
        }
        lines.append("")
        lines.append("Coverage — verified \(verifiedCount), issues \(issueCount), total \(entries.count)")
        for category in SKStyleCategory.allCases {
            let rows = entries(in: category)
            guard !rows.isEmpty else { continue }
            lines.append("")
            lines.append("[\(category.displayName)]")
            for row in rows {
                var line = "- \(row.name): \(row.status.displayName)"
                if let expected = row.expected {
                    line += " (expected \(expected)"
                    if let applied = row.applied { line += ", applied \(applied)" }
                    line += ")"
                }
                lines.append(line)
            }
        }
        return lines.joined(separator: "\n")
    }
}

@MainActor
@Observable
final class SKDiagnosticsEngine {
    static let shared = SKDiagnosticsEngine()

    private(set) var lastReport: SKDiagnosticsReport?

    private init() {}

    @discardableResult
    func buildReport() -> SKDiagnosticsReport {
        let runtime = SKRuntimeEngine.shared
        let coverage = SKStyleCoverageEngine.shared
        let manager = SKStyleManager.shared
        let style = manager.resolved

        var report = SKDiagnosticsReport()
        report.generatedAt = Date()
        report.revision = runtime.snapshot.revision
        report.profileName = runtime.snapshot.profileName.isEmpty ? manager.resolved.sourceProfileName : runtime.snapshot.profileName
        report.contentHash = runtime.snapshot.compiled.contentHash
        report.compileCount = SKDesignTokenEngine.shared.compileCount
        report.recoveryCount = runtime.recoveryCount
        report.lastInvalidation = runtime.lastInvalidation
        report.lastApplyDuration = runtime.lastApplyDuration
        report.appliedConsumers = runtime.snapshot.appliedConsumerIDs
        report.capabilities = runtime.capabilities.all
        report.conflicts = SKAdaptiveEngine.shared.conflicts
        report.unsupportedEffects = SKVisualEffectsEngine.shared.unsupportedLayerIDs

        let inheritance = SKStyleInheritanceEngine.resolve(
            profiles: manager.profiles,
            inheritances: manager.document.inheritances
        )
        report.inheritanceChains = inheritance.chains
        report.inheritanceCycles = inheritance.cycles

        report.entries = coverage.registry.map { property in
            let check = coverage.checks[property.id]
            return SKDiagnosticEntry(
                id: property.id,
                category: property.category,
                name: property.name,
                status: coverage.status(for: property),
                consumers: property.consumers,
                expected: check?.expected,
                applied: check?.applied,
                checkedAt: check?.checkedAt
            )
        }

        // Guard against a preview only entry that names a category with no
        // production consumer anywhere: the token still compiles, so the value
        // in `style` is real and worth reporting.
        if style.sourceProfileName.isEmpty {
            report.profileName = String(localized: "Default")
        }
        lastReport = report
        return report
    }
}

// MARK: - Inspector

struct SKInspectorCategoryRow: Identifiable, Hashable, Sendable {
    var id: String { category.rawValue }
    var category: SKStyleCategory
    var sourceProfileName: String
    var steps: [String]
    var inheritedFrom: String?
}

struct SKStyleInspectorReport: Sendable {
    var activeProfileName = ""
    var activeRuleName: String?
    var manualOverride: Bool = false
    var rows: [SKInspectorCategoryRow] = []
    var notes: [String] = []

    func row(for category: SKStyleCategory) -> SKInspectorCategoryRow? {
        rows.first { $0.category == category }
    }
}

/// Answers "why does this look like this" without view introspection: it
/// re-runs the same resolver steps and names each contributor.
@MainActor
@Observable
final class SKStyleInspector {
    static let shared = SKStyleInspector()

    private(set) var lastReport: SKStyleInspectorReport?

    private init() {}

    @discardableResult
    func inspect() -> SKStyleInspectorReport {
        let manager = SKStyleManager.shared
        let manual = (manager.manualOverrideUntil ?? .distantPast) > Date()
        let trace = SKStyleResolver.trace(
            document: manager.document,
            context: manager.context,
            manualOverride: manual
        )
        let inheritance = SKStyleInheritanceEngine.resolve(
            profiles: manager.profiles,
            inheritances: manager.document.inheritances
        )

        var report = SKStyleInspectorReport()
        report.activeProfileName = trace.activeProfileName
        report.activeRuleName = trace.winningRuleName
        report.manualOverride = manual
        report.notes = trace.notes
        if inheritance.cycles.isEmpty == false {
            report.notes.append(String(localized: "Inheritance cycle: \(inheritance.cycles.joined(separator: ", "))"))
        }
        for (profileID, baseID) in inheritance.missingBases {
            report.notes.append(String(localized: "Style \(profileID) inherits from a missing style \(baseID)."))
        }

        report.rows = SKStyleCategory.allCases.map { category in
            SKInspectorCategoryRow(
                category: category,
                sourceProfileName: trace.sourceProfileNames[category] ?? trace.activeProfileName,
                steps: trace.steps[category] ?? [],
                inheritedFrom: manager.document.inheritances[manager.document.activeProfileID ?? ""]?.inheritedCategories.contains(category) == true
                    ? manager.document.inheritances[manager.document.activeProfileID ?? ""]?.baseProfileID
                    : nil
            )
        }

        lastReport = report
        return report
    }
}
