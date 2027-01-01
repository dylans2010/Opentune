import SwiftUI
import WatchFaceKitCore
import UIKit

/// Editor with a large simulated watch preview above the contextual
/// customization panel: Music (Stage B), Style (Stage C), Shortcuts
/// (Stage D) and Save (Stage F). Stage E opens `WFKFacePreviewView`.
struct WFKFaceEditorView: View {
    @ObservedObject var engine: WFKCreationEngine
    @ObservedObject private var manager = WFKManager.shared
    @ObservedObject private var deviceManager = WFKDeviceManager.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var onClose: (() -> Void)? = nil

    enum Stage: String, CaseIterable, Identifiable {
        case music
        case style
        case complications
        case finish

        var id: String { rawValue }

        var title: String {
            switch self {
            case .music: return "Music"
            case .style: return "Style"
            case .complications: return "Shortcuts"
            case .finish: return "Save"
            }
        }

        var symbol: String {
            switch self {
            case .music: return "music.note"
            case .style: return "paintpalette"
            case .complications: return "square.grid.2x2"
            case .finish: return "checkmark.circle"
            }
        }
    }

    @State private var stage: Stage = .music
    @State private var showPreview = false
    @State private var showInstallation = false
    @State private var savedDesign: WFKWatchFace?

    /// Always read the latest template capability from the manager so a
    /// template that becomes validated updates the badge and notices live.
    private var currentTemplate: WFKFaceTemplate {
        manager.template(id: engine.template.id) ?? engine.template
    }

