import SwiftUI

// MARK: - Adaptive styles
//
// Per-content bindings: "this song/artist/album/playlist always uses this
// style". Resolution happens in SKStyleResolver against the live context fed
// by SKStyleKitHost.

struct SKAdaptiveStylesView: View {
    private var manager: SKStyleManager { .shared }

    var body: some View {
        List {
            Section {
                Toggle("Adaptive Styles", isOn: Binding(
                    get: { manager.settings.adaptiveEnabled },
                    set: { v in manager.updateSettings { $0.adaptiveEnabled = v } }
                ))
                .tint(AppTheme.accent)
            } footer: {
                Text("When on, the style can change itself to fit what is playing and when — the rules below always win over the saved default.")
            }

            Section("Current Context") {
                contextRow("Song", value: manager.context.songTitle)
                contextRow("Artist", value: manager.context.artist)
                contextRow("Album", value: manager.context.album)
                contextRow("Output", value: manager.context.outputRoute)
                contextRow("Time", value: "\(manager.context.hourOfDay):00")
                contextRow("Appearance", value: manager.context.isDarkAppearance ? "Dark" : "Light")
                contextRow("Low Power", value: manager.context.lowPowerMode ? "On" : "Off")
            }

            Section("This Song") {
                if let songTitle = manager.context.songTitle {
                    bindRow(scope: .song, contentID: manager.context.songID ?? songTitle, label: songTitle)
                } else {
                    Text("Nothing is playing right now.")
                        .foregroundStyle(AppTheme.subtle)
                }
            }

            Section {
                if let artist = manager.context.artist {
                    bindRow(scope: .artist, contentID: artist, label: artist)
                }
                if let album = manager.context.album {
                    bindRow(scope: .album, contentID: album, label: album)
                }
            } header: {
                Text("This Artist & Album")
            }

            Section("All Bindings") {
                let bindings = manager.document.bindings.map.sorted { $0.key < $1.key }
                if bindings.isEmpty {
                    Text("No bindings yet — bind the current song, artist or album above.")
                        .foregroundStyle(AppTheme.subtle)
                } else {
                    ForEach(bindings, id: \.key) { key, profileID in
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(bindingLabel(key))
                                    .font(.subheadline)
                                Text(manager.profile(id: profileID)?.name ?? "Deleted Style")
                                    .font(.caption)
                                    .foregroundStyle(AppTheme.subtle)
                            }
                            Spacer()
                            Button {
                                removeBinding(key)
                            } label: {
                                Image(systemName: "xmark.circle")
                                    .foregroundStyle(AppTheme.subtle)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
        }
        .navigationTitle("Adaptive Styles")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func contextRow(_ title: String, value: String?) -> some View {
        HStack {
            Text(title)
            Spacer()
            Text(value ?? "—")
                .foregroundStyle(AppTheme.subtle)
                .lineLimit(1)
        }
    }

    private func bindRow(scope: SKBindingScope, contentID: String, label: String) -> some View {
        let key = SKStyleBindings.key(scope: scope, category: .lyrics, contentID: contentID)
        let bound = manager.document.bindings.map[key]
        return Menu {
            Button("No Binding") {
                manager.bind(scope: scope, category: .lyrics, contentID: contentID, profileID: nil)
            }
            Divider()
            ForEach(manager.profiles.filter { !$0.isArchived }) { profile in
                Button(profile.name) {
                    manager.bind(scope: scope, category: .lyrics, contentID: contentID, profileID: profile.id)
                }
            }
        } label: {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(label)
                        .lineLimit(1)
                    Text(scope.displayName)
                        .font(.caption2)
                        .foregroundStyle(AppTheme.subtle)
                }
                Spacer()
                Text(bound.flatMap { manager.profile(id: $0)?.name } ?? "No Binding")
                    .font(.caption)
                    .foregroundStyle(bound == nil ? AppTheme.subtle : AppTheme.accent)
            }
        }
    }

    private func bindingLabel(_ key: String) -> String {
        let parts = key.split(separator: ":")
        guard parts.count >= 3 else { return key }
        return String(parts.dropFirst(2).joined(separator: ":"))
    }

    private func removeBinding(_ key: String) {
        let parts = key.split(separator: ":").map(String.init)
        guard parts.count >= 3,
              let scope = SKBindingScope(rawValue: parts[0]),
              let category = SKStyleCategory(rawValue: parts[1]) else { return }
        manager.bind(scope: scope, category: category, contentID: parts.dropFirst(2).joined(separator: ":"), profileID: nil)
    }
}

// MARK: - Style automation

struct SKStyleAutomationView: View {
    private var manager: SKStyleManager { .shared }

    @State private var editingRule: SKAutomationRule?
    @State private var showNewRule = false

    var body: some View {
        List {
            Section {
                Toggle("Style Automation", isOn: Binding(
                    get: { manager.settings.automationEnabled },
                    set: { v in manager.updateSettings { $0.automationEnabled = v } }
                ))
                .tint(AppTheme.accent)

                if let rule = SKAdaptiveEngine.shared.activeRule {
                    HStack {
                        Label("Now Active", systemImage: "bolt.fill")
                            .foregroundStyle(AppTheme.accent)
                        Spacer()
                        Text(rule.name)
                            .foregroundStyle(AppTheme.subtle)
                    }
                }
                if manager.manualOverrideUntil != nil {
                    HStack {
                        Label("Manual Override", systemImage: "lock.fill")
                        Spacer()
                        Button("Release") {
                            manager.pinManualOverride(until: nil)
                        }
                        .font(.caption)
                    }
                }
            }

            if !SKAdaptiveEngine.shared.conflicts.isEmpty {
                Section("Conflicts") {
                    ForEach(SKAdaptiveEngine.shared.conflicts, id: \.self) { conflict in
                        Label(conflict, systemImage: "exclamationmark.triangle")
                            .font(.footnote)
                            .foregroundStyle(.orange)
                    }
                }
            }

            Section("Rules") {
                if manager.automationRules.isEmpty {
                    Text("No rules yet. A rule switches styles when its conditions match — for example “after 8 PM, use Midnight”.")
                        .foregroundStyle(AppTheme.subtle)
                }
                ForEach(manager.automationRules) { rule in
                    Button {
                        editingRule = rule
                    } label: {
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(rule.name)
                                    .foregroundStyle(AppTheme.primaryText)
                                Text(ruleSummary(rule))
                                    .font(.caption)
                                    .foregroundStyle(AppTheme.subtle)
                                    .lineLimit(1)
                            }
                            Spacer()
                            if !rule.enabled {
                                Text("Off")
                                    .font(.caption2)
                                    .foregroundStyle(AppTheme.subtle)
                            }
                            Image(systemName: "chevron.right")
                                .font(.caption2)
                                .foregroundStyle(AppTheme.subtle)
                        }
                    }
                    .swipeActions {
                        Button(role: .destructive) {
                            manager.deleteRule(id: rule.id)
                        } label: {
                            Label("Delete", systemImage: "trash")
                        }
                    }
                }

                Button {
                    showNewRule = true
                } label: {
                    Label("New Rule…", systemImage: "plus")
                }
            }
        }
        .navigationTitle("Style Automation")
        .navigationBarTitleDisplayMode(.inline)
        .sheet(item: $editingRule) { rule in
            SKAutomationRuleEditor(rule: rule)
        }
        .sheet(isPresented: $showNewRule) {
            SKAutomationRuleEditor(rule: SKAutomationRule(name: "New Rule"))
        }
    }

