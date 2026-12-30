import SwiftUI

struct PKFeatureFlagsView: View {
    @Environment(PKManagementModel.self) private var model
    @State private var reason = ""
    @State private var newFlag = ""
    @State private var newConfigKey = ""
    @State private var newConfigKind: AdminFlagConfigKind = .string

    var body: some View {
        @Bindable var manager = model.featureFlags
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 14) {
                PKAdminHeaderCard(
                    title: "Feature Flags",
                    subtitle: "Live FeatureFlags.plist stored in the database as global_feature_flags. Save to publish to every app.",
                    isLoading: manager.isLoading
                ) {
                    Task { await manager.load(client: model.client) }
                }
                if let error = manager.error { PKAdminBanner(text: error, isError: true) }
                if let notice = manager.notice { PKAdminBanner(text: notice, isError: false) }
                if !manager.configured {
                    PKAdminBanner(text: "global_feature_flags is not configured yet. Add flags and save to create it.", isError: true)
                }
                PKAdminCard {
                    VStack(alignment: .leading, spacing: 10) {
                        HStack {
                            Text("\(manager.flags.count) Flags").font(.headline)
                            Spacer()
                            PKAdminPill(text: "\(manager.enabledCount) ON", color: .green)
                            PKAdminPill(text: "\(manager.config.count) CONFIG", color: .blue)
                        }
                        PKAdminValueRow(title: "Config Key", value: "global_feature_flags")
                        PKAdminValueRow(title: "Updated", value: AdminFormat.date(manager.updatedAt))
                        PKAdminValueRow(title: "Updated By", value: AdminFormat.short(manager.updatedBy, limit: 20))
                        TextField("Change reason (optional)", text: $reason)
                            .padding(10)
                            .background(Color(.tertiarySystemFill), in: RoundedRectangle(cornerRadius: 8))
                        HStack(spacing: 10) {
                            Button {
                                Task { await manager.save(client: model.client, reason: reason) }
                            } label: {
                                HStack(spacing: 6) {
                                    if manager.isSaving { ProgressView().controlSize(.small) }
                                    Text(manager.isSaving ? "Saving…" : "Save Changes")
                                        .fontWeight(.semibold)
                                }
                                .frame(maxWidth: .infinity)
                            }
                            .buttonStyle(.borderedProminent)
                            .disabled(manager.isSaving || manager.isLoading || !manager.hasChanges)
                            Button("Discard") {
                                Task { await manager.load(client: model.client) }
                            }
                            .buttonStyle(.bordered)
                            .disabled(manager.isSaving || !manager.hasChanges)
                        }
                        if manager.hasChanges {
                            Label("Unsaved changes. Apps keep the saved database version until you save.", systemImage: "pencil.circle.fill")
                                .font(.caption)
                                .foregroundStyle(.orange)
                        }
                    }
                }
                PKAdminCard {
                    VStack(alignment: .leading, spacing: 10) {
                        Text("Add Flag").font(.headline)
                        TextField("com.Listenify.NewFeature.isEnabled", text: $newFlag)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .font(.footnote.monospaced())
                            .padding(10)
                            .background(Color(.tertiarySystemFill), in: RoundedRectangle(cornerRadius: 8))
                        Button("Add Flag") {
                            manager.addFlag(identifier: newFlag)
                            if manager.error == nil { newFlag = "" }
                        }
                        .buttonStyle(.bordered)
                        .disabled(newFlag.trimmingCharacters(in: .whitespaces).isEmpty)
                    }
                }
                ForEach($manager.flags) { $flag in
                    PKAdminCard {
                        VStack(alignment: .leading, spacing: 10) {
                            Toggle(isOn: $flag.isEnabled) {
                                Text(flag.identifier)
                                    .font(.caption.monospaced().weight(.semibold))
                                    .lineLimit(2)
                                    .textSelection(.enabled)
                            }
                            .tint(.green)
                            HStack(spacing: 10) {
                                Picker("Phase", selection: $flag.phase) {
                                    ForEach(AdminFeaturePhase.allCases) { phase in
                                        Text(phase.rawValue).tag(phase)
                                    }
                                }
                                .pickerStyle(.menu)
                                Spacer()
                                Picker("Platform", selection: $flag.platform) {
                                    ForEach(AdminFeaturePlatform.allCases) { platform in
                                        Text(platform.rawValue).tag(platform)
                                    }
                                }
                                .pickerStyle(.menu)
                                Button(role: .destructive) {
                                    manager.removeFlag(identifier: flag.identifier)
                                } label: {
                                    Image(systemName: "trash")
                                }
                                .buttonStyle(.bordered)
                                .accessibilityLabel("Delete flag")
                            }
                            .font(.footnote)
                        }
                    }
                }
                PKAdminCard {
                    VStack(alignment: .leading, spacing: 10) {
                        Text("Add Configuration Entry").font(.headline)
                        TextField("Configuration key", text: $newConfigKey)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .font(.footnote.monospaced())
                            .padding(10)
                            .background(Color(.tertiarySystemFill), in: RoundedRectangle(cornerRadius: 8))
                        Picker("Type", selection: $newConfigKind) {
                            ForEach(AdminFlagConfigKind.allCases) { kind in
                                Text(kind.rawValue).tag(kind)
                            }
                        }
                        .pickerStyle(.segmented)
                        Button("Add Configuration") {
                            manager.addConfig(key: newConfigKey, kind: newConfigKind)
                            if manager.error == nil { newConfigKey = "" }
                        }
                        .buttonStyle(.bordered)
                        .disabled(newConfigKey.trimmingCharacters(in: .whitespaces).isEmpty)
                    }
                }
                ForEach($manager.config) { $entry in
                    PKAdminCard {
                        VStack(alignment: .leading, spacing: 10) {
                            HStack(alignment: .firstTextBaseline, spacing: 8) {
                                TextField("Key", text: $entry.key)
                                    .font(.caption.monospaced().weight(.semibold))
                                    .textInputAutocapitalization(.never)
                                    .autocorrectionDisabled()
                                Button(role: .destructive) {
                                    manager.removeConfig(key: entry.key)
                                } label: {
                                    Image(systemName: "trash")
                                }
                                .buttonStyle(.bordered)
                                .accessibilityLabel("Delete configuration")
                            }
                            Picker("Type", selection: $entry.kind) {
                                ForEach(AdminFlagConfigKind.allCases) { kind in
                                    Text(kind.rawValue).tag(kind)
                                }
                            }
                            .pickerStyle(.menu)
                            switch entry.kind {
                            case .string:
                                TextField("Value", text: $entry.stringValue)
                                    .textInputAutocapitalization(.never)
                                    .autocorrectionDisabled()
                                    .font(.footnote.monospaced())
                                    .padding(10)
                                    .background(Color(.tertiarySystemFill), in: RoundedRectangle(cornerRadius: 8))
                            case .boolean:
                                Toggle("Value", isOn: $entry.boolValue)
                            case .integer, .real:
                                TextField(entry.kind == .integer ? "Whole number" : "Number", text: $entry.numberText)
                                    .keyboardType(.numbersAndPunctuation)
                                    .font(.footnote.monospaced())
                                    .padding(10)
                                    .background(Color(.tertiarySystemFill), in: RoundedRectangle(cornerRadius: 8))
                            }
                        }
                    }
                }
            }
            .padding(16)
        }
        .pkManagementCanvas()
        .task { await manager.load(client: model.client) }
    }
}
