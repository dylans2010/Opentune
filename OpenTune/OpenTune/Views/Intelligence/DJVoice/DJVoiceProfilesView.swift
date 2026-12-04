import OpenTuneCore
import SwiftUI
import UniformTypeIdentifiers

/// DJ voice profiles: create, rename, duplicate, delete, select, reset, and
/// import/export as versioned JSON. There is one source of truth — the
/// profile manager — so these are the same profiles Customize Voice edits.
struct DJVoiceProfilesView: View {
    @ObservedObject private var profileManager = DJVoiceProfileManager.shared
    @Environment(\.dismiss) private var dismiss

    @State private var newProfileName = ""
    @State private var renaming: DJVoiceProfile?
    @State private var renameText = ""
    @State private var pendingDelete: DJVoiceProfile?
    @State private var confirmingReset = false
    @State private var showImporter = false
    @State private var showExporter = false
    @State private var exportDocument = DJVoiceProfileDocument(data: Data())
    @State private var exportName = "DJ Voice Profile"
    @State private var importError: String?
    @State private var exportError: String?
    /// A failed import whose voice is unknown: the typed error carries the
    /// replacement voice id, and the raw file bytes so the import can be
    /// retried with the voice swapped.
    @State private var unknownVoiceImport: (voiceId: String, fallbackVoiceId: String, data: Data)?

    private var catalog: [DJVoiceCatalogEntry] { DJVoiceCatalog.all }

    private var fallbackVoice: DJVoiceCatalogEntry? {
        guard let pending = unknownVoiceImport else { return nil }
        if let entry = DJVoiceCatalog.entry(for: pending.fallbackVoiceId), entry.isSynthesizableInV1 {
            return entry
        }
        return catalog.first { $0.isSynthesizableInV1 }
    }

    var body: some View {
        List {
            Section {
                HStack(spacing: AppSpacing.sm) {
                    TextField("New profile name", text: $newProfileName)
                        .textFieldStyle(.roundedBorder)
                        .submitLabel(.done)
                        .onSubmit(createProfile)
                        .accessibilityLabel("New profile name")
                    Button("Create") { createProfile() }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)
                        .disabled(newProfileName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            } footer: {
                Text("A new profile starts from the active profile.")
            }

            Section("Profiles") {
                ForEach(profileManager.profiles) { profile in
                    profileRow(profile)
                }
            }

            Section("Import & Export") {
                Button {
                    do {
                        exportDocument = DJVoiceProfileDocument(data: try profileManager.exportProfile(profileManager.activeProfile.id))
                        exportName = "\(profileManager.activeProfile.name)-dj-voice"
                        showExporter = true
                    } catch {
                        exportError = error.localizedDescription
                    }
                } label: {
                    Label("Export Active Profile", systemImage: "square.and.arrow.up")
                }
                Button {
                    showImporter = true
                } label: {
                    Label("Import Profile", systemImage: "square.and.arrow.down")
                }
            } footer: {
                Text("Profiles are versioned JSON. Importing a profile whose voice is not available offers a replacement voice.")
            }

            Section {
                Button("Reset Active Profile to Defaults", role: .destructive) {
                    confirmingReset = true
                }
            }
        }
        .listStyle(.insetGrouped)
        .navigationTitle("Voice Profiles")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("Done") { dismiss() }
            }
        }
        .alert("Rename Profile", isPresented: renamePresented) {
            TextField("Profile name", text: $renameText)
            Button("Rename") {
                if let profile = renaming {
                    let name = renameText.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !name.isEmpty { profileManager.renameProfile(profile.id, to: name) }
                }
                renaming = nil
            }
            Button("Cancel", role: .cancel) { renaming = nil }
        }
        .confirmationDialog(
            "Delete \(pendingDelete?.name ?? "this profile")?",
            isPresented: deletePresented,
            presenting: pendingDelete
        ) { profile in
            Button("Delete Profile", role: .destructive) {
                profileManager.deleteProfile(profile.id)
                pendingDelete = nil
            }
            Button("Cancel", role: .cancel) { pendingDelete = nil }
        } message: { _ in
            Text("This profile is deleted. The DJ falls back to the default profile.")
        }
        .confirmationDialog(
            "Reset Active Profile?",
            isPresented: $confirmingReset,
            titleVisibility: .visible
        ) {
            Button("Reset to Defaults", role: .destructive) {
                profileManager.resetToDefaults()
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("The active profile's voice, personality, speech, commentary and audio settings return to their defaults.")
        }
        .fileImporter(
            isPresented: $showImporter,
            allowedContentTypes: [.json],
            allowsMultipleSelection: false
        ) { result in
            guard case .success(let urls) = result, let url = urls.first else { return }
            importProfile(from: url)
        }
        .fileExporter(
            isPresented: $showExporter,
            document: exportDocument,
            contentType: .json,
            defaultFilename: sanitizedFilename(exportName)
        ) { result in
            if case .success = result { Haptics.notification(.success) }
        }
        .alert("Couldn't Export Profile", isPresented: exportFailed) {
            Button("OK", role: .cancel) { exportError = nil }
        } message: {
            Text(exportError ?? "The profile could not be exported.")
        }
        .alert("Couldn't Import Profile", isPresented: importFailed) {
            Button("OK", role: .cancel) { importError = nil }
        } message: {
            Text(importError ?? "The file could not be read as a DJ voice profile.")
        }
        .alert("Voice Not Available", isPresented: unknownVoicePresented) {
            if let fallbackVoice {
                Button("Use \(fallbackVoice.displayName)") {
                    applyFallbackVoice()
                }
            }
            Button("Cancel", role: .cancel) { unknownVoiceImport = nil }
        } message: {
            Text("The imported profile uses a voice that is not available in this version of OpenTune. Import it with a replacement voice instead, or cancel.")
        }
    }


