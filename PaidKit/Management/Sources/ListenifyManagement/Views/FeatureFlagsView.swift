import SwiftUI

struct FeatureFlagsView: View {
    @Environment(ManagementModel.self) private var model
    @State private var reason = ""
    @State private var newFlag = ""
    @State private var newConfigKey = ""
    @State private var newConfigKind: AdminFlagConfigKind = .string

    var body: some View {
        @Bindable var manager = model.featureFlags
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                AdminPageHeader(
                    title: "Feature Flags",
                    subtitle: "Live FeatureFlags.plist stored in the database as global_feature_flags. Save to publish to every app.",
                    isLoading: manager.isLoading
                ) {
                    Task { await manager.load(client: model.client) }
                }
                if let error = manager.error { AdminNotice(text: error, isError: true) }
                if let notice = manager.notice { AdminNotice(text: notice, isError: false) }
                if !manager.configured {
                    AdminNotice(text: "global_feature_flags is not configured yet. Add flags and save to create it.", isError: true)
                }
                AdminCard {
                    VStack(alignment: .leading, spacing: 10) {
                        HStack {
                            Text("\(manager.flags.count) Flags").font(.headline)
                            Spacer()
                            AdminPill(text: "\(manager.enabledCount) ON", color: .green)
                            AdminPill(text: "\(manager.config.count) CONFIG", color: .blue)
                        }
                        HStack {
                            Text("Config key").font(.caption).foregroundStyle(.secondary)
                            Spacer()
                            Text("global_feature_flags").font(.callout.monospaced())
                        }
                        HStack {
                            Text("Updated").font(.caption).foregroundStyle(.secondary)
                            Spacer()
                            Text(AdminFormat.date(manager.updatedAt)).font(.callout)
                        }
                        HStack {
                            Text("Updated by").font(.caption).foregroundStyle(.secondary)
                            Spacer()
                            Text(AdminFormat.short(manager.updatedBy, limit: 20)).font(.callout)
                        }
                        TextField("Change reason (optional)", text: $reason)
                            .textFieldStyle(.roundedBorder)
                        HStack {
                            Button {
                                Task { await manager.save(client: model.client, reason: reason) }
                            } label: {
                                HStack(spacing: 6) {
                                    if manager.isSaving { ProgressView().controlSize(.small) }
                                    Text(manager.isSaving ? "Saving…" : "Save Changes")
                                }
                            }
                            .buttonStyle(.borderedProminent)
                            .disabled(manager.isSaving || manager.isLoading || !manager.hasChanges)
                            Button("Discard") {
                                Task { await manager.load(client: model.client) }
                            }
                            .buttonStyle(.bordered)
                            .disabled(manager.isSaving || !manager.hasChanges)
                            if manager.hasChanges {
                                Label("Unsaved changes", systemImage: "pencil.circle.fill")
                                    .font(.caption)
                                    .foregroundStyle(.orange)
                            }
                        }
                    }
                }
                AdminCard {
                    VStack(alignment: .leading, spacing: 10) {
                        Text("Add flag").font(.headline)
                        TextField("com.Listenify.NewFeature.isEnabled", text: $newFlag)
                            .textFieldStyle(.roundedBorder)
                            .font(.callout.monospaced())
                        Button("Add Flag") {
                            manager.addFlag(identifier: newFlag)
                            if manager.error == nil { newFlag = "" }
                        }
                        .disabled(newFlag.trimmingCharacters(in: .whitespaces).isEmpty)
                    }
                }
                ForEach($manager.flags) { $flag in
                    AdminCard {
                        VStack(alignment: .leading, spacing: 10) {
                            Toggle(isOn: $flag.isEnabled) {
                                Text(flag.identifier).font(.callout.monospaced().weight(.semibold)).textSelection(.enabled)
                            }
                            .toggleStyle(.switch)
                            HStack(spacing: 12) {
                                Picker("Phase", selection: $flag.phase) {
                                    ForEach(AdminFeaturePhase.allCases) { phase in
                                        Text(phase.rawValue).tag(phase)
                                    }
                                }
                                .frame(maxWidth: 200)
                                Picker("Platform", selection: $flag.platform) {
                                    ForEach(AdminFeaturePlatform.allCases) { platform in
                                        Text(platform.rawValue).tag(platform)
                                    }
                                }
                                .frame(maxWidth: 200)
                                Spacer()
                                Button(role: .destructive) {
                                    manager.removeFlag(identifier: flag.identifier)
                                } label: {
                                    Label("Delete", systemImage: "trash")
                                }
                            }
                        }
                    }
                }
                AdminCard {
                    VStack(alignment: .leading, spacing: 10) {
                        Text("Add configuration entry").font(.headline)
                        HStack {
                            TextField("Configuration key", text: $newConfigKey)
                                .textFieldStyle(.roundedBorder)
                                .font(.callout.monospaced())
                            Picker("Type", selection: $newConfigKind) {
                                ForEach(AdminFlagConfigKind.allCases) { kind in
                                    Text(kind.rawValue).tag(kind)
                                }
                            }
                            .frame(width: 120)
                            Button("Add") {
                                manager.addConfig(key: newConfigKey, kind: newConfigKind)
                                if manager.error == nil { newConfigKey = "" }
                            }
                            .disabled(newConfigKey.trimmingCharacters(in: .whitespaces).isEmpty)
                        }
                    }
                }
                ForEach($manager.config) { $entry in
                    AdminCard {
                        VStack(alignment: .leading, spacing: 10) {
                            HStack {
                                TextField("Key", text: $entry.key)
                                    .textFieldStyle(.roundedBorder)
                                    .font(.callout.monospaced())
                                Picker("Type", selection: $entry.kind) {
                                    ForEach(AdminFlagConfigKind.allCases) { kind in
                                        Text(kind.rawValue).tag(kind)
                                    }
                                }
                                .frame(width: 120)
                                Button(role: .destructive) {
                                    manager.removeConfig(key: entry.key)
                                } label: {
                                    Label("Delete", systemImage: "trash")
                                }
                            }
                            switch entry.kind {
                            case .string:
                                TextField("Value", text: $entry.stringValue)
                                    .textFieldStyle(.roundedBorder)
                                    .font(.callout.monospaced())
                            case .boolean:
                                Toggle("Value", isOn: $entry.boolValue)
                            case .integer, .real:
                                TextField(entry.kind == .integer ? "Whole number" : "Number", text: $entry.numberText)
                                    .textFieldStyle(.roundedBorder)
                                    .font(.callout.monospaced())
                            }
                        }
                    }
                }
            }
        }
        .task { await manager.load(client: model.client) }
    }
}
