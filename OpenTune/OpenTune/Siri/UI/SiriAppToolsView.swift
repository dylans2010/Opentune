import SwiftUI

/// Value-based destinations for the Siri directory, registered once at the root of `RoutedStack`.
enum SiriToolsDestination: Hashable {
    case category(SiriActionCategory)
    case action(id: String)
    case diagnostics
}

struct SiriToolsDestinationView: View {
    let destination: SiriToolsDestination

    var body: some View {
        switch destination {
        case let .category(category): SiriCategoryView(category: category)
        case let .action(id):
            if let action = SiriActionRegistry.byID[id] {
                SiriAppToolDetailView(action: action)
            } else {
                ContentUnavailableView("Action Unavailable", systemImage: "questionmark.circle", description: Text("This action isn't part of this version of Listenify."))
            }
        case .diagnostics: SiriDiagnosticsView()
        }
    }
}

enum SiriActionFilter: String, CaseIterable, Identifiable {
    case all, available, unavailable, foreground, background, conversational, appShortcut

    var id: String { rawValue }

    var title: LocalizedStringKey {
        switch self {
        case .all: "All Actions"
        case .available: "Available Now"
        case .unavailable: "Unavailable"
        case .foreground: "Opens Listenify"
        case .background: "Runs in Background"
        case .conversational: "Conversational Siri"
        case .appShortcut: "App Shortcut Phrases"
        }
    }

    @MainActor
    func includes(_ action: SiriActionDescriptor) -> Bool {
        switch self {
        case .all: true
        case .available: SiriCapabilityManager.isAvailable(action)
        case .unavailable: !SiriCapabilityManager.isAvailable(action)
        case .foreground: action.execution == .foreground
        case .background: action.execution == .background
        case .conversational: action.isTool || action.schema != nil
        case .appShortcut: ListenifyAppShortcuts.intentIdentifiers.contains(action.id)
        }
    }
}

/// Lower-cased text for each action, built once, so searching a large catalogue stays instant.
@MainActor
enum SiriActionSearchIndex {
    private static let haystacks: [String: String] = {
        var result: [String: String] = [:]
        for action in SiriActionRegistry.all {
            var parts = [String(localized: action.title), String(localized: action.summary), String(localized: action.category.title)]
            parts += action.examples.map { String(localized: $0) }
            parts += action.keywords
            parts += action.features.map { String(localized: $0.name) }
            parts += action.contentTypes.map { String(localized: $0) }
            result[action.id] = parts.joined(separator: "\n").folding(options: [.diacriticInsensitive, .caseInsensitive], locale: .current)
        }
        return result
    }()

    static func matches(_ action: SiriActionDescriptor, _ query: String) -> Bool {
        let terms = query.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: .current)
            .split(whereSeparator: \.isWhitespace)
        guard !terms.isEmpty, let haystack = haystacks[action.id] else { return true }
        return terms.allSatisfy { haystack.contains($0) }
    }
}

struct SiriAppToolsView: View {
    @State private var searchText = ""
    @State private var filter = SiriActionFilter.all

    private var overview: SiriCapabilityManager.Overview { SiriCapabilityManager.overview() }

    private var isBrowsing: Bool {
        filter == .all && searchText.trimmingCharacters(in: .whitespaces).isEmpty
    }

    private var results: [SiriActionDescriptor] {
        SiriActionRegistry.all.filter { filter.includes($0) && SiriActionSearchIndex.matches($0, searchText) }
    }

