import OpenTuneCore
import SwiftUI

struct CleanMusicSettingsView: View {
    @ObservedObject private var engine = CleanMusicEngine.shared
    @State private var showingCacheClearConfirmation = false

    var body: some View {
        Form {
            Section {
                Toggle(isOn: Binding(
                    get: { engine.configuration.enabled },
                    set: { engine.setEnabled($0) }
                )) {
                    FeatureTitleLabel("Clean Music", systemImage: "waveform.badge.checkmark", flag: FeatureFlags.musicCleanMode)
                }
                .accessibilityHint("Filters supported inappropriate words from songs and lyrics")

                CleanMusicStatusView()
            } footer: {
                Text("Clean Music analyzes lyrics on this device, prepares a separate censored copy when needed, and never changes the original audio file. It cannot guarantee complete censorship of every recording.")
            }

            if engine.configuration.enabled {
                Section("Filtering") {
                    Picker(selection: Binding(
                        get: { engine.configuration.sensitivity },
                        set: { engine.setSensitivity($0) }
                    )) {
                        ForEach(CleanMusicSensitivity.allCases, id: \.self) { sensitivity in
                            Text(sensitivity.title).tag(sensitivity)
                        }
                    } label: {
                        Label("Filter Sensitivity", systemImage: "slider.horizontal.3")
                    }
                    Text(engine.configuration.sensitivity.detail)
                        .font(.caption)
                        .foregroundStyle(AppTheme.subtle)

                    Picker(selection: $engine.configuration.unsupportedBehavior) {
                        ForEach(CleanMusicUnsupportedBehavior.allCases, id: \.self) { behavior in
                            Text(behavior.title).tag(behavior)
                        }
                    } label: {
                        Label("Unsupported Song Behavior", systemImage: "exclamationmark.shield")
                    }
                } footer: {
                    Text("Clean Music always works the same way: it mutes only the filtered word, so every other word and the music stay untouched. Lyrics show each filtered word as dots.")
                }

                Section {
                    NavigationLink(value: CleanMusicSettingsDestination.categories) {
                        LabeledContent("Filter Categories", value: "\(engine.configuration.effectiveCategories.count)")
                    }
                    NavigationLink(value: CleanMusicSettingsDestination.blockedWords) {
                        LabeledContent("Custom Blocked Words", value: "\(engine.configuration.blockedRules.count)")
                    }
                    NavigationLink(value: CleanMusicSettingsDestination.allowedWords) {
                        LabeledContent("Allowed Words", value: "\(engine.configuration.allowedRules.count)")
                    }
                } footer: {
                    Text("Blocked words always win over allowed words. Allowed words only suppress automatic classification; they do not override a word you explicitly block.")
                }

                Section("Processing") {
                    Toggle("Automatically preprocess upcoming songs", isOn: $engine.configuration.automaticallyPreprocess)
                    Toggle("Analyze downloaded music", isOn: $engine.configuration.analyzeDownloads)
                    Toggle("Use Sing vocal separation when available", isOn: $engine.configuration.preferVocalOnly)
                    Toggle("Prefer verified clean releases", isOn: $engine.configuration.preferVerifiedClean)
                    Toggle("Enable multilingual filtering", isOn: $engine.configuration.multilingualFiltering)
                    Toggle("Filter translated lyrics", isOn: $engine.configuration.filterTranslatedLyrics)
                    Toggle("Filter negative expressions", isOn: $engine.configuration.filterNegativeExpressions)
                    Toggle("Filter DJ announcements", isOn: $engine.configuration.filterDJAnnouncements)
                    Toggle("Allow background preprocessing", isOn: $engine.configuration.allowBackgroundPreprocessing)
                    Toggle("Process only while charging", isOn: $engine.configuration.processOnlyWhileCharging)
                } footer: {
                    Text("Preprocessing uses Listenify's existing background work scheduler and reduces work under Low Power Mode, memory pressure and thermal pressure.")
                }

                Section {
                    NavigationLink(value: CleanMusicSettingsDestination.statistics) {
                        Label("Clean Music Statistics", systemImage: "chart.bar")
                    }
                    Button(role: .destructive) {
                        showingCacheClearConfirmation = true
                    } label: {
                        Label("Clear Clean Music Cache", systemImage: "trash")
                    }
                } header: {
                    Text("Storage")
                } footer: {
                    Text("Cached analyses, temporary stream copies and censored derivatives are kept until you clear them here. Original downloads and imported files are never modified.")
                }
            }
        }
        .navigationTitle("Clean Music")
        .navigationBarTitleDisplayMode(.inline)
        .confirmationDialog("Clear the Clean Music cache?", isPresented: $showingCacheClearConfirmation, titleVisibility: .visible) {
            Button("Clear Cache", role: .destructive) {
                Task { await engine.clearCache() }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Censored audio copies and analyses will be prepared again when needed.")
        }
    }
}

enum CleanMusicSettingsDestination: Hashable {
    case categories
    case blockedWords
    case allowedWords
    case statistics
}

struct CleanMusicSettingsDestinationView: View {
    let destination: CleanMusicSettingsDestination

