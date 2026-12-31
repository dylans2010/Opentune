import SwiftUI
import WatchFaceKitCore

/// The complete Create Watch Face flow inside its own `NavigationStack`:
/// Stage A template gallery, then the editor (music, style, complications,
/// preview and save). Presented as a sheet from `WFKMainView`.
struct WFKCreateWatchFaceView: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var manager = WFKManager.shared

    var initialTemplate: WFKFaceTemplate? = nil
    var initialTemplateID: String? = nil
    var initialStyle: WFKFaceStyle? = nil
    var initialArtwork: WFKArtworkReference? = nil
    var existingDesign: WFKWatchFace? = nil

    @State private var engine: WFKCreationEngine?
    @State private var didPrepare = false

    var body: some View {
        NavigationStack {
            Group {
                if let engine {
                    WFKFaceEditorView(engine: engine, onClose: { dismiss() })
                } else {
                    WFKFaceGalleryView(
                        title: "Choose a Template",
                        initialCategory: manager.configuration.lastTemplateID.flatMap { manager.template(id: $0)?.category },
                        onSelect: { openEditor($0, existing: nil) }
                    )
                }
            }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close") {
                        engine?.cancelWork()
                        dismiss()
                    }
                }
            }
        }
        .task {
            await manager.start(availability: WFKAppIntegration.availability)
            manager.refreshFeatureState()
            guard !didPrepare else { return }
            didPrepare = true
            if let existingDesign {
                guard let template = manager.template(id: existingDesign.templateID) ?? manager.templates.first else { return }
                openEditor(template, existing: existingDesign)
            } else if let initialTemplate {
                openEditor(manager.template(id: initialTemplate.id) ?? initialTemplate, existing: nil)
            } else if let initialTemplateID, let template = manager.template(id: initialTemplateID) {
                openEditor(template, existing: nil)
            }
        }
    }

    private func openEditor(_ template: WFKFaceTemplate, existing: WFKWatchFace?) {
        let device = WFKDeviceManager.shared.connectedWatch
        let resolved = manager.template(id: template.id) ?? template
        let creation = WFKCreationEngine(template: resolved, name: existing?.name, device: device, existing: existing)
        if existing == nil, let initialStyle {
            creation.mutate { face in
                face.style = initialStyle
                face.style.palette = initialStyle.palette.ensuringContrast()
                face.compatibility = WFKCompatibilityEngine.compatibilityMetadata(template: resolved, device: device)
                let allowed = Set(resolved.complicationSlots)
                face.complications = face.complications.filter {
                    allowed.contains($0.slot) && WFKValidationEngine.isCompatible($0.kind, with: $0.slot)
                }
            }
            if let reference = initialArtwork,
               let urlString = reference.remoteURLString,
               let url = URL(string: urlString) {
                let candidate = WFKArtworkCandidate(
                    source: initialStyle.artwork.source,
                    reference: reference,
                    remoteURL: url,
                    imageData: nil,
                    palette: nil,
                    displayTitle: reference.title
                )
                Task { await creation.applyArtwork(candidate) }
            }
        }
        Task { await manager.setLastTemplateID(resolved.id) }
        engine = creation
    }
}
