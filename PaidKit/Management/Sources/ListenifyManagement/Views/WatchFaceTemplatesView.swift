import SwiftUI
import UniformTypeIdentifiers

/// Developer-facing Watch Face Templates section.
///
/// Uploading a file proves only that the stored bytes match the registered
/// SHA-256 and size. It does not prove the face works on every Apple Watch
/// model. Physical-device validation is recorded separately, after a developer
/// actually adds the exported face on real hardware.
struct WatchFaceTemplatesView: View {
    @Environment(ManagementModel.self) private var model

    // Registration form
    @State private var templateID = ""
    @State private var version = 1
    @State private var displayName = ""
    @State private var faceFamily = "modular"
    @State private var presetIDsText = "com.listenify.face.modular"
    @State private var minimumWatchOS = "10.0"
    @State private var complicationFamiliesText = "accessoryCircular, accessoryRectangular, accessoryInline"
    @State private var previewAssetName = ""
    @State private var releaseChannel = "production"
    @State private var requiresAppStoreDistribution = true
    @State private var requiresPhysicalDeviceValidation = true
    @State private var notesText = ""
    @State private var publishNow = false
    @State private var templateFileURL: URL?
    @State private var previewFileURL: URL?
    @State private var showTemplatePicker = false
    @State private var showPreviewPicker = false

    @State private var pendingPhysical: PhysicalTarget?
    @State private var physicalNotes = ""

    private let faceFamilies = ["modular", "photos", "analog", "digital", "other"]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                AdminPageHeader(
                    title: "Watch Face Templates",
                    subtitle: "Register legitimate exported .watchface files, verify integrity, publish versions and record physical-device validation. Registration never claims compatibility with every Apple Watch model.",
                    isLoading: model.watchFaceTemplates.isLoading
                ) {
                    Task { await load() }
                }

                if let error = model.watchFaceTemplates.error {
                    AdminNotice(text: error, isError: true)
                }
                if let notice = model.watchFaceTemplates.notice {
                    AdminNotice(text: notice, isError: false)
                }

                if model.canAdmin {
                    registrationForm
                } else {
                    AdminNotice(text: "Only administrator or owner roles can register or publish watch face templates.", isError: true)
                }