    var body: some View {
        List {
            if isBrowsing {
                overviewSection
                categoriesSection
                compatibilitySection
                diagnosticsSection
            } else {
                resultsSection
            }
        }
        .navigationTitle("Siri & Apple Intelligence")
        .navigationBarTitleDisplayMode(.inline)
        .searchable(text: $searchText, placement: .navigationBarDrawer(displayMode: .always), prompt: Text("Search actions and phrases"))
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Picker("Filter", selection: $filter) {
                        ForEach(SiriActionFilter.allCases) { Text($0.title).tag($0) }
                    }
                } label: {
                    Label("Filter", systemImage: filter == .all ? "line.3.horizontal.decrease.circle" : "line.3.horizontal.decrease.circle.fill")
                }
                .accessibilityValue(Text(filter.title))
            }
        }
    }

    private var overviewSection: some View {
        Section {
            VStack(alignment: .leading, spacing: 6) {
                Label {
                    Text("Ask Siri for Listenify")
                } icon: {
                    IntelligenceSymbol(size: 18)
                }
                    .font(.headline)
                    .foregroundStyle(AppTheme.primaryText)
                Text("Listenify gives Siri, Shortcuts and Spotlight real actions for playback, your library, playlists, the DJ, downloads, Rewind and more. This directory lists every one, with phrases you can say.")
                    .font(.subheadline)
                    .foregroundStyle(AppTheme.subtle)
            }
            .padding(.vertical, 4)
            .accessibilityElement(children: .combine)

            LabeledContent("Actions", value: overview.totalActions.formatted())
            LabeledContent("Available now", value: overview.availableActions.formatted())
            LabeledContent("Categories", value: overview.categories.formatted())
            LabeledContent("With an App Shortcut phrase", value: overview.appShortcuts.formatted())
            LabeledContent("Run in the background", value: overview.backgroundActions.formatted())
            LabeledContent("Open Listenify", value: overview.foregroundActions.formatted())
            if overview.supportsModernIntents {
                LabeledContent("Conversational Siri tools", value: overview.siriTools.formatted())
                LabeledContent("Apple-defined schemas", value: overview.appleSchemas.formatted())
            }
        } footer: {
            if !SiriCapabilityManager.isIntegrationEnabled {
                Text("Siri integration is turned off in this build of Listenify, so none of these actions will run.")
            }
        }
    }

    private var categoriesSection: some View {
        Section("Categories") {
            ForEach(SiriActionRegistry.categories) { category in
                NavigationLink(value: SiriToolsDestination.category(category)) {
                    HStack {
                        Label { Text(category.title) } icon: { Image(systemName: category.symbol) }
                        Spacer()
                        Text(SiriActionRegistry.actions(in: category).count.formatted())
                            .foregroundStyle(AppTheme.subtle)
                            .monospacedDigit()
                    }
                    .accessibilityElement(children: .combine)
                }
            }
        }
    }

    private var compatibilitySection: some View {
        Section {
            LabeledContent("This device", value: "\(overview.deviceModel), iOS \(overview.systemVersion)")
            if overview.supportsModernIntents {
                Label("Conversational Siri tools and Apple's audio schemas are supported on this iOS version.", systemImage: "checkmark.circle")
                    .font(.subheadline)
                    .foregroundStyle(AppTheme.subtle)
            } else {
                Label("Most actions need iOS 27 or later. On this iOS version Listenify offers its original playback, search and shortcut actions.", systemImage: "info.circle")
                    .font(.subheadline)
                    .foregroundStyle(AppTheme.subtle)
            }
            NavigationLink(value: SettingsDestination.systemControls) {
                Label("System Controls", systemImage: "switch.2")
            }
        } header: {
            Text("Compatibility")
        } footer: {
            Text("Listenify can't see whether Siri or Apple Intelligence is turned on, or what you say to Siri. Check Settings › Apple Intelligence & Siri. Which requests Siri routes to an app is decided by iOS.")
        }
    }

    private var diagnosticsSection: some View {
        Section {
            NavigationLink(value: SiriToolsDestination.diagnostics) {
                HStack {
                    Label("Recent Activity", systemImage: "list.bullet.clipboard")
                    Spacer()
                    Text(SiriDiagnosticsManager.shared.records.count.formatted())
                        .foregroundStyle(AppTheme.subtle)
                        .monospacedDigit()
                }
            }
            let issues = SiriActionRegistry.validate()
            if !issues.isEmpty {
                ForEach(issues) { issue in
                    Label("\(issue.action): \(issue.detail)", systemImage: "exclamationmark.triangle")
                        .font(.footnote)
                        .foregroundStyle(.orange)
                }
            }
        } header: {
            Text("Diagnostics")
        }
    }

    @ViewBuilder
    private var resultsSection: some View {
        let matches = results
        if matches.isEmpty {
            ContentUnavailableView.search(text: searchText)
        } else {
            Section {
                ForEach(matches) { SiriActionRow(action: $0, showsCategory: true) }
            } header: {
                Text("\(matches.count) actions")
            }
        }
    }
}

