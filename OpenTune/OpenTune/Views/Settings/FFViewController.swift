import SwiftUI
import UIKit

// MARK: - Feature flag management controller
//
// Internal feature flag inspector. Decodes FeatureFlagsList.plist dynamically —
// new flags added server-side appear without UI changes — and renders the
// layered configuration (bundled → server → local override → effective).
// Local overrides persist under Application Support/OpenTune and are applied
// by FeatureFlagsRuntime; "Reset to Server" refetches and revalidates the
// remote registry before clearing overrides.

struct FFViewController: View {
    enum Grouping: String, CaseIterable, Identifiable {
        case subsystem = "Subsystem"
        case phase = "Phase"
        case flat = "All"
        var id: String { rawValue }
    }

    enum RawSource: String, CaseIterable, Identifiable {
        case bundled = "Bundled"
        case server = "Server"
        var id: String { rawValue }
    }

    @State private var searchText = ""
    @State private var grouping: Grouping = .subsystem
    @State private var showOnlyModified = false
    @State private var rawSource: RawSource?
    @State private var resetting = false
    @State private var resetResult: Bool?
    @State private var copiedKey: String?

    private var inspections: [FeatureFlagInspection] { FeatureFlags.inspections }

    private var filtered: [FeatureFlagInspection] {
        var list = inspections
        if showOnlyModified {
            list = list.filter(\.isLocallyOverridden)
        }
        let query = searchText.trimmingCharacters(in: .whitespaces)
        if !query.isEmpty {
            list = list.filter {
                $0.identifier.localizedCaseInsensitiveContains(query)
                    || Self.displayName(for: $0.identifier).localizedCaseInsensitiveContains(query)
            }
        }
        return list
    }

    private var grouped: [(title: String, flags: [FeatureFlagInspection])] {
        let list = filtered
        switch grouping {
        case .flat:
            return [("All Flags", list)]
        case .phase:
            return FeatureDevelopmentPhase.allCases.compactMap { phase in
                let flags = list.filter { $0.developmentPhase == phase }
                return flags.isEmpty ? nil : (phase.rawValue, flags)
            }
        case .subsystem:
            let families = Dictionary(grouping: list) { Self.subsystem(for: $0.identifier) }
            return families.keys.sorted().map { ($0, families[$0]!.sorted { $0.identifier < $1.identifier }) }
        }
    }

    /// Non-flag top-level keys from the effective plist (non-`isEnabled` keys
    /// are still decoded so nothing in the file is invisible).
    private var extraEntries: [(key: String, value: FFPlistValue)] {
        guard let data = FeatureFlags.serverPlistData ?? FeatureFlags.bundledPlistData,
              let object = try? PropertyListSerialization.propertyList(from: data, format: nil),
              let dict = object as? [String: Any] else { return [] }
        return dict.compactMap { key, value in
            key.hasSuffix(FeatureFlags.identifierSuffix) ? nil : (key, FFPlistValue(value))
        }.sorted { $0.key < $1.key }
    }