    private func ruleSummary(_ rule: SKAutomationRule) -> String {
        var parts: [String] = []
        if let target = rule.targetProfileID, let profile = manager.profile(id: target) {
            parts.append("→ \(profile.name)")
        }
        if let start = rule.scheduleStartHour, let end = rule.scheduleEndHour {
            parts.append("\(start):00–\(end):00")
        }
        for condition in rule.conditions {
            switch condition.kind {
            case .timeOfDay:
                parts.append("\(Int(condition.min)):00–\(Int(condition.max)):00")
            case .darkAppearance:
                parts.append(condition.flag ? "dark mode" : "light mode")
            case .lowPower:
                parts.append("low power")
            default:
                if !condition.value.isEmpty { parts.append("\(condition.kind.displayName): \(condition.value)") }
            }
        }
        return parts.isEmpty ? "No conditions — always applies" : parts.joined(separator: " · ")
    }
}

// MARK: - Rule editor

private struct SKAutomationRuleEditor: View {
    @State var rule: SKAutomationRule
    private var manager: SKStyleManager { .shared }
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                Section {
                    TextField("Name", text: $rule.name)
                    Toggle("Enabled", isOn: $rule.enabled)
                        .tint(AppTheme.accent)
                    Stepper("Priority: \(rule.priority)", value: $rule.priority, in: -10...10)
                }

                Section("Activates") {
                    Picker("Style", selection: Binding(
                        get: { rule.targetProfileID ?? "" },
                        set: { rule.targetProfileID = $0.isEmpty ? nil : $0 }
                    )) {
                        Text("None").tag("")
                        ForEach(manager.profiles.filter { !$0.isArchived }) { profile in
                            Text(profile.name).tag(profile.id)
                        }
                    }
                    Picker("Fallback Style", selection: Binding(
                        get: { rule.fallbackProfileID ?? "" },
                        set: { rule.fallbackProfileID = $0.isEmpty ? nil : $0 }
                    )) {
                        Text("None").tag("")
                        ForEach(manager.profiles.filter { !$0.isArchived }) { profile in
                            Text(profile.name).tag(profile.id)
                        }
                    }
                }