    var body: some View {
        switch destination {
        case .categories: CleanMusicSensitivityView()
        case .blockedWords: CleanMusicCustomWordsView(kind: .blocked)
        case .allowedWords: CleanMusicCustomWordsView(kind: .allowed)
        case .statistics: CleanMusicStatisticsView()
        }
    }
}

struct CleanMusicSensitivityView: View {
    @ObservedObject private var engine = CleanMusicEngine.shared

    var body: some View {
        Form {
            Section {
                Picker("Sensitivity", selection: Binding(
                    get: { engine.configuration.sensitivity },
                    set: { engine.setSensitivity($0) }
                )) {
                    ForEach(CleanMusicSensitivity.allCases, id: \.self) { sensitivity in
                        Text(sensitivity.title).tag(sensitivity)
                    }
                }
                Text(engine.configuration.sensitivity.detail)
                    .foregroundStyle(AppTheme.subtle)
            }

            Section("Categories") {
                ForEach(CleanMusicCategory.allCases, id: \.self) { category in
                    Toggle(category.title, isOn: binding(for: category))
                }
            } footer: {
                Text("Choose Custom sensitivity to control every category independently. Categories included in the selected preset stay on so the preset keeps its meaning.")
            }
        }
        .navigationTitle("Filter Categories")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func binding(for category: CleanMusicCategory) -> Binding<Bool> {
        Binding(
            get: { engine.configuration.effectiveCategories.contains(category) },
            set: { enabled in
                if engine.configuration.sensitivity != .custom {
                    let presetCategories = engine.configuration.sensitivity.defaultCategories
                    engine.configuration.sensitivity = .custom
                    engine.configuration.customCategories = presetCategories
                }
                if enabled {
                    engine.configuration.customCategories.insert(category)
                } else {
                    engine.configuration.customCategories.remove(category)
                }
            }
        )
    }
}

struct CleanMusicCustomWordsView: View {
    enum Kind {
        case blocked
        case allowed
    }

    @ObservedObject private var engine = CleanMusicEngine.shared
    let kind: Kind
    @State private var search = ""
    @State private var editorRule: CleanMusicCustomRule?
    @State private var showingEditor = false

    private var rules: [CleanMusicCustomRule] {
        let source = kind == .blocked ? engine.configuration.blockedRules : engine.configuration.allowedRules
        let query = search.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return source }
        return source.filter { $0.text.localizedCaseInsensitiveContains(query) }
    }