                templateTable
            }
        }
        .task { await load() }
        .fileImporter(
            isPresented: $showTemplatePicker,
            allowedContentTypes: [UTType(filenameExtension: "watchface") ?? .data],
            allowsMultipleSelection: false
        ) { result in
            if case .success(let urls) = result { templateFileURL = urls.first }
        }
        .fileImporter(
            isPresented: $showPreviewPicker,
            allowedContentTypes: [.png, .jpeg],
            allowsMultipleSelection: false
        ) { result in
            if case .success(let urls) = result { previewFileURL = urls.first }
        }
        .alert(
            "Record Physical-Device Validation",
            isPresented: Binding(
                get: { pendingPhysical != nil },
                set: { if !$0 { pendingPhysical = nil } }
            )
        ) {
            TextField("Apple Watch model, watchOS version and result", text: $physicalNotes)
            Button("Cancel", role: .cancel) { pendingPhysical = nil }
            Button("Mark Validated") {
                Task { await updatePhysical(validated: true) }
            }
            Button("Clear Validation", role: .destructive) {
                Task { await updatePhysical(validated: false) }
            }
        } message: {
            Text("Confirm you added this exported face on a physical Apple Watch and checked the Listenify complications. Uploading and checksum verification do not prove hardware compatibility.")
        }
    }

    // MARK: Registration form

    private var registrationForm: some View {
        AdminCard {
            VStack(alignment: .leading, spacing: 12) {
                Text("Register a Native Template").font(.headline)
                Text("The .watchface file must be exported through Apple's Watch app share sheet. Only TestFlight or App Store builds of Listenify can use faces that contain Listenify complications.")
                    .font(.caption)
                    .foregroundStyle(.secondary)

                Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 10) {
                    GridRow {
                        TextField("Template id (com.listenify.template.modular)", text: $templateID)
                        TextField("Display name", text: $displayName)
                        TextField("Version", value: $version, format: .number)
                            .frame(width: 90)
                    }
                    GridRow {
                        Picker("Face family", selection: $faceFamily) {
                            ForEach(faceFamilies, id: \.self) { family in
                                Text(family).tag(family)
                            }
                        }
                        .frame(width: 220)
                        TextField("Minimum watchOS (for example 10.0)", text: $minimumWatchOS)
                        TextField("Release channel", text: $releaseChannel)
                            .frame(width: 140)
                    }
                    GridRow {
                        TextField("Preset ids (comma-separated)", text: $presetIDsText)
                            .gridCellColumns(3)
                    }
                    GridRow {
                        TextField("Supported complication families (comma-separated, or empty for Apple's own only)", text: $complicationFamiliesText)
                            .gridCellColumns(3)
                    }
                    GridRow {
                        TextField("Preview asset name (optional)", text: $previewAssetName)
                        Toggle("Requires App Store / TestFlight distribution", isOn: $requiresAppStoreDistribution)
                        Toggle("Physical validation required", isOn: $requiresPhysicalDeviceValidation)
                    }
                    GridRow {
                        TextField("Compatibility notes (one per line)", text: $notesText)
                            .gridCellColumns(3)
                    }
                }

                HStack(spacing: 12) {
                    Button {
                        showTemplatePicker = true
                    } label: {
                        Label(templateFileURL?.lastPathComponent ?? "Choose .watchface File…", systemImage: "doc.badge.plus")
                    }
                    Button {
                        showPreviewPicker = true
                    } label: {
                        Label(previewFileURL?.lastPathComponent ?? "Choose Preview Image… (optional)", systemImage: "photo")
                    }
                    if templateFileURL != nil {
                        Button("Clear File") { templateFileURL = nil }
                            .controlSize(.small)
                    }
                }

                Toggle("Publish immediately after registration", isOn: $publishNow)

                HStack {
                    Button {
                        Task { await register() }
                    } label: {
                        HStack(spacing: 8) {
                            if model.watchFaceTemplates.isBusy { ProgressView().controlSize(.small) }
                            Label("Upload, Verify & Register", systemImage: "checkmark.seal")
                        }
                    }
                    .disabled(model.watchFaceTemplates.isBusy || templateFileURL == nil || templateID.trimmingCharacters(in: .whitespaces).isEmpty)
                    Text("CryptoKit computes SHA-256 locally. The server downloads the stored file and rejects a size or checksum mismatch before creating the record.")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }
        }
    }

    // MARK: Template table

    private var templateTable: some View {
        AdminCard {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text("Registered Templates").font(.headline)
                    Spacer()
                    Text("\(model.watchFaceTemplates.templates.count) versions").font(.caption).foregroundStyle(.secondary)
                }
                if model.watchFaceTemplates.templates.isEmpty {
                    Text("No templates are registered yet. Native installation stays unavailable for users until genuine exported .watchface files are registered and physically validated.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                } else {
                    Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 8) {
                        GridRow {
                            header("Template")
                            header("Presets")
                            header("File")
                            header("Status")
                            header("Integrity Verified")
                            header("Physical Validation")
                            header("Actions")
                        }
                        Divider()
                        ForEach(model.watchFaceTemplates.templates) { row in
                            GridRow {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text("\(row.templateID) v\(row.version)").font(.caption.weight(.semibold))
                                    Text(row.displayName).font(.caption2).foregroundStyle(.secondary)
                                    Text(row.faceFamily).font(.caption2).foregroundStyle(.tertiary)
                                }
                                Text("\(row.presetIds.count) preset(s)").font(.caption)
                                    .help(row.presetIds.joined(separator: "\n"))
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(row.fileName).font(.caption)
                                    Text("\(row.fileSizeBytes) bytes").font(.caption2).foregroundStyle(.secondary)
                                    Text(String(row.sha256.prefix(12)) + "…").font(.caption2.monospaced()).foregroundStyle(.tertiary)
                                        .help(row.sha256)
                                }
                                AdminPill(text: row.releaseStatus.uppercased(), color: statusColor(row.releaseStatus))
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(row.integrityVerifiedAt == nil ? "Not verified" : "Verified by server").font(.caption2)
                                    if row.integrityVerifiedAt != nil {
                                        Text("Checksum + size only").font(.caption2).foregroundStyle(.secondary)
                                    }
                                }
                                VStack(alignment: .leading, spacing: 2) {
                                    if let validatedAt = row.physicalValidatedAt {
                                        Text("Validated \(AdminFormat.date(validatedAt))").font(.caption2)
                                        if let notes = row.physicalValidationNotes {
                                            Text(notes).font(.caption2).foregroundStyle(.secondary).lineLimit(2)
                                        }
                                    } else {
                                        Text("Not physically validated").font(.caption2).foregroundStyle(.secondary)
                                    }
                                }
                                if model.canAdmin {
                                    VStack(alignment: .leading, spacing: 4) {
                                        if row.integrityVerifiedAt != nil && row.releaseStatus == "draft" {
                                            actionButton("Publish", systemImage: "checkmark.circle") { await run("publish", row) }
                                        }
                                        if row.releaseStatus == "published" {
                                            actionButton("Deprecate", systemImage: "clock.badge.exclamationmark") { await run("deprecate", row) }
                                        }
                                        if row.releaseStatus == "published" || row.releaseStatus == "deprecated" {
                                            actionButton("Disable", systemImage: "pause.circle") { await run("disable", row) }
                                        }
                                        if row.releaseStatus != "revoked" {
                                            actionButton("Revoke", systemImage: "xmark.octagon") { await run("revoke", row) }
                                        }
                                        if row.integrityVerifiedAt != nil {
                                            actionButton(row.isPhysicallyValidated ? "Update Physical Validation…" : "Mark Physically Validated…", systemImage: "applewatch") {
                                                physicalNotes = row.physicalValidationNotes ?? ""
                                                pendingPhysical = PhysicalTarget(templateID: row.templateID, version: row.version)
                                            }
                                        }
                                    }
                                } else {
                                    Text("Read only").font(.caption2).foregroundStyle(.secondary)
                                }
                            }
                            Divider().opacity(0.4)
                        }
                    }
                    Text("Publishing verifies stored bytes against the checksum again. Deprecated templates remain usable for existing local copies; disabled templates return to draft; revoked templates are never offered. Physical validation is a separate manual record and does not guarantee every Apple Watch model or watchOS version.")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .padding(.top, 4)
                }
            }
        }
    }

    private func header(_ text: String) -> some View {
        Text(text).font(.caption.weight(.semibold)).foregroundStyle(.secondary)
    }

    private func actionButton(_ title: String, systemImage: String, action: @escaping () async -> Void) -> some View {
        Button {
            Task { await action() }
        } label: {
            Label(title, systemImage: systemImage).font(.caption)
        }
        .controlSize(.small)
        .disabled(model.watchFaceTemplates.isBusy)
    }

    private func statusColor(_ status: String) -> Color {
        switch status {
        case "published": return .green
        case "deprecated": return .orange
        case "revoked": return .red
        default: return .secondary
        }
    }

    // MARK: Actions

    private func load() async {
        await model.watchFaceTemplates.load(client: model.client)
    }

    private func register() async {
        guard let templateFileURL else { return }
        let presets = presetIDsText
            .split(separator: ",")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        let families = complicationFamiliesText
            .split(separator: ",")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        let notes = notesText
            .split(separator: "\n")
            .map { String($0).trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        let input = WatchFaceTemplateInput(
            templateID: templateID,
            version: version,
            displayName: displayName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                ? templateID
                : displayName.trimmingCharacters(in: .whitespacesAndNewlines),
            faceFamily: faceFamily,
            presetIDs: presets,
            minimumWatchOSVersion: minimumWatchOS.trimmingCharacters(in: .whitespacesAndNewlines),
            supportedModels: nil,
            supportedComplicationFamilies: families,
            previewAssetName: previewAssetName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                ? nil
                : previewAssetName.trimmingCharacters(in: .whitespacesAndNewlines),
            requiresAppStoreDistribution: requiresAppStoreDistribution,
            requiresPhysicalDeviceValidation: requiresPhysicalDeviceValidation,
            notes: notes,
            releaseChannel: releaseChannel.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                ? "production"
                : releaseChannel.trimmingCharacters(in: .whitespacesAndNewlines),
            publishNow: publishNow,
            templateFileURL: templateFileURL,
            previewFileURL: previewFileURL
        )
        if let message = await model.watchFaceTemplates.registerTemplate(client: model.client, input: input) {
            _ = message
        }
    }

    private func run(_ action: String, _ row: WatchFaceTemplateRow) async {
        _ = await model.watchFaceTemplates.runAction(action, templateID: row.templateID, version: row.version, client: model.client)
    }

    private func updatePhysical(validated: Bool) async {
        guard let target = pendingPhysical else { return }
        pendingPhysical = nil
        _ = await model.watchFaceTemplates.setPhysicalValidation(
            templateID: target.templateID,
            version: target.version,
            validated: validated,
            notes: physicalNotes,
            client: model.client
        )
    }
}

private struct PhysicalTarget: Identifiable {
    let id = UUID()
    let templateID: String
    let version: Int
}