    var body: some View {
        List {
            summarySection

            if showOnlyModified && filtered.isEmpty {
                Section {
                    Text("No local overrides.")
                        .foregroundStyle(.secondary)
                }
            }

            ForEach(grouped, id: \.title) { section in
                Section(section.title) {
                    ForEach(section.flags, id: \.identifier) { inspection in
                        NavigationLink(value: inspection.identifier) {
                            flagRow(inspection)
                        }
                    }
                }
            }

            if !extraEntries.isEmpty {
                Section("Other Configuration") {
                    ForEach(extraEntries, id: \.key) { entry in
                        FFEditablePlistRow(keyPath: entry.key, leafKey: entry.key)
                    }
                }
            }
        }
        .searchable(text: $searchText, prompt: "Search flags")
        .navigationTitle("Feature Flags")
        .navigationBarTitleDisplayMode(.inline)
        .navigationDestination(for: String.self) { identifier in
            FFFlagDetailView(identifier: identifier)
        }
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Picker("Group By", selection: $grouping) {
                        ForEach(Grouping.allCases) { option in
                            Text(option.rawValue).tag(option)
                        }
                    }
                    Toggle("Locally Modified Only", isOn: $showOnlyModified)
                    Divider()
                    Menu("Raw Property List") {
                        ForEach(RawSource.allCases) { source in
                            Button(source.rawValue) { rawSource = source }
                        }
                    }
                    Button {
                        resetFeatureFlags()
                    } label: {
                        Label("Reset to Server", systemImage: "arrow.triangle.2.circlepath")
                    }
                    .disabled(resetting)
                } label: {
                    if resetting {
                        ProgressView()
                    } else {
                        Image(systemName: "ellipsis.circle")
                    }
                }
            }
        }
        .sheet(item: $rawSource) { source in
            NavigationStack {
                FFRawPlistView(source: source)
                    .navigationTitle("\(source.rawValue) Plist")
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement: .topBarTrailing) {
                            Button("Done") { rawSource = nil }
                        }
                    }
            }
        }
        .alert("Reset to Server", isPresented: Binding(
            get: { resetResult != nil },
            set: { if !$0 { resetResult = nil } }
        )) {
            Button("OK") { resetResult = nil }
        } message: {
            if resetResult == true {
                Text("Server configuration installed and local overrides cleared.")
            } else {
                Text("Could not retrieve a valid server configuration. Existing configuration and overrides were preserved.")
            }
        }
    }

    private var summarySection: some View {
        Section {
            if let lastSync = FeatureFlags.lastSuccessfulSync {
                LabeledContent("Last Server Sync") {
                    Text(lastSync, format: .dateTime.hour().minute().second().day().month())
                        .foregroundStyle(.secondary)
                }
            } else {
                LabeledContent("Last Server Sync") {
                    Text("Never — using bundled defaults")
                        .foregroundStyle(.secondary)
                }
            }
            let overrideCount = FeatureFlags.localOverrides.count
            if overrideCount > 0 {
                LabeledContent("Local Overrides") {
                    Text("\(overrideCount)")
                        .foregroundStyle(.orange)
                }
            }
        }
    }

    private func flagRow(_ inspection: FeatureFlagInspection) -> some View {
        HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(Self.displayName(for: inspection.identifier))
                        .font(.body)
                    PhaseFeatureStateBadge(inspection.identifier)
                }
                HStack(spacing: 6) {
                    if inspection.isLocallyOverridden {
                        Text("Modified")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(.orange, in: Capsule())
                    }
                    Text(inspection.appliesAtRuntime ? "Applies immediately" : "Applies on next launch")
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                }
            }
            Spacer()
            Toggle("", isOn: Binding(
                get: { inspection.effectiveIsEnabled },
                set: { newValue in
                    // Writing the server value back is equivalent to clearing
                    // the override — keeps the override layer minimal.
                    if newValue == inspection.serverIsEnabled ?? inspection.bundledIsEnabled {
                        FeatureFlags.setLocalOverride(nil, for: inspection.identifier)
                    } else {
                        FeatureFlags.setLocalOverride(newValue, for: inspection.identifier)
                    }
                }
            ))
            .labelsHidden()
        }
    }

    private func resetFeatureFlags() {
        resetting = true
        Task {
            let ok = await FeatureFlags.resetToServer()
            resetting = false
            resetResult = ok
        }
    }

    static func displayName(for identifier: String) -> String {
        var name = identifier
        if let range = name.range(of: "com.Listenify.") {
            name.removeSubrange(range)
        }
        if name.hasSuffix(".isEnabled") {
            name.removeLast(".isEnabled".count)
        }
        // Split camel case: "SocialMusicDrop" → "Social Music Drop".
        var result = ""
        for (index, character) in name.enumerated() {
            if character.isUppercase, index > 0 {
                result.append(" ")
            }
            result.append(character)
        }
        return result
    }

    /// Coarse subsystem family derived from the feature name's leading token —
    /// Social*, Cloud*, DJ*, OpenShare*, Mac*, Music* get their own groups.
    static func subsystem(for identifier: String) -> String {
        let name = displayName(for: identifier)
        let families = ["Social", "Cloud", "DJ", "Open Share", "Mac", "Music", "Playback"]
        for family in families where name.hasPrefix(family) {
            return family
        }
        return "Core"
    }
}

// MARK: - Generic property list value
//
// Type-preserving decode of arbitrary plist content. `Any` bridged values map
// onto these cases; unknown bridged types degrade to a string description
// rather than crashing.