    var body: some View {
        Form {
            Section {
                HStack {
                    Image(systemName: "magnifyingglass")
                        .foregroundStyle(AppTheme.subtle)
                    TextField("Search words or phrases", text: $search)
                }
            }

            Section {
                if rules.isEmpty {
                    ContentUnavailableView(
                        kind == .blocked ? "No Blocked Words" : "No Allowed Words",
                        systemImage: kind == .blocked ? "hand.raised" : "checkmark.shield",
                        description: Text(kind == .blocked
                            ? "Add words or complete phrases Clean Music should always filter."
                            : "Add exceptions that automatic classification should not filter.")
                    )
                } else {
                    ForEach(rules) { rule in
                        Button {
                            editorRule = rule
                            showingEditor = true
                        } label: {
                            VStack(alignment: .leading, spacing: 4) {
                                Text(rule.text)
                                    .foregroundStyle(AppTheme.primaryText)
                                Text(ruleSummary(rule))
                                    .font(.caption)
                                    .foregroundStyle(AppTheme.subtle)
                            }
                        }
                        .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                            Button(role: .destructive) { delete(rule) } label: {
                                Label("Delete", systemImage: "trash")
                            }
                        }
                    }
                }
            }

            Section {
                Button {
                    editorRule = nil
                    showingEditor = true
                } label: {
                    Label(kind == .blocked ? "Add Blocked Word or Phrase" : "Add Allowed Word or Phrase", systemImage: "plus")
                }
                if !(kind == .blocked ? engine.configuration.blockedRules : engine.configuration.allowedRules).isEmpty {
                    Button("Reset \(kind == .blocked ? "Blocked" : "Allowed") Rules", role: .destructive) {
                        if kind == .blocked {
                            engine.configuration.blockedRules = []
                        } else {
                            engine.configuration.allowedRules = []
                        }
                    }
                }
            } footer: {
                Text(kind == .blocked
                    ? "Blocked rules always take precedence over automatic classification and allowed-word exceptions."
                    : "Allowed rules suppress automatic classification only. They never undo an explicitly blocked word.")
            }
        }
        .navigationTitle(kind == .blocked ? "Blocked Words" : "Allowed Words")
        .navigationBarTitleDisplayMode(.inline)
        .sheet(isPresented: $showingEditor) {
            CleanMusicWordRuleEditor(rule: editorRule) { rule in
                save(rule)
            }
        }
    }

    private func ruleSummary(_ rule: CleanMusicCustomRule) -> String {
        [
            rule.caseSensitive ? "case sensitive" : "case insensitive",
            rule.exactWords ? "exact words" : "partial words",
            rule.phraseMatching ? "phrases" : "single words",
        ].joined(separator: " · ")
    }

    private func save(_ rule: CleanMusicCustomRule) {
        if kind == .blocked {
            if let index = engine.configuration.blockedRules.firstIndex(where: { $0.id == rule.id }) {
                engine.configuration.blockedRules[index] = rule
            } else {
                engine.configuration.blockedRules.append(rule)
            }
        } else {
            if let index = engine.configuration.allowedRules.firstIndex(where: { $0.id == rule.id }) {
                engine.configuration.allowedRules[index] = rule
            } else {
                engine.configuration.allowedRules.append(rule)
            }
        }
    }

    private func delete(_ rule: CleanMusicCustomRule) {
        if kind == .blocked {
            engine.configuration.blockedRules.removeAll { $0.id == rule.id }
        } else {
            engine.configuration.allowedRules.removeAll { $0.id == rule.id }
        }
    }
}

struct CleanMusicWordRuleEditor: View {
    @Environment(\.dismiss) private var dismiss
    @State private var text: String
    @State private var caseSensitive: Bool
    @State private var exactWords: Bool
    @State private var phraseMatching: Bool
    private let existingID: UUID?
    private let createdAt: Date
    private let onSave: (CleanMusicCustomRule) -> Void