                Section("Conditions") {
                    Toggle("Require All Conditions", isOn: $rule.requireAllConditions)
                        .tint(AppTheme.accent)
                    ForEach(rule.conditions) { condition in
                        conditionEditor(condition)
                    }
                    .onDelete { rule.conditions.remove(atOffsets: $0) }
                    Menu {
                        ForEach(SKConditionKind.allCases) { kind in
                            Button(kind.displayName) {
                                rule.conditions.append(SKAdaptiveCondition(kind: kind))
                            }
                        }
                    } label: {
                        Label("Add Condition", systemImage: "plus")
                    }
                }

                Section("Schedule") {
                    Toggle("Scheduled Window", isOn: Binding(
                        get: { rule.scheduleStartHour != nil },
                        set: { on in
                            if on {
                                rule.scheduleStartHour = rule.scheduleStartHour ?? 20
                                rule.scheduleEndHour = rule.scheduleEndHour ?? 7
                            } else {
                                rule.scheduleStartHour = nil
                                rule.scheduleEndHour = nil
                            }
                        }
                    ))
                    .tint(AppTheme.accent)
                    if rule.scheduleStartHour != nil {
                        Stepper("From \(rule.scheduleStartHour ?? 20):00", value: Binding(
                            get: { rule.scheduleStartHour ?? 20 },
                            set: { rule.scheduleStartHour = $0 }
                        ), in: 0...23)
                        Stepper("Until \(rule.scheduleEndHour ?? 7):00", value: Binding(
                            get: { rule.scheduleEndHour ?? 7 },
                            set: { rule.scheduleEndHour = $0 }
                        ), in: 0...23)
                    }
                }

                Section("Limit To Categories") {
                    ForEach(SKStyleCategory.allCases) { category in
                        Toggle(category.displayName, isOn: Binding(
                            get: { rule.categories.isEmpty || rule.categories.contains(category) },
                            set: { on in
                                if rule.categories.isEmpty {
                                    rule.categories = SKStyleCategory.allCases.filter { $0 != category }
                                } else if on {
                                    if !rule.categories.contains(category) { rule.categories.append(category) }
                                } else {
                                    rule.categories.removeAll { $0 == category }
                                }
                                if Set(rule.categories) == Set(SKStyleCategory.allCases) {
                                    rule.categories = []
                                }
                            }
                        ))
                    }
                    .tint(AppTheme.accent)
                }

                Section("Preview") {
                    let matches = SKAdaptiveEngine.shared.previewMatches(
                        context: manager.context, rules: [rule]
                    )
                    if matches.isEmpty {
                        Label("Would not fire right now", systemImage: "circle")
                            .foregroundStyle(AppTheme.subtle)
                    } else {
                        Label("Would fire right now", systemImage: "checkmark.circle.fill")
                            .foregroundStyle(AppTheme.accent)
                    }
                }
            }
            .navigationTitle(rule.name.isEmpty ? "Rule" : rule.name)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        manager.saveRule(rule)
                        dismiss()
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func conditionEditor(_ condition: SKAdaptiveCondition) -> some View {
        let index = rule.conditions.firstIndex(where: { $0.id == condition.id })
        VStack(alignment: .leading, spacing: 6) {
            Text(condition.kind.displayName)
                .font(.subheadline.weight(.medium))
            switch condition.kind {
            case .timeOfDay:
                HStack {
                    Stepper("From \(Int(condition.min)):00", value: binding(for: index, \.min), in: 0...23)
                }
                Stepper("Until \(Int(condition.max)):00", value: binding(for: index, \.max), in: 0...23)
            case .darkAppearance, .orientation, .lowPower, .accessibility:
                Toggle(flagLabel(condition.kind), isOn: binding(for: index, \.flag))
                    .tint(AppTheme.accent)
            case .thermalPressure:
                Stepper("Thermal ≥ \(Int(condition.min))", value: binding(for: index, \.min), in: 0...3)
            default:
                TextField("Matches…", text: binding(for: index, \.value))
            }
        }
        .padding(.vertical, 2)
    }

    private func flagLabel(_ kind: SKConditionKind) -> String {
        switch kind {
        case .darkAppearance: return "Dark Appearance"
        case .orientation: return "Landscape"
        case .lowPower: return "Low Power Mode"
        case .accessibility: return "Reduced Motion / High Contrast"
        default: return kind.displayName
        }
    }

    private func binding<T>(for index: Int?, _ keyPath: WritableKeyPath<SKAdaptiveCondition, T>) -> Binding<T> {
        Binding(
            get: { index.map { rule.conditions[$0][keyPath: keyPath] }! },
            set: { value in
                if let index { rule.conditions[index][keyPath: keyPath] = value }
            }
        )
    }
}
