import SwiftUI
import WatchFaceKitCore
import UIKit
import UniformTypeIdentifiers

/// Root WatchFaceKit screen reached from Listenify Connect → Create Watch Face.
struct WFKMainView: View {
    @ObservedObject private var manager = WFKManager.shared
    @ObservedObject private var deviceManager = WFKDeviceManager.shared
    @ObservedObject private var importManager = WFKImportManager.shared

    @State private var destination: Destination?
    @State private var recommendations: [WFKRecommendation] = []
    @State private var showFileImporter = false
    @State private var importError: String?

    enum Destination: Identifiable {
        case create
        case createWithTemplate(WFKFaceTemplate)
        case recommendation(WFKRecommendation)
        case myFaces
        case importPreview(WFKImportPreview)
        case importedEditor(WFKImportPreview)
        case settings
        case exportGuide
        case collection(WFKFaceCollection)

        var id: String {
            switch self {
            case .create: return "create"
            case .createWithTemplate(let template): return "template-\(template.id)"
            case .recommendation(let rec): return "recommendation-\(rec.id)"
            case .myFaces: return "my-faces"
            case .importPreview(let preview): return "import-\(preview.id.uuidString)"
            case .importedEditor(let preview): return "import-editor-\(preview.id.uuidString)"
            case .settings: return "settings"
            case .exportGuide: return "export-guide"
            case .collection(let collection): return "collection-\(collection.id)"
            }
        }
    }

    var body: some View {
        List {
            if !manager.featureEnabled {
                Section {
                    ContentUnavailableView(
                        "Create Watch Face Unavailable",
                        systemImage: "applewatch.slash",
                        description: Text("This feature is turned off. Saved watch faces stay on this device and in Watch Face Mode, and nothing already installed on Apple Watch is removed.")
                    )
                }
            } else {
                watchSection
                createSection
                if !recommendations.isEmpty {
                    recommendedSection
                }
                featuredSection
                if !manager.designs.isEmpty {
                    recentlyCreatedSection
                }
                collectionsSection
                exportGuideSection
                importAndSettingsSection
            }
        }
        .listStyle(.insetGrouped)
        .navigationTitle("Create Watch Face")
        .task {
            await manager.start(availability: WFKAppIntegration.availability)
            manager.refreshFeatureState()
            await WFKAppIntegration.shared.refreshStatisticsCache()
            reloadRecommendations()
        }
        .onAppear {
            manager.refreshFeatureState()
            reloadRecommendations()
        }
        .onChange(of: manager.designs) { _, _ in reloadRecommendations() }
        .onChange(of: manager.configuration.preferences) { _, _ in reloadRecommendations() }
        .onChange(of: manager.featureEnabled) { _, _ in reloadRecommendations() }
        .onChange(of: importManager.pendingPreview?.id) { _, _ in
            if let preview = importManager.pendingPreview, destination == nil || destination?.id == "export-guide" {
                destination = .importPreview(preview)
            }
        }
        .sheet(item: $destination) { item in
            destinationView(item)
        }
        .fileImporter(
            isPresented: $showFileImporter,
            allowedContentTypes: [.listenifyFaceDesign, .appleWatchFace],
            allowsMultipleSelection: false,
            onCompletion: handleImport
        )
        .alert(
            "Import Problem",
            isPresented: Binding(
                get: { importError != nil },
                set: { if !$0 { importError = nil } }
            )
        ) {
            Button("OK") { importError = nil }
        } message: {
            Text(importError ?? "")
        }
    }