indirect enum FFPlistValue {
    case bool(Bool)
    case int(Int64)
    case double(Double)
    case string(String)
    case date(Date)
    case data(Data)
    case array([FFPlistValue])
    case dictionary([(key: String, value: FFPlistValue)])
    case unknown(String)

    init(_ value: Any) {
        switch value {
        case let number as NSNumber:
            // NSNumber first: `as? Bool` would swallow plain integers, and
            // CFBoolean identifies real booleans reliably.
            if CFGetTypeID(number) == CFBooleanGetTypeID() {
                self = .bool(number.boolValue)
            } else if let int = Int64(exactly: number) {
                self = .int(int)
            } else {
                self = .double(number.doubleValue)
            }
        case let string as String:
            self = .string(string)
        case let date as Date:
            self = .date(date)
        case let data as Data:
            self = .data(data)
        case let array as [Any]:
            self = .array(array.map(FFPlistValue.init))
        case let dictionary as [String: Any]:
            self = .dictionary(
                dictionary.keys.sorted().map { ($0, FFPlistValue(dictionary[$0]!)) }
            )
        default:
            self = .unknown(String(describing: value))
        }
    }

    var shortDescription: String {
        switch self {
        case .bool(let value): return value ? "true" : "false"
        case .int(let value): return String(value)
        case .double(let value): return String(value)
        case .string(let value): return value
        case .date(let value): return value.formatted(date: .abbreviated, time: .shortened)
        case .data(let value): return "\(value.count) bytes"
        case .array(let values): return "\(values.count) items"
        case .dictionary(let entries): return "\(entries.count) keys"
        case .unknown(let text): return text
        }
    }

    var copyableString: String {
        switch self {
        case .array, .dictionary:
            // Serialize back to XML plist text for faithful copies.
            if let any = anyValue,
               let data = try? PropertyListSerialization.data(fromPropertyList: any, format: .xml, options: 0),
               let text = String(data: data, encoding: .utf8) {
                return text
            }
            return shortDescription
        case .data(let data):
            return data.base64EncodedString()
        default:
            return shortDescription
        }
    }

    var anyValue: Any? {
        switch self {
        case .bool(let value): return value
        case .int(let value): return value
        case .double(let value): return value
        case .string(let value): return value
        case .date(let value): return value
        case .data(let value): return value
        case .array(let values): return values.compactMap(\.anyValue)
        case .dictionary(let entries):
            var dict: [String: Any] = [:]
            for (key, value) in entries { dict[key] = value.anyValue }
            return dict
        case .unknown: return nil
        }
    }

    var typeName: String {
        switch self {
        case .bool: return "Boolean"
        case .int: return "Integer"
        case .double: return "Number"
        case .string: return "String"
        case .date: return "Date"
        case .data: return "Data"
        case .array: return "Array"
        case .dictionary: return "Dictionary"
        case .unknown: return "Unknown"
        }
    }

    var systemImage: String {
        switch self {
        case .bool: return "switch.2"
        case .int, .double: return "number"
        case .string: return "textformat.abc"
        case .date: return "calendar"
        case .data: return "doc.zipper"
        case .array: return "list.bullet"
        case .dictionary: return "list.bullet.indent"
        case .unknown: return "questionmark"
        }
    }
}

/// Renders one plist value; dictionaries and arrays expand recursively.
struct FFPlistValueRow: View {
    let keyPath: String
    let value: FFPlistValue

    var body: some View {
        switch value {
        case .dictionary(let entries):
            DisclosureGroup {
                ForEach(entries, id: \.key) { entry in
                    FFPlistValueRow(keyPath: "\(keyPath).\(entry.key)", value: entry.value)
                }
            } label: {
                rowLabel
            }
        case .array(let values):
            DisclosureGroup {
                ForEach(Array(values.enumerated()), id: \.offset) { index, item in
                    FFPlistValueRow(keyPath: "\(keyPath)[\(index)]", value: item)
                }
            } label: {
                rowLabel
            }
        default:
            rowLabel
        }
    }

    private var rowLabel: some View {
        LabeledContent {
            Text(value.shortDescription)
                .foregroundStyle(.secondary)
                .lineLimit(2)
        } label: {
            Label {
                Text(leafKey)
            } icon: {
                Image(systemName: value.systemImage)
                    .foregroundStyle(.secondary)
            }
        }
        .contextMenu {
            Button("Copy Key", systemImage: "doc.on.doc") {
                UIPasteboard.general.string = keyPath
            }
            Button("Copy Value", systemImage: "doc.on.doc") {
                UIPasteboard.general.string = value.copyableString
            }
        }
    }