struct SiriCategoryView: View {
    let category: SiriActionCategory

    var body: some View {
        List {
            Section {
                ForEach(SiriActionRegistry.actions(in: category)) { SiriActionRow(action: $0, showsCategory: false) }
            } footer: {
                Text("Tap an action for example phrases, what it needs and where it works.")
            }
        }
        .navigationTitle(Text(category.title))
        .navigationBarTitleDisplayMode(.inline)
    }
}

struct SiriActionRow: View {
    let action: SiriActionDescriptor
    let showsCategory: Bool

    var body: some View {
        let available = SiriCapabilityManager.isAvailable(action)
        NavigationLink(value: SiriToolsDestination.action(id: action.id)) {
            Label {
                VStack(alignment: .leading, spacing: 3) {
                    Text(action.title)
                        .foregroundStyle(AppTheme.primaryText)
                    Text(action.summary)
                        .font(.footnote)
                        .foregroundStyle(AppTheme.subtle)
                        .lineLimit(2)
                    if !available {
                        Text(unavailableReason)
                            .font(.caption)
                            .foregroundStyle(.orange)
                    } else if showsCategory {
                        Text(action.category.title)
                            .font(.caption)
                            .foregroundStyle(AppTheme.subtle)
                    }
                }
            } icon: {
                if action.symbol == "apple.intelligence" {
                    IntelligenceSymbol(size: 18)
                        .opacity(available ? 1 : 0.45)
                } else {
                    Image(systemName: action.symbol)
                        .foregroundStyle(available ? AppTheme.accent : AppTheme.subtle)
                }
            }
            .padding(.vertical, 2)
        }
    }

    private var unavailableReason: LocalizedStringKey {
        if !SiriCapabilityManager.isIntegrationEnabled { return "Siri integration is off" }
        if !action.isAvailableOnThisOS { return "Requires iOS \(action.minimumOS)" }
        if let feature = SiriCapabilityManager.missingFeatures(for: action).first {
            return "\(String(localized: feature.name)) isn't available"
        }
        return "Unavailable"
    }
}

struct SiriDiagnosticsView: View {
    private var diagnostics: SiriDiagnosticsManager { SiriDiagnosticsManager.shared }

    var body: some View {
        List {
            let summaries = diagnostics.summaries
            if summaries.isEmpty {
                ContentUnavailableView("No Activity Yet", systemImage: "list.bullet.clipboard", description: Text("Actions run by Siri, Shortcuts or Spotlight appear here."))
            } else {
                Section {
                    ForEach(summaries) { summary in
                        VStack(alignment: .leading, spacing: 3) {
                            Text(title(for: summary.action))
                                .foregroundStyle(AppTheme.primaryText)
                            Text("\(summary.runs) runs · \(summary.failures) failed · \(summary.averageMs) ms average")
                                .font(.footnote)
                                .foregroundStyle(AppTheme.subtle)
                                .monospacedDigit()
                            Text("Last: \(outcomeTitle(summary.lastOutcome)), \(summary.lastRun.formatted(.relative(presentation: .named)))")
                                .font(.caption)
                                .foregroundStyle(AppTheme.subtle)
                        }
                        .accessibilityElement(children: .combine)
                    }
                } footer: {
                    Text("Listenify records which action ran, whether it worked and how long it took. It never records what you said, the songs or playlists involved, or anything from Siri.")
                }
                Section {
                    Button("Clear Activity", role: .destructive) { diagnostics.clear() }
                }
            }
        }
        .navigationTitle("Recent Activity")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func title(for action: String) -> String {
        let id = action.components(separatedBy: ".").first ?? action
        return SiriActionRegistry.byID[id].map { String(localized: $0.title) } ?? id
    }

    private func outcomeTitle(_ outcome: SiriDiagnosticsManager.Outcome) -> String {
        switch outcome {
        case .succeeded: String(localized: "succeeded")
        case .failed: String(localized: "couldn't finish")
        case .cancelled: String(localized: "cancelled")
        case .unavailable: String(localized: "feature unavailable")
        case .duplicate: String(localized: "already running")
        }
    }
}