    @ViewBuilder
    private func destinationView(_ item: Destination) -> some View {
        switch item {
        case .create:
            WFKCreateWatchFaceView()
        case .createWithTemplate(let template):
            WFKCreateWatchFaceView(initialTemplate: template)
        case .recommendation(let rec):
            WFKCreateWatchFaceView(
                initialTemplateID: rec.templateID,
                initialStyle: rec.suggestedStyle,
                initialArtwork: rec.suggestedArtwork
            )
        case .myFaces:
            NavigationStack {
                WFKMyWatchFacesView()
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) {
                            Button("Close") { destination = nil }
                        }
                    }
            }
        case .importPreview(let preview):
            WFKImportPreviewSheet(preview: preview)
        case .importedEditor(let preview):
            if let design = preview.design {
                WFKCreateWatchFaceView(existingDesign: design)
            }
        case .settings:
            NavigationStack {
                WFKSettingsView()
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) {
                            Button("Done") { destination = nil }
                        }
                    }
            }
        case .exportGuide:
            WFKExportFaceGuideView(design: guideDesign)
        case .collection(let collection):
            NavigationStack {
                WFKFaceGalleryView(title: collection.title, initialCollectionID: collection.id)
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) {
                            Button("Close") { destination = nil }
                        }
                    }
            }
        }
    }

    // MARK: Sections

    private var watchSection: some View {
        Section {
            if let watch = deviceManager.connectedWatch {
                HStack(spacing: 12) {
                    Image(systemName: "applewatch")
                        .font(.title2)
                        .foregroundStyle(.tint)
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(watch.displayName).font(.headline)
                        Text("watchOS \(watch.watchOSVersion)" + (watch.appVersion.map { " · Listenify \($0)" } ?? ""))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 0)
                    WFKStatusBadge(
                        text: deviceManager.isReachable ? "Connected" : "Paired",
                        systemImage: deviceManager.isReachable ? "checkmark.circle.fill" : "link",
                        tint: deviceManager.isReachable ? .green : .secondary
                    )
                }
                if !watch.hasKnownIdentity {
                    Text("Listenify cannot confirm this Apple Watch model and watchOS version yet. You can still create, preview and save designs.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            } else {
                Label("No Apple Watch connected. You can still create, preview and save designs.", systemImage: "applewatch.slash")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private var createSection: some View {
        Section {
            Button {
                destination = .create
            } label: {
                Label {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Create Watch Face").font(.body.weight(.semibold)).foregroundStyle(.primary)
                        Text("Pick a template, add your music and make it yours.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                } icon: {
                    Image(systemName: "plus.circle.fill")
                }
            }
            Button {
                destination = .myFaces
            } label: {
                Label("My Watch Faces", systemImage: "square.stack.3d.up.fill")
            }
            .badge(manager.designs.count)
        }
    }

    private var recommendedSection: some View {
        Section {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 12) {
                    ForEach(recommendations) { rec in
                        Button {
                            destination = .recommendation(rec)
                        } label: {
                            WFKRecommendationCard(recommendation: rec, template: manager.template(id: rec.templateID))
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.vertical, 4)
            }
        } header: {
            Text("Recommended for You")
        } footer: {
            Text(manager.configuration.preferences.personalizedRecommendations
                 ? "Based on your listening, favorites and saved faces. Made on this iPhone."
                 : "Personalized recommendations are off in Watch Face Settings. Showing Listenify picks.")
        }
    }

    private var featuredSection: some View {
        Section("Featured Watch Faces") {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 12) {
                    ForEach(manager.templateEngine.featured) { template in
                        Button {
                            destination = .createWithTemplate(template)
                        } label: {
                            WFKFeaturedTemplateCard(template: template, isFavorite: manager.configuration.favoriteTemplateIDs.contains(template.id))
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.vertical, 4)
            }
        }
    }

    private var recentlyCreatedSection: some View {
        Section("Recently Created") {
            ForEach(Array(manager.designs.prefix(3))) { design in
                Button {
                    destination = .myFaces
                } label: {
                    HStack(spacing: 12) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(design.name).font(.body.weight(.medium)).foregroundStyle(.primary)
                            Text("\(design.displayTemplateName) · \(design.modifiedAt.formatted(date: .abbreviated, time: .shortened))")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Spacer(minLength: 0)
                        if design.isFavorite {
                            Image(systemName: "star.fill").foregroundStyle(.yellow).accessibilityLabel("Favorite")
                        }
                        WFKStatusBadge(
                            text: design.compatibility.renderingMode == .nativeSystemFace ? "Native Ready" : "In-App",
                            tint: design.compatibility.renderingMode == .nativeSystemFace ? .green : .secondary
                        )
                    }
                }
                .buttonStyle(.plain)
            }
        }
    }

    private var collectionsSection: some View {
        Section("Browse Collections") {
            ForEach(manager.templateEngine.collections) { collection in
                Button {
                    destination = .collection(collection)
                } label: {
                    Label {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(collection.title).foregroundStyle(.primary)
                            Text(collection.subtitle).font(.caption).foregroundStyle(.secondary)
                        }
                    } icon: {
                        Image(systemName: collection.symbol)
                    }
                }
            }
        }
    }

    private var exportGuideSection: some View {
        Section {
            Button {
                destination = .exportGuide
            } label: {
                Label {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Export Your Own Face").foregroundStyle(.primary)
                        Text("Make a face in Apple's Watch app, share it as a .watchface file, then import it back.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                } icon: {
                    Image(systemName: "square.and.arrow.up.on.square")
                }
            }
        }
    }

    /// The design the guide refers to: the most recent saved design, or the
    /// current design draft used only for its name and template.
    private var guideDesign: WFKWatchFace {
        if let latest = manager.designs.max(by: { $0.modifiedAt < $1.modifiedAt }) {
            return latest
        }
        let template = manager.templates.first ?? manager.templateEngine.templates.first
        return WFKWatchFace(
            name: "New Watch Face",
            templateID: template?.id ?? WFKPresetCatalog.all[0].id,
            style: WFKFaceStyle(),
            complications: [],
            compatibility: WFKCompatibilityMetadata(),
            templateName: template?.displayName
        )
    }

    private var importAndSettingsSection: some View {
        Section {
            Button {
                showFileImporter = true
            } label: {
                Label("Import Watch Face", systemImage: "square.and.arrow.down")
            }
            Button {
                destination = .settings
            } label: {
                Label("Watch Face Settings", systemImage: "gearshape")
            }
        } footer: {
            Text("Import opens a .listenifyface design or a validated .watchface package. Native installation needs a validated template and your explicit confirmation on Apple Watch.")
        }
    }

    // MARK: Actions

    private func reloadRecommendations() {
        guard manager.featureEnabled else {
            recommendations = []
            return
        }
        let input = WFKAppIntegration.shared.recommendationInput()
        recommendations = WFKRecommendationEngine.recommendations(input: input, templates: manager.templates, limit: 6)
    }

    private func handleImport(_ result: Result<[URL], Error>) {
        switch result {
        case .failure(let error):
            if (error as NSError).code == NSUserCancelledError { return }
            importError = "The file could not be opened."
        case .success(let urls):
            guard let url = urls.first else { return }
            Task { @MainActor in
                if await WFKImportManager.shared.importFile(at: url) == nil, let error = WFKImportManager.shared.lastError {
                    importError = wfkErrorMessage(error)
                }
            }
        }
    }
}

// MARK: - Cards

private struct WFKRecommendationCard: View {
    let recommendation: WFKRecommendation
    let template: WFKFaceTemplate?

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ZStack {
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .fill(
                        LinearGradient(
                            colors: [
                                recommendation.suggestedStyle.palette.primary.color.opacity(0.85),
                                recommendation.suggestedStyle.palette.background.color,
                            ],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
                Image(systemName: template?.category.symbol ?? "applewatch")
                    .font(.title2)
                    .foregroundStyle(recommendation.suggestedStyle.palette.text.color.opacity(0.85))
            }
            .frame(width: 136, height: 112)
            Text(recommendation.title)
                .font(.caption.weight(.semibold))
                .lineLimit(1)
                .foregroundStyle(.primary)
            Text(recommendation.reason)
                .font(.caption2)
                .foregroundStyle(.secondary)
                .lineLimit(2)
                .multilineTextAlignment(.leading)
        }
        .frame(width: 136, alignment: .leading)
        .padding(10)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .accessibilityElement(children: .combine)
    }
}

private struct WFKFeaturedTemplateCard: View {
    let template: WFKFaceTemplate
    let isFavorite: Bool
    @State private var image: UIImage?

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ZStack(alignment: .topTrailing) {
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .fill(Color(.tertiarySystemGroupedBackground))
                if let image {
                    Image(uiImage: image).resizable().scaledToFit().padding(6).accessibilityHidden(true)
                } else {
                    Image(systemName: template.category.symbol)
                        .font(.title2)
                        .foregroundStyle(template.preview.style.palette.primary.color)
                }
                if isFavorite {
                    Image(systemName: "star.fill").font(.caption2).foregroundStyle(.yellow).padding(5)
                }
            }
            .frame(width: 136, height: 124)
            .task(id: template.id) {
                guard image == nil else { return }
                image = await WFKPreviewEngine.shared.thumbnail(for: template, dark: true, size: CGSize(width: 150, height: 184))
            }
            Text(template.displayName)
                .font(.caption.weight(.semibold))
                .lineLimit(1)
                .foregroundStyle(.primary)
            WFKStatusBadge(
                text: template.nativeCapability.isValidated ? "Native Ready" : "In-App",
                tint: template.nativeCapability.isValidated ? .green : .secondary
            )
        }
        .frame(width: 136, alignment: .leading)
        .padding(10)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .accessibilityElement(children: .combine)
    }
}

// MARK: - Import preview sheet

private struct WFKImportPreviewSheet: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var manager = WFKManager.shared
    @ObservedObject private var importManager = WFKImportManager.shared

    let preview: WFKImportPreview

    @State private var presetID = ""
    @State private var artworkImage: UIImage?
    @State private var errorText: String?
    @State private var isWorking = false
    @State private var registered = false
    @State private var openEditor = false

    var body: some View {
        NavigationStack {
            Form {
                Section("File") {
                    LabeledContent("Type", value: preview.kind.title)
                    if let native = preview.native {
                        LabeledContent("Package", value: native.fileName)
                        LabeledContent("Size", value: ByteCountFormatter.string(fromByteCount: native.fileSizeBytes, countStyle: .file))
                    }
                    if let design = preview.design {
                        LabeledContent("Design", value: design.name)
                        LabeledContent("Template", value: manager.template(id: design.templateID)?.displayName ?? design.templateID)
                        LabeledContent("Mode", value: design.compatibility.renderingMode.title)
                    }
                }

                if let design = preview.design {
                    if let template = manager.template(id: design.templateID) {
                        Section("Preview") {
                            HStack {
                                Spacer()
                                WFKWatchPreviewFrame(size: CGSize(width: 168, height: 202)) {
                                    WFKFaceCanvasView(
                                        template: template,
                                        style: design.style,
                                        complications: design.complications,
                                        artworkImage: artworkImage,
                                        appearance: .dark,
                                        isDimmed: false,
                                        useSampleData: true,
                                        frozenDate: Date()
                                    )
                                }
                                Spacer()
                            }
                        }
                        Section {
                            if preview.package?.embeddedArtwork != nil {
                                Label("Includes user-provided artwork. It is checked and resized before saving.", systemImage: "photo")
                                    .font(.caption)
                            } else {
                                Label("Artwork is not embedded. Pick a song or image after saving.", systemImage: "music.note")
                                    .font(.caption)
                            }
                            Button {
                                openEditor = true
                            } label: {
                                Label("Customize Before Saving", systemImage: "slider.horizontal.3")
                            }
                            Button {
                                Task { await saveDesign() }
                            } label: {
                                HStack(spacing: 8) {
                                    if isWorking { ProgressView().controlSize(.small) }
                                    Text("Save to My Watch Faces")
                                }
                            }
                            .disabled(isWorking)
                        } footer: {
                            Text("The design is saved as a Listenify watch face. Nothing is installed on Apple Watch.")
                        }
                    } else {
                        Section {
                            Label("This design uses a template that is not available in this version of Listenify.", systemImage: "exclamationmark.triangle.fill")
                                .foregroundStyle(.orange)
                        }
                    }
                }

                if preview.kind == .nativeWatchFace {
                    Section {
                        Picker("Match with Template", selection: $presetID) {
                            ForEach(manager.templates) { template in
                                Text(template.displayName).tag(template.id)
                            }
                        }
                        if let template = manager.template(id: presetID), template.nativeCapability.isValidated {
                            Text("This preset already has a validated native template. Registering replaces its template for this preset.")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Button {
                            Task { await registerNative() }
                        } label: {
                            HStack(spacing: 8) {
                                if isWorking { ProgressView().controlSize(.small) }
                                Text("Register Native Template")
                            }
                        }
                        .disabled(isWorking || presetID.isEmpty)
                        if registered {
                            Label("Native template registered.", systemImage: "checkmark.seal.fill")
                                .foregroundStyle(.green)
                        }
                    } header: {
                        Text("Native Face Template")
                    } footer: {
                        Text("The file is stored exactly as provided and only offered to Apple Watch's ClockKit installation prompt later. Listenify never edits .watchface contents.")
                    }
                }

                if let errorText {
                    Section {
                        Text(errorText).foregroundStyle(.red)
                    }
                }
            }
            .navigationTitle(preview.kind.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") {
                        importManager.dismiss()
                        dismiss()
                    }
                }
            }
            .task {
                if presetID.isEmpty {
                    presetID = manager.templates.first?.id ?? ""
                }
                if let embedded = preview.package?.embeddedArtwork, embedded.isValid {
                    artworkImage = UIImage(data: embedded.data)
                }
            }
            .sheet(isPresented: $openEditor) {
                if let design = preview.design {
                    WFKCreateWatchFaceView(existingDesign: design)
                }
            }
        }
    }

    private func saveDesign() async {
        guard !isWorking else { return }
        isWorking = true
        errorText = nil
        defer { isWorking = false }
        do {
            _ = try await importManager.confirmSave(preview: preview)
            importManager.pendingPreview = nil
            dismiss()
        } catch let error as WFKError {
            errorText = wfkErrorMessage(error)
        } catch {
            errorText = "The design could not be saved."
        }
    }

    private func registerNative() async {
        guard !isWorking else { return }
        isWorking = true
        errorText = nil
        defer { isWorking = false }
        do {
            let name = manager.template(id: presetID)?.displayName
            _ = try await importManager.confirmNativeImport(preview: preview, presetID: presetID, displayName: name)
            registered = true
        } catch let error as WFKError {
            errorText = wfkErrorMessage(error)
        } catch {
            errorText = "The watch face package could not be registered."
        }
    }
}