    private var leafKey: String {
        keyPath.components(separatedBy: ".").last ?? keyPath
    }
}

// MARK: - Editable values
//
// Local overrides may cover any scalar plist leaf — flag fields and
// top-level entries alike. Scalars get a type-aware editor; arrays and
// dictionaries stay read-only (nested editing is out of scope).

private struct FFEditablePlistRow: View {
    let keyPath: String
    let leafKey: String

    @State private var editing = false

    private var value: FFPlistValue {
        FeatureFlags.effectiveValue(forKeyPath: keyPath).map(FFPlistValue.init) ?? .unknown("Missing")
    }

    private var isOverridden: Bool {
        FeatureFlags.localValueOverrides[keyPath] != nil
    }

    var body: some View {
        switch value {
        case .dictionary(let entries):
            DisclosureGroup {
                ForEach(entries, id: \.key) { entry in
                    FFEditablePlistRow(keyPath: "\(keyPath).\(entry.key)", leafKey: entry.key)
                }
            } label: {
                label
            }
        case .array(let values):
            DisclosureGroup {
                ForEach(Array(values.enumerated()), id: \.offset) { index, item in
                    FFPlistValueRow(keyPath: "\(keyPath)[\(index)]", value: item)
                }
            } label: {
                label
            }
        default:
            label
        }
    }

    private var label: some View {
        LabeledContent {
            HStack(spacing: 6) {
                if isOverridden {
                    Text("MOD")
                        .font(.caption2.weight(.bold))
                        .foregroundStyle(.orange)
                        .accessibilityLabel("Locally modified")
                }
                Text(value.shortDescription)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }
        } label: {
            Label {
                Text(leafKey)
            } icon: {
                Image(systemName: value.systemImage)
                    .foregroundStyle(.secondary)
            }
        }
        .contentShape(Rectangle())
        .onTapGesture {
            if isEditable { editing = true }
        }
        .contextMenu {
            Button("Copy Key", systemImage: "doc.on.doc") {
                UIPasteboard.general.string = keyPath
            }
            Button("Copy Value", systemImage: "doc.on.doc") {
                UIPasteboard.general.string = value.copyableString
            }
            if isEditable {
                Divider()
                Button("Edit Value", systemImage: "pencil") {
                    editing = true
                }
            }
            if isOverridden {
                Button("Restore Configured Value", systemImage: "arrow.counterclockwise") {
                    FeatureFlags.setLocalValueOverride(nil, forKeyPath: keyPath)
                }
            }
        }
        .sheet(isPresented: $editing) {
            NavigationStack {
                FFValueEditView(keyPath: keyPath)
            }
            .presentationDetents([.medium])
        }
    }

    private var isEditable: Bool {
        switch value {
        case .array, .dictionary, .unknown: return false
        default: return true
        }
    }
}

/// Type-aware editor for a single scalar plist value. Writes a local override
/// through FeatureFlags; "Restore" clears it back to the configured layer.
private struct FFValueEditView: View {
    let keyPath: String

    @Environment(\.dismiss) private var dismiss
    @State private var boolDraft = false
    @State private var textDraft = ""
    @State private var dateDraft = Date()
    @State private var validationError: String?

    private var value: FFPlistValue {
        FeatureFlags.effectiveValue(forKeyPath: keyPath).map(FFPlistValue.init) ?? .unknown("Missing")
    }

    private var isOverridden: Bool {
        FeatureFlags.localValueOverrides[keyPath] != nil
    }

    /// Well-known enumerations get pickers instead of free text.
    private var enumOptions: [String]? {
        switch leafKey {
        case "DevelopmentPhase": return FeatureDevelopmentPhase.allCases.map(\.rawValue)
        case "SupportedPlatform": return FeatureSupportedPlatform.allCases.map(\.rawValue)
        default: return nil
        }
    }

    private var leafKey: String {
        keyPath.components(separatedBy: ".").last ?? keyPath
    }