    init(rule: CleanMusicCustomRule?, onSave: @escaping (CleanMusicCustomRule) -> Void) {
        _text = State(initialValue: rule?.text ?? "")
        _caseSensitive = State(initialValue: rule?.caseSensitive ?? false)
        _exactWords = State(initialValue: rule?.exactWords ?? true)
        _phraseMatching = State(initialValue: rule?.phraseMatching ?? true)
        existingID = rule?.id
        createdAt = rule?.createdAt ?? Date()
        self.onSave = onSave
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("Word or phrase") {
                    TextField("Enter text", text: $text, axis: .vertical)
                        .lineLimit(1...3)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                }
                Section("Matching") {
                    Toggle("Case sensitive", isOn: $caseSensitive)
                    Toggle("Exact word matching", isOn: $exactWords)
                    Toggle("Phrase matching", isOn: $phraseMatching)
                }
            }
            .navigationTitle(existingID == nil ? "Add Rule" : "Edit Rule")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
                        guard !trimmed.isEmpty else { return }
                        onSave(CleanMusicCustomRule(
                            id: existingID ?? UUID(),
                            text: trimmed,
                            caseSensitive: caseSensitive,
                            exactWords: exactWords,
                            phraseMatching: phraseMatching,
                            createdAt: createdAt
                        ))
                        dismiss()
                    }
                    .disabled(text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
        }
        .presentationDetents([.medium, .large])
    }
}

struct CleanMusicStatisticsView: View {
    @ObservedObject private var engine = CleanMusicEngine.shared
    @State private var catalog = CMCatalogEngine.shared.catalogSummary

    var body: some View {
        Form {
            Section("Catalog") {
                LabeledContent("Validated entries", value: catalog.totalEntries.formatted())
                if catalog.compiledLoaded {
                    LabeledContent("Compiled entries", value: catalog.compiledEntries.formatted())
                    LabeledContent("User & runtime entries", value: catalog.runtimeEntries.formatted())
                }
                LabeledContent("Languages", value: "\(catalog.languageCount)")
                LabeledContent("Index footprint", value: ByteCountFormatter.string(fromByteCount: Int64(catalog.indexBytes), countStyle: .memory))
                LabeledContent("Index load time", value: String(format: "%.0f ms", catalog.loadMilliseconds))
            }
            Section("Usage") {
                LabeledContent("Songs processed", value: "\(engine.statistics.songsProcessed)")
                LabeledContent("Songs played with Clean Music", value: "\(engine.statistics.songsPlayedEnabled)")
                LabeledContent("Verified clean versions played", value: "\(engine.statistics.verifiedCleanPlayed)")
                LabeledContent("Detected segments", value: "\(engine.statistics.detectedSegments)")
                LabeledContent("Censored segments", value: "\(engine.statistics.censoredSegments)")
                LabeledContent("Filtered listening", value: formatDuration(engine.statistics.filteredSeconds))
                LabeledContent("Processing failures", value: "\(engine.statistics.processingFailures)")
                LabeledContent("Unsupported tracks", value: "\(engine.statistics.unsupportedTracks)")
                LabeledContent("Cache hits", value: "\(engine.statistics.cacheHits)")
                LabeledContent("Cache misses", value: "\(engine.statistics.cacheMisses)")
            }
            if !engine.statistics.methodCounts.isEmpty {
                Section("Censorship Methods") {
                    ForEach(engine.statistics.methodCounts.sorted(by: { $0.key.rawValue < $1.key.rawValue }), id: \.key) { method, count in
                        LabeledContent(method.title, value: "\(count)")
                    }
                }
            }
            if !engine.statistics.categoryCounts.isEmpty {
                Section("Filtered Categories") {
                    ForEach(engine.statistics.categoryCounts.sorted(by: { $0.value > $1.value }), id: \.key) { category, count in
                        LabeledContent(category.title, value: "\(count)")
                    }
                }
            }
            Section {
                Button("Reset Statistics", role: .destructive) {
                    Task { await engine.resetStatistics() }
                }
            } footer: {
                Text("Statistics are counted only from actual processing and playback events on this device. Raw inappropriate phrases are not stored here.")
            }
        }
        .navigationTitle("Clean Music Statistics")
        .navigationBarTitleDisplayMode(.inline)
        .task {
            await engine.refreshStatistics()
            let configuration = engine.configuration
            await Task.detached(priority: .utility) {
                _ = CMCatalogEngine.shared.prepare(configuration: configuration)
            }.value
            catalog = CMCatalogEngine.shared.catalogSummary
        }
    }