    // The alert/dialog presentation bindings live here so the body's
    // modifier chain stays small enough to type-check quickly.
    private var renamePresented: Binding<Bool> {
        Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } })
    }

    private var deletePresented: Binding<Bool> {
        Binding(get: { pendingDelete != nil }, set: { if !$0 { pendingDelete = nil } })
    }

    private var exportFailed: Binding<Bool> {
        Binding(get: { exportError != nil }, set: { if !$0 { exportError = nil } })
    }

    private var importFailed: Binding<Bool> {
        Binding(get: { importError != nil }, set: { if !$0 { importError = nil } })
    }

    private var unknownVoicePresented: Binding<Bool> {
        Binding(get: { unknownVoiceImport != nil }, set: { if !$0 { unknownVoiceImport = nil } })
    }

    // Extracted from the Sections body: keeping this row in its own
    // ViewBuilder function keeps the list body type-checkable.
    private func profileRow(_ profile: DJVoiceProfile) -> some View {
                    HStack(spacing: AppSpacing.sm) {
                        Button {
                            profileManager.selectProfile(profile.id)
                            Haptics.selection()
                        } label: {
                            HStack(spacing: AppSpacing.sm) {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(profile.name)
                                        .font(.body.weight(profile.id == profileManager.activeProfile.id ? .semibold : .regular))
                                        .foregroundStyle(AppTheme.primaryText)
                                        .lineLimit(1)
                                    Text(profileSummary(profile))
                                        .font(.caption)
                                        .foregroundStyle(AppTheme.subtle)
                                        .lineLimit(1)
                                }
                                Spacer(minLength: 0)
                                if profile.id == profileManager.activeProfile.id {
                                    Image(systemName: "checkmark")
                                        .foregroundStyle(AppTheme.textAccent)
                                        .accessibilityHidden(true)
                                }
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("\(profile.name), \(profileSummary(profile))\(profile.id == profileManager.activeProfile.id ? ", active" : "")")
                        .accessibilityAddTraits(profile.id == profileManager.activeProfile.id ? [.isSelected] : [])

                        Menu {
                            Button("Rename", systemImage: "pencil") {
                                renameText = profile.name
                                renaming = profile
                            }
                            Button("Duplicate", systemImage: "plus.square.on.square") {
                                profileManager.duplicateProfile(profile.id)
                            }
                            if profileManager.profiles.count > 1 {
                                Button("Delete", systemImage: "trash", role: .destructive) {
                                    pendingDelete = profile
                                }
                            }
                        } label: {
                            Image(systemName: "ellipsis")
                                .frame(width: 44, height: 44)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Options for \(profile.name)")
                    }
    }

    private func profileSummary(_ profile: DJVoiceProfile) -> String {
        let voiceName = DJVoiceCatalog.entry(for: profile.voiceId)?.displayName ?? profile.voiceId
        return "\(voiceName) · \(profile.personality.title)"
    }

    private func createProfile() {
        let name = newProfileName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return }
        profileManager.createProfile(named: name, basedOn: profileManager.activeProfile)
        newProfileName = ""
        Haptics.notification(.success)
    }

    private func importProfile(from url: URL) {
        do {
            let data = try Data(contentsOf: url)
            let imported = try profileManager.importProfile(data)
            profileManager.selectProfile(imported.id)
            Haptics.notification(.success)
        } catch let error as DJVoiceProfileImportError {
            if case let .unknownVoice(voiceId, fallbackVoiceId) = error,
               let data = try? Data(contentsOf: url) {
                unknownVoiceImport = (voiceId: voiceId, fallbackVoiceId: fallbackVoiceId, data: data)
            } else {
                importError = error.localizedDescription
            }
        } catch {
            importError = error.localizedDescription
        }
    }

    /// Retries the failed import with the unknown voice id swapped for the
    /// replacement voice the import error offered.
    private func applyFallbackVoice() {
        guard let pending = unknownVoiceImport,
              let fallbackVoice,
              var envelope = try? JSONSerialization.jsonObject(with: pending.data) as? [String: Any],
              var profileJSON = envelope["profile"] as? [String: Any] else { return }
        profileJSON["voiceId"] = fallbackVoice.id
        envelope["profile"] = profileJSON
        guard let data = try? JSONSerialization.data(withJSONObject: envelope) else { return }
        unknownVoiceImport = nil
        do {
            let imported = try profileManager.importProfile(data)
            profileManager.selectProfile(imported.id)
            Haptics.notification(.success)
        } catch {
            importError = error.localizedDescription
        }
    }

    private func sanitizedFilename(_ name: String) -> String {
        let cleaned = name.replacingOccurrences(of: "/", with: "-")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return (cleaned.isEmpty ? "DJ Voice Profile" : cleaned) + ".json"
    }
}

private struct DJVoiceProfileDocument: FileDocument {
    static var readableContentTypes: [UTType] { [.json] }

    var data: Data

    init(data: Data) {
        self.data = data
    }

    init(configuration: ReadConfiguration) throws {
        guard let data = configuration.file.regularFileContents else {
            throw CocoaError(.fileReadCorruptFile)
        }
        self.data = data
    }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: data)
    }
}