    var body: some View {
        List {
            Section {
                switch value {
                case .bool(let current):
                    Toggle(leafKey, isOn: Binding(
                        get: { boolDraft },
                        set: { boolDraft = $0 }
                    ))
                    .onAppear { boolDraft = current }

                case .date:
                    DatePicker(leafKey, selection: $dateDraft)
                        .onAppear {
                            if case .date(let current) = value { dateDraft = current }
                        }

                default:
                    if let options = enumOptions {
                        Picker(leafKey, selection: $textDraft) {
                            ForEach(options, id: \.self) { Text($0).tag($0) }
                        }
                    } else {
                        TextField(leafKey, text: $textDraft)
                            .keyboardType(keyboardType)
                    }
                }
            } header: {
                Text(leafKey)
            } footer: {
                VStack(alignment: .leading, spacing: 6) {
                    if let configured = FeatureFlags.configuredValue(forKeyPath: keyPath).map(FFPlistValue.init) {
                        Text("Configured value: \(configured.shortDescription)")
                    }
                    if isOverridden {
                        Text("Currently overridden locally.")
                            .foregroundStyle(.orange)
                    }
                    if case .data = value {
                        Text("Enter bytes as Base64.")
                            .font(.caption2)
                    }
                    if let validationError {
                        Text(validationError)
                            .foregroundStyle(.red)
                    }
                }
            }
        }
        .navigationTitle("Edit Value")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarLeading) {
                Button("Cancel") { dismiss() }
            }
            ToolbarItem(placement: .topBarTrailing) {
                HStack {
                    if isOverridden {
                        Button("Restore") {
                            FeatureFlags.setLocalValueOverride(nil, forKeyPath: keyPath)
                            dismiss()
                        }
                        .foregroundStyle(.red)
                    }
                    Button("Save") { save() }
                        .fontWeight(.semibold)
                }
            }
        }
        .onAppear {
            textDraft = draftText
        }
    }

    private var draftText: String {
        switch value {
        case .int(let v): return String(v)
        case .double(let v): return String(v)
        case .string(let v): return v
        case .data(let v): return v.base64EncodedString()
        default: return ""
        }
    }

    private var keyboardType: UIKeyboardType {
        switch value {
        case .int: return .numberPad
        case .double: return .decimalPad
        default: return .default
        }
    }

    private func save() {
        switch value {
        case .bool:
            FeatureFlags.setLocalValueOverride(boolDraft, forKeyPath: keyPath)
        case .int:
            guard let parsed = Int64(textDraft.trimmingCharacters(in: .whitespaces)) else {
                validationError = "Enter a whole number."
                return
            }
            FeatureFlags.setLocalValueOverride(parsed, forKeyPath: keyPath)
        case .double:
            guard let parsed = Double(textDraft.trimmingCharacters(in: .whitespaces)) else {
                validationError = "Enter a number."
                return
            }
            FeatureFlags.setLocalValueOverride(parsed, forKeyPath: keyPath)
        case .string:
            FeatureFlags.setLocalValueOverride(textDraft, forKeyPath: keyPath)
        case .date:
            FeatureFlags.setLocalValueOverride(dateDraft, forKeyPath: keyPath)
        case .data:
            guard let parsed = Data(base64Encoded: textDraft.trimmingCharacters(in: .whitespacesAndNewlines)) else {
                validationError = "Invalid Base64 data."
                return
            }
            FeatureFlags.setLocalValueOverride(parsed, forKeyPath: keyPath)
        default:
            break
        }
        dismiss()
    }
}

// MARK: - Flag detail
//
// Full key path, layered values (bundled / server / override / effective),
// phase + platform metadata, the raw plist dictionary for the flag, and
// per-flag reset.

private struct FFFlagDetailView: View {
    let identifier: String

    private var inspection: FeatureFlagInspection? {
        FeatureFlags.inspections.first { $0.identifier == identifier }
    }

    /// The flag's raw plist dictionary — nested values decode generically.
    private var rawEntries: [(key: String, value: FFPlistValue)] {
        guard let data = FeatureFlags.serverPlistData ?? FeatureFlags.bundledPlistData,
              let object = try? PropertyListSerialization.propertyList(from: data, format: nil),
              let dict = (object as? [String: Any])?[identifier] as? [String: Any] else { return [] }
        return dict.keys.sorted().map { ($0, FFPlistValue(dict[$0]!)) }
    }