    private func formatDuration(_ seconds: Double) -> String {
        let total = Int(seconds.rounded())
        if total >= 3600 { return String(format: "%d h %d min", total / 3600, total % 3600 / 60) }
        if total >= 60 { return String(format: "%d min %d s", total / 60, total % 60) }
        return String(format: "%d s", total)
    }
}

struct CleanMusicStatusView: View {
    @ObservedObject private var engine = CleanMusicEngine.shared

    var body: some View {
        LabeledContent {
            HStack(spacing: 6) {
                if isPreparing {
                    CleanMusicPreparingSpinner(tint: color, size: 13)
                }
                Text(statusText)
                    .foregroundStyle(color)
            }
        } label: {
            Label("Status", systemImage: symbol)
        }
        .accessibilityLabel("Clean Music status")
        .accessibilityValue(statusText)
    }

    private var isPreparing: Bool {
        engine.libraryPreparation.isRunning || engine.state.isPreparing
    }

    private var statusText: String {
        if engine.libraryPreparation.isRunning {
            return String(localized: "Preparing Clean Music… \(engine.libraryPreparation.completed) of \(engine.libraryPreparation.total)")
        }
        return engine.state.badgeTitle ?? (engine.configuration.enabled ? String(localized: "Ready") : String(localized: "Off"))
    }

    private var symbol: String {
        if engine.libraryPreparation.isRunning { return "waveform.badge.magnifyingglass" }
        switch engine.state {
        case .active, .ready: return "checkmark.shield.fill"
        case .analyzing, .aligning, .preparing: return "waveform.badge.magnifyingglass"
        case .unsupported: return "exclamationmark.shield"
        case .failed: return "xmark.shield"
        case .disabled, .idle: return "shield"
        }
    }

    private var color: Color {
        if engine.libraryPreparation.isRunning { return .orange }
        switch engine.state {
        case .active, .ready: return .green
        case .analyzing, .aligning, .preparing: return .orange
        case .unsupported, .failed: return .red
        case .disabled, .idle: return AppTheme.subtle
        }
    }
}

/// The small moving waveform that shows work is going on. It stops for Reduce Motion and when
/// the performance policy stops decorative animation.
struct CleanMusicPreparingSpinner: View {
    var tint: Color
    var size: CGFloat = 12

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.renderingPolicy) private var renderingPolicy

    private var animates: Bool { !reduceMotion && renderingPolicy.animatesDecorations }

    var body: some View {
        Image(systemName: "waveform")
            .font(.system(size: size, weight: .semibold))
            .foregroundStyle(tint)
            .symbolEffect(.variableColor.iterative, options: .repeating, isActive: animates)
            .accessibilityHidden(true)
    }
}

/// The state shown in place of a loading spinner while Clean Music finishes a song.
struct CleanMusicPreparingLabel: View {
    var tint: Color

    var body: some View {
        HStack(spacing: 6) {
            CleanMusicPreparingSpinner(tint: tint, size: 11)
            Text("Preparing Clean Music…")
                .font(.caption.weight(.semibold))
                .foregroundStyle(tint)
        }
        .frame(maxWidth: .infinity, minHeight: 18)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Preparing Clean Music")
    }
}

struct CleanMusicBadge: View {
    @ObservedObject private var engine = CleanMusicEngine.shared

    var body: some View {
        if let title = engine.state.badgeTitle, engine.configuration.enabled {
            Label(title, systemImage: symbol)
                .font(.caption2.weight(.semibold))
                .foregroundStyle(foreground)
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .liquidGlass(in: Capsule(), tint: foreground.opacity(0.16))
                .accessibilityElement(children: .combine)
                .accessibilityLabel(title)
        }
    }

    private var symbol: String {
        switch engine.state {
        case .active, .ready: return "checkmark.shield.fill"
        case .analyzing, .aligning, .preparing: return "waveform"
        default: return "exclamationmark.shield"
        }
    }


    private var foreground: Color {
        switch engine.state {
        case .active, .ready: return .green
        case .analyzing, .aligning, .preparing: return .orange
        default: return .red
        }
    }
}