    var body: some View {
        VStack(spacing: 0) {
            previewHeader
            Divider()
            stagePicker
            Divider()
            Group {
                switch stage {
                case .music:
                    WFKArtworkPickerView(engine: engine)
                case .style:
                    WFKColorEditorView(engine: engine)
                case .complications:
                    WFKComplicationEditorView(engine: engine)
                case .finish:
                    savePanel
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .background(Color(.systemGroupedBackground))
        .navigationTitle(stage == .finish ? "Save Watch Face" : "Edit Watch Face")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button("Save") {
                    Task { await saveDraft() }
                }
                .disabled(engine.isSaving || !engine.validation.isValid)
            }
        }
        .sheet(isPresented: $showPreview) {
            NavigationStack {
                WFKFacePreviewView(design: engine.draft, template: engine.template, artworkImage: engine.artworkImage)
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) {
                            Button("Close") { showPreview = false }
                        }
                    }
            }
        }
        .sheet(isPresented: $showInstallation) {
            NavigationStack {
                WFKInstallationView(design: savedDesign ?? engine.draft)
                    .toolbar {
                        ToolbarItem(placement: .confirmationAction) {
                            Button("Done") { showInstallation = false }
                        }
                    }
            }
        }
        .onChange(of: stage) { oldStage, newStage in
            // Bake crop/adjustment changes into the stored watch-size image
            // when the user leaves the Style panel.
            if oldStage == .style && newStage != .style {
                let engine = self.engine
                Task { await engine.reprocessStoredArtworkIfNeeded() }
            }
        }
    }

    // MARK: Preview header

    private var previewHeader: some View {
        VStack(spacing: 8) {
            WFKWatchPreviewFrame(size: CGSize(width: 186, height: 224)) {
                WFKFaceCanvasView(
                    template: engine.template,
                    style: engine.draft.style,
                    complications: engine.draft.complications,
                    artworkImage: engine.artworkImage,
                    appearance: .dark,
                    isDimmed: false,
                    useSampleData: true,
                    frozenDate: reduceMotion ? Date() : nil
                )
            }
            HStack(spacing: 8) {
                WFKStatusBadge(text: "Simulated Preview", systemImage: "eye", tint: .secondary)
                if currentTemplate.nativeCapability.isValidated {
                    WFKStatusBadge(text: "Native Template Ready", systemImage: "checkmark.seal.fill", tint: .green)
                }
                Button {
                    showPreview = true
                } label: {
                    Label("Full Preview", systemImage: "arrow.up.left.and.arrow.down.right")
                        .font(.caption)
                }
                .buttonStyle(.borderless)
            }
            if engine.isPreparingArtwork {
                HStack(spacing: 6) {
                    ProgressView().controlSize(.small)
                    Text("Preparing artwork…").font(.caption).foregroundStyle(.secondary)
                }
            } else if let error = engine.errorText {
                Text(error)
                    .font(.caption)
                    .foregroundStyle(.red)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal)
            } else if let notice = engine.notice {
                Text(notice)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal)
            } else if let artworkNotice = engine.artworkNotice {
                Text(artworkNotice)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal)
            }
            if let descriptor = manager.templateEngine.nativeDescriptor(for: currentTemplate),
               let notice = WFKNativeCustomizationCoordinator.designOnlyNotice(for: descriptor, template: currentTemplate) {
                Label(notice, systemImage: "info.circle")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.leading)
                    .padding(.horizontal)
            }
        }
        .padding(.top, 8)
        .padding(.bottom, 8)
        .frame(maxWidth: .infinity)
        .background(Color(.systemBackground))
    }

    private var stagePicker: some View {
        Picker("Editor Section", selection: $stage) {
            ForEach(Stage.allCases) { item in
                Label(item.title, systemImage: item.symbol).tag(item)
            }
        }
        .pickerStyle(.segmented)
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
        .background(Color(.systemBackground))
        .accessibilityLabel("Editor section")
    }

    // MARK: Save panel

    private var savePanel: some View {
        Form {
            Section("Name") {
                TextField(
                    "Watch Face Name",
                    text: Binding(
                        get: { engine.draft.name },
                        set: { newValue in
                            engine.mutate { face in face.name = newValue }
                        }
                    )
                )
                .textInputAutocapitalization(.words)
                .submitLabel(.done)
                Toggle(
                    "Favorite",
                    isOn: Binding(
                        get: { engine.draft.isFavorite },
                        set: { newValue in
                            engine.mutate { face in face.isFavorite = newValue }
                        }
                    )
                )
            }

            Section("Summary") {
                LabeledContent("Template", value: engine.template.displayName)
                LabeledContent("Artwork", value: engine.draft.style.artwork.source.kind.title)
                LabeledContent("Complications", value: "\(engine.draft.complications.count)")
                LabeledContent(
                    "Mode",
                    value: currentTemplate.nativeCapability.isValidated
                        ? "Listenify design + native template available"
                        : "Listenify in-app design"
                )
            }

            Section {
                if let savedDesign {
                    Label("Saved “\(savedDesign.name)” to My Watch Faces.", systemImage: "checkmark.circle.fill")
                        .foregroundStyle(.green)
                    Button {
                        showInstallation = true
                    } label: {
                        Label("Add to Apple Watch…", systemImage: "applewatch.radiowaves.left.and.right")
                    }
                    Button {
                        showPreview = true
                    } label: {
                        Label("Open Full Preview", systemImage: "eye")
                    }
                    if let onClose {
                        Button {
                            onClose()
                        } label: {
                            Label("Done", systemImage: "checkmark")
                        }
                    }
                } else {
                    Button {
                        Task { await saveDraft() }
                    } label: {
                        HStack(spacing: 8) {
                            if engine.isSaving { ProgressView().controlSize(.small) }
                            Text(engine.isSaving ? "Saving…" : "Save to My Watch Faces")
                        }
                        .frame(maxWidth: .infinity)
                    }
                    .disabled(engine.isSaving || !engine.validation.isValid)
                }
            } footer: {
                Text("Saving adds this design to My Watch Faces and syncs the configuration to your Apple Watch. It does not add a face to Apple Watch. Adding a native face is a separate step: Listenify prepares and verifies a template automatically when one is available for this preset.")
            }

            if !engine.validation.errors.isEmpty {
                Section("Needs Attention") {
                    ForEach(engine.validation.errors) { issue in
                        VStack(alignment: .leading, spacing: 2) {
                            Text(issue.message).foregroundStyle(.red)
                            if let recovery = issue.recovery {
                                Text(recovery).font(.caption).foregroundStyle(.secondary)
                            }
                        }
                    }
                }
            }
            if !engine.validation.warnings.isEmpty {
                Section("Suggestions") {
                    ForEach(engine.validation.warnings) { issue in
                        Text(issue.message).font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
        }
    }

    private func saveDraft() async {
        if let saved = await engine.save() {
            savedDesign = saved
            stage = .finish
        }
    }
}

/// Sheet wrapper that owns one editor engine for an existing saved design.
struct WFKFaceEditorSheet: View {
    @StateObject private var engine: WFKCreationEngine
    @Environment(\.dismiss) private var dismiss

    init(template: WFKFaceTemplate, design: WFKWatchFace) {
        _engine = StateObject(wrappedValue: WFKCreationEngine(template: template, name: design.name, existing: design))
    }

    var body: some View {
        NavigationStack {
            WFKFaceEditorView(engine: engine, onClose: { dismiss() })
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Close") {
                            engine.cancelWork()
                            dismiss()
                        }
                    }
                }
        }
    }
}