    var body: some View {
        List {
            if let inspection {
                Section {
                    Toggle("Enabled", isOn: Binding(
                        get: { inspection.effectiveIsEnabled },
                        set: { newValue in
                            if newValue == inspection.serverIsEnabled ?? inspection.bundledIsEnabled {
                                FeatureFlags.setLocalOverride(nil, for: identifier)
                            } else {
                                FeatureFlags.setLocalOverride(newValue, for: identifier)
                            }
                        }
                    ))
                    if inspection.isLocallyOverridden {
                        Button("Restore Server Value", role: .destructive) {
                            FeatureFlags.setLocalOverride(nil, for: identifier)
                        }
                    }
                } footer: {
                    Text(inspection.appliesAtRuntime
                         ? "This feature reacts to flag changes immediately."
                         : "This feature reads its flag at launch — changes apply after restarting Listenify.")
                }

                Section("Values") {
                    LabeledContent("Effective") { boolLabel(inspection.effectiveIsEnabled) }
                    LabeledContent("Server") {
                        if let value = inspection.serverIsEnabled {
                            boolLabel(value)
                        } else {
                            Text("Not downloaded").foregroundStyle(.secondary)
                        }
                    }
                    LabeledContent("Bundled") {
                        if let value = inspection.bundledIsEnabled {
                            boolLabel(value)
                        } else {
                            Text("Not bundled").foregroundStyle(.secondary)
                        }
                    }
                    if inspection.isLocallyOverridden {
                        LabeledContent("Local Override") { boolLabel(inspection.effectiveIsEnabled) }
                    }
                }

                Section("Metadata") {
                    LabeledContent("Key") {
                        Text(identifier)
                            .font(.caption.monospaced())
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.trailing)
                    }
                    LabeledContent("Development Phase", value: inspection.developmentPhase.rawValue)
                    LabeledContent("Supported Platform", value: inspection.supportedPlatform.rawValue)
                }
                .textSelection(.enabled)

                if !rawEntries.isEmpty {
                    Section {
                        ForEach(rawEntries, id: \.key) { entry in
                            FFEditablePlistRow(keyPath: "\(identifier).\(entry.key)", leafKey: entry.key)
                        }
                    } header: {
                        Text("Raw Plist Entry")
                    } footer: {
                        Text("Field edits override the configured value locally. IsEnabled, DevelopmentPhase and SupportedPlatform take effect immediately; other fields are inspector-only.")
                    }
                }

                Section {
                    Button("Copy Key", systemImage: "doc.on.doc") {
                        UIPasteboard.general.string = identifier
                    }
                    Button("Copy Effective Value", systemImage: "doc.on.doc") {
                        UIPasteboard.general.string = inspection.effectiveIsEnabled ? "true" : "false"
                    }
                }
            } else {
                ContentUnavailableView("Unknown Flag", systemImage: "flag.slash",
                                       description: Text("This flag is no longer in the configuration."))
            }
        }
        .navigationTitle(FFViewController.displayName(for: identifier))
        .navigationBarTitleDisplayMode(.inline)
    }

    private func boolLabel(_ value: Bool) -> some View {
        Text(value ? "On" : "Off")
            .foregroundStyle(value ? Color.green : Color.secondary)
    }
}

// MARK: - Raw plist browser
//
// Decodes the bundled or last-downloaded server plist into the generic value
// tree — every entry, every nesting level, types preserved.

private struct FFRawPlistView: View {
    let source: FFViewController.RawSource

    private var entries: [(key: String, value: FFPlistValue)] {
        guard let data = source == .server ? FeatureFlags.serverPlistData : FeatureFlags.bundledPlistData,
              let object = try? PropertyListSerialization.propertyList(from: data, format: nil),
              let dict = object as? [String: Any] else { return [] }
        return dict.keys.sorted().map { ($0, FFPlistValue(dict[$0]!)) }
    }

    var body: some View {
        List {
            if entries.isEmpty {
                ContentUnavailableView("No Data",
                                       systemImage: "doc.questionmark",
                                       description: Text(source == .server
                                           ? "No server configuration has been downloaded yet."
                                           : "The bundled property list could not be decoded."))
            } else {
                ForEach(entries, id: \.key) { entry in
                    FFPlistValueRow(keyPath: entry.key, value: entry.value)
                }
            }
        }
    }
}
