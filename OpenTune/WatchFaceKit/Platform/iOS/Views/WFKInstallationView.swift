import SwiftUI
import WatchFaceKitCore
import UniformTypeIdentifiers

/// Consumer-facing Add to Apple Watch screen.
///
/// Listenify automatically resolves, downloads (when needed) and verifies a
/// native `.watchface` template for the design's preset, then asks for
/// explicit confirmation before calling Apple's documented ClockKit API.
/// Apple Watch shows its own confirmation prompt; Listenify never claims the
/// face is active. When native installation is unavailable the screen explains
/// why, offers alternatives and keeps Watch Face Mode and saved designs intact.
struct WFKInstallationView: View {
    @ObservedObject private var manager = WFKManager.shared
    @ObservedObject private var deviceManager = WFKDeviceManager.shared
    @ObservedObject private var nativeTemplates = WFKNativeTemplateManager.shared
    @ObservedObject private var importManager = WFKImportManager.shared
    @StateObject private var model: WFKNativeInstallationModel

    let design: WFKWatchFace

    @State private var artwork: UIImage?
    @State private var templatePreview: UIImage?
    @State private var showPhotoGuide = false
    @State private var showExportGuide = false
    @State private var showAdvanced = false
    @State private var showFileImporter = false
    @State private var showDiagnostics = false
    @State private var showWatchFaceModeHelp = false
    @State private var isImporting = false
    @State private var advancedMessage: String?

    init(design: WFKWatchFace) {
        self.design = design
        _model = StateObject(wrappedValue: WFKNativeInstallationModel(presetID: design.templateID))
    }

    private var device: WFKDeviceProfile? { deviceManager.connectedWatch }

    private var template: WFKFaceTemplate? {
        manager.template(id: design.templateID) ?? WFKPresetCatalog.template(id: design.templateID)
    }

    private var resolvedDescriptor: WFKNativeTemplateDescriptor? {
        model.resolution?.template
    }

    private var awaitingBinding: Binding<Bool> {
        Binding(
            get: {
                if case .awaitingUserAction = model.state { return true }
                return false
            },
            set: { newValue in
                if !newValue, case .awaitingUserAction = model.state {
                    model.cancelRequest()
                }
            }
        )
    }

    var body: some View {
        Group {
            if manager.featureEnabled {
                content
            } else {
                ContentUnavailableView(
                    "Create Watch Face Is Off",
                    systemImage: "flag.slash",
                    description: Text("Saved designs stay on this device. Turn the feature on in Feature Flags to add watch faces.")
                )
            }
        }
        .navigationTitle("Add to Apple Watch")
        .navigationBarTitleDisplayMode(.inline)
        .task {
            await loadArtworkIfNeeded()
            if manager.featureEnabled {
                await model.prepareIfNeeded()
            }
        }
        .task(id: resolvedDescriptor?.fileName) {
            if let descriptor = resolvedDescriptor,
               let url = nativeTemplates.previewURL(for: descriptor),
               let image = UIImage(contentsOfFile: url.path) {
                templatePreview = image
            } else {
                templatePreview = nil
            }
        }
        .sheet(isPresented: $showPhotoGuide) {
            NavigationStack {
                WFKPhotoFaceGuideView(design: design)
            }
        }
        .sheet(isPresented: $showExportGuide) {
            WFKExportFaceGuideView(design: design)
        }
        .confirmationDialog(
            "Add “\(design.name)” to Apple Watch?",
            isPresented: awaitingBinding,
            titleVisibility: .visible
        ) {
            Button("Add to Apple Watch") {
                Task { await model.confirmInstallation() }
            }
            Button("Cancel", role: .cancel) {
                model.cancelRequest()
            }
        } message: {
            Text("Apple Watch shows its own confirmation prompt after this. Listenify cannot confirm or change the active face.")
        }
        .fileImporter(
            isPresented: $showFileImporter,
            allowedContentTypes: [.appleWatchFace],
            allowsMultipleSelection: false,
            onCompletion: handleFileImport
        )
        .alert("Watch Face Mode", isPresented: $showWatchFaceModeHelp) {
            Button("OK", role: .cancel) {}
        } message: {
            Text("This design is saved in My Watch Faces. Open Listenify on Apple Watch and choose Watch Face Mode to show it as a full-screen Listenify face with artwork, clock and playback controls.")
        }
    }

    // MARK: Content

    private var content: some View {
        ScrollView {
            VStack(spacing: 18) {
                previewHeader
                statusCard
                if let descriptor = resolvedDescriptor, let template {
                    nativeContentsCard(descriptor: descriptor, template: template)
                }
                if model.state.isUnsupported {
                    alternativesCard
                }
                photoWorkflowCard
                exportGuideCard
                watchFaceModeCard
                advancedCard
                #if DEBUG
                DisclosureGroup(isExpanded: $showDiagnostics) {
                    WFKNativeDiagnosticsView(model: model, presetID: design.templateID, device: device)
                        .padding(.top, 6)
                } label: {
                    Label("Developer Diagnostics", systemImage: "ladybug")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                }
                .padding(14)
                .background(Color(.systemBackground), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                #endif
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 16)
        }
        .background(Color(.systemGroupedBackground))
    }

    private var previewHeader: some View {
        VStack(spacing: 10) {
            WFKWatchPreviewFrame(size: CGSize(width: 176, height: 212)) {
                if let template {
                    WFKFaceCanvasView(
                        template: template,
                        style: design.style,
                        complications: design.complications,
                        artworkImage: artwork,
                        appearance: .dark,
                        isDimmed: false,
                        useSampleData: true
                    )
                }
            }
            Text(design.name)
                .font(.headline)
            if let device, device.isPaired {
                Label(watchSummary(device), systemImage: "applewatch")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else {
                Label("No Apple Watch connected", systemImage: "applewatch.slash")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            if templatePreview != nil {
                Text("Your Listenify design preview is shown above. The catalog preview below shows the exported native template.")
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
                    .multilineTextAlignment(.center)
            } else {
                Text("This preview shows your Listenify design. The installed face uses the exported template's layout; see “What the Installed Face Includes” before adding it.")
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
                    .multilineTextAlignment(.center)
            }
            if let templatePreview {
                VStack(spacing: 4) {
                    Image(uiImage: templatePreview)
                        .resizable()
                        .scaledToFit()
                        .frame(maxWidth: 130, maxHeight: 156)
                        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                        .accessibilityLabel("Native template preview from catalog")
                    Text("Native template preview (from catalog)")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .frame(maxWidth: .infinity)
    }

    @ViewBuilder
    private var statusCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            switch model.state {
            case .idle, .resolvingTemplate, .checkingCompatibility, .checkingLocalResources, .validatingTemplate:
                HStack(spacing: 10) {
                    ProgressView()
                    VStack(alignment: .leading, spacing: 2) {
                        Text(model.state.title).font(.subheadline.weight(.semibold))
                        Text(model.state.message).font(.caption).foregroundStyle(.secondary)
                    }
                }
            case .downloadingTemplate(let progress):
                HStack(spacing: 10) {
                    ProgressView()
                    VStack(alignment: .leading, spacing: 2) {
                        Text(model.state.title).font(.subheadline.weight(.semibold))
                        Text(model.state.message).font(.caption).foregroundStyle(.secondary)
                    }
                }
                if let progress, progress > 0, progress < 1 {
                    ProgressView(value: progress)
                } else {
                    ProgressView()
                }
                Button("Cancel Download") {
                    model.cancelPreparation()
                }
                .font(.caption)
            case .readyToInstall:
                Label("Ready to Add", systemImage: "checkmark.circle.fill")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.green)
                Text("Listenify verified the watch face template on this iPhone. Apple Watch will show its own confirmation prompt; Listenify cannot change the active face.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Button {
                    model.requestInstallation()
                } label: {
                    Label("Add to Apple Watch", systemImage: "applewatch.radiowaves.left.and.right")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                if model.resolution?.isUpdateAvailable == true {
                    Text("A newer template version is available from Listenify and will be used automatically when you prepare again.")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
                if model.resolution?.isDeprecated == true {
                    Text("This template is deprecated. It still works, but a newer version may arrive later.")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            case .awaitingUserAction:
                HStack(spacing: 10) {
                    ProgressView()
                    VStack(alignment: .leading, spacing: 2) {
                        Text(model.state.title).font(.subheadline.weight(.semibold))
                        Text(model.state.message).font(.caption).foregroundStyle(.secondary)
                    }
                }
            case .installing:
                HStack(spacing: 10) {
                    ProgressView()
                    VStack(alignment: .leading, spacing: 2) {
                        Text(model.state.title).font(.subheadline.weight(.semibold))
                        Text(model.state.message).font(.caption).foregroundStyle(.secondary)
                    }
                }
            case .installationRequestSucceeded:
                Label("Request Finished", systemImage: "checkmark.circle.fill")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.green)
                Text("Apple's installer finished the add-face request. Check the Watch Face Gallery or the Watch app to see the face. Listenify cannot confirm or change which face is active.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            case .cancelled:
                Label("Cancelled", systemImage: "xmark.circle")
                    .font(.subheadline.weight(.semibold))
                Text(model.state.message).font(.caption).foregroundStyle(.secondary)
                Button("Try Again") {
                    Task { await model.retry() }
                }
                .buttonStyle(.bordered)
            case .failed(let failure):
                Label(failure.title, systemImage: failure.systemImage)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.orange)
                Text(failure.message).font(.caption).foregroundStyle(.secondary)
                if let recovery = failure.recoverySuggestion {
                    Text(recovery).font(.caption).foregroundStyle(.secondary)
                }
                if failure.isRetryable {
                    Button("Try Again") {
                        Task { await model.retry() }
                    }
                    .buttonStyle(.borderedProminent)
                }
            case .unsupported(let failure):
                Label(failure.title, systemImage: failure.systemImage)
                    .font(.subheadline.weight(.semibold))
                Text(failure.message).font(.caption).foregroundStyle(.secondary)
                if let recovery = failure.recoverySuggestion {
                    Text(recovery).font(.caption).foregroundStyle(.secondary)
                }
                if failure.isRetryable {
                    Button("Try Again") {
                        Task { await model.retry() }
                    }
                    .buttonStyle(.bordered)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .background(Color(.systemBackground), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    private func nativeContentsCard(descriptor: WFKNativeTemplateDescriptor, template: WFKFaceTemplate) -> some View {
        let summary = WFKNativeCustomizationCoordinator.nativeSummaryLines(for: descriptor)
        let designOnly = WFKNativeCustomizationCoordinator.designOnlyOptions(for: descriptor, template: template)
        let manual = WFKNativeCustomizationCoordinator.manualWatchAppOptions(for: descriptor, template: template)
        return VStack(alignment: .leading, spacing: 10) {
            Text("What the Installed Face Includes")
                .font(.subheadline.weight(.semibold))
            ForEach(summary, id: \.self) { line in
                Label(line, systemImage: "checkmark.seal")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            if !manual.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Adjustable in Apple's Watch app after adding:")
                        .font(.caption.weight(.semibold))
                    Text(manual.map(\.option.title).joined(separator: ", "))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            if !designOnly.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Listenify design only (not in the installed face):")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.orange)
                    Text(designOnly.map(\.option.title).joined(separator: ", "))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Text("These settings stay saved in your Listenify design and Watch Face Mode. Listenify never edits the exported `.watchface` file and never silently discards them.")
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .background(Color(.systemBackground), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    @ViewBuilder
    private var alternativesCard: some View {
        let alternatives = model.alternativeTemplates()
        if !alternatives.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                Text("Other Templates for This Design")
                    .font(.subheadline.weight(.semibold))
                ForEach(alternatives) { candidate in
                    VStack(alignment: .leading, spacing: 2) {
                        HStack {
                            Text(candidate.descriptor.displayName).font(.caption.weight(.semibold))
                            Spacer(minLength: 0)
                            Text(candidate.availability.title)
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                        Text("\(candidate.source.title) · version \(candidate.descriptor.resourceVersion) · \(candidate.descriptor.faceFamily.title)")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                }
                if alternatives.contains(where: { $0.availability == .downloadRequired }) {
                    Button("Prepare Best Alternative") {
                        Task { await model.retry() }
                    }
                    .font(.caption)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(14)
            .background(Color(.systemBackground), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
    }

    private var photoWorkflowCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Artwork or Photos Face")
                .font(.subheadline.weight(.semibold))
            Text("To use your album, artist, playlist or custom artwork on an Apple Photos watch face, Listenify can prepare a finished watch-size image and guide you through Apple's Watch app.")
                .font(.caption)
                .foregroundStyle(.secondary)
            Button {
                showPhotoGuide = true
            } label: {
                Label("Create a Photos Face from This Design…", systemImage: "photo.on.rectangle")
                    .font(.subheadline)
            }
            .buttonStyle(.bordered)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .background(Color(.systemBackground), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    private var exportGuideCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Export Your Own Face")
                .font(.subheadline.weight(.semibold))
            Text("Make the face in Apple's Watch app, share it as a .watchface file, then import it back here.")
                .font(.caption)
                .foregroundStyle(.secondary)
            Button {
                showExportGuide = true
            } label: {
                Label("Export Your Own Face…", systemImage: "square.and.arrow.up.on.square")
                    .font(.subheadline)
            }
            .buttonStyle(.bordered)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .background(Color(.systemBackground), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    private var watchFaceModeCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Listenify Watch Face Mode")
                .font(.subheadline.weight(.semibold))
            Text("Every saved design works in Listenify's Watch Face Mode on Apple Watch, including Apple Watch SE models without Always-On Display. It is an app screen with a full-screen clock, artwork, colors and playback controls; it is not a system watch face.")
                .font(.caption)
                .foregroundStyle(.secondary)
            Button("How to Use Watch Face Mode") {
                showWatchFaceModeHelp = true
            }
            .font(.caption)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .background(Color(.systemBackground), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    private var advancedCard: some View {
        DisclosureGroup(isExpanded: $showAdvanced) {
            VStack(alignment: .leading, spacing: 10) {
                Text("Manual import is for advanced users and developers. A `.watchface` file must be exported from Apple's Watch app or supplied by a trusted template owner. Listenify checks the file type, location, size and checksum, and never reads or edits the proprietary contents.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Button {
                    showFileImporter = true
                } label: {
                    HStack(spacing: 8) {
                        if isImporting { ProgressView().controlSize(.small) }
                        Label("Import .watchface File…", systemImage: "square.and.arrow.down")
                    }
                }
                .disabled(isImporting)
                if let advancedMessage {
                    Text(advancedMessage)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Text("Listenify cannot list, delete, activate or modify installed watch faces, and cannot confirm which face is active. Deleting a Listenify design never removes a face from Apple Watch.")
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
            }
            .padding(.top, 8)
        } label: {
            Label("Advanced", systemImage: "wrench.and.screwdriver")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
        }
        .padding(14)
        .background(Color(.systemBackground), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    // MARK: Helpers

    private func watchSummary(_ device: WFKDeviceProfile) -> String {
        if device.hasKnownWatchOSVersion {
            return "\(device.displayName) · watchOS \(device.watchOSVersion)"
        }
        return "\(device.displayName) · Apple Watch checks compatibility when you add the face"
    }

    private func loadArtworkIfNeeded() async {
        guard artwork == nil else { return }
        if let fileName = design.style.artwork.reference?.localFileName,
           let data = await manager.storage.artworkData(fileName: fileName) {
            artwork = UIImage(data: data)
        }
    }

    private func handleFileImport(_ result: Result<[URL], Error>) {
        switch result {
        case .failure(let error):
            if (error as NSError).code == NSUserCancelledError { return }
            advancedMessage = "The file could not be opened."
        case .success(let urls):
            guard let url = urls.first else { return }
            Task { @MainActor in
                await registerNative(from: url)
            }
        }
    }

    private func registerNative(from url: URL) async {
        guard !isImporting else { return }
        isImporting = true
        defer { isImporting = false }
        advancedMessage = nil
        guard let preview = await importManager.importFile(at: url), preview.kind == .nativeWatchFace else {
            advancedMessage = importManager.lastError.map(wfkErrorMessage) ?? "The file is not a valid .watchface package."
            return
        }
        guard let template else {
            importManager.dismiss()
            advancedMessage = "This design uses a template that is not available in this version of Listenify."
            return
        }
        do {
            let descriptor = try await importManager.confirmNativeImport(
                preview: preview,
                presetID: template.id,
                displayName: template.displayName
            )
            importManager.pendingPreview = nil
            await nativeTemplates.refresh(forceRemote: false)
            await model.retry()
            advancedMessage = "Registered “\(descriptor.fileName)” for \(template.displayName). It was verified by checksum and is ready if it passes compatibility checks."
        } catch let error as WFKError {
            importManager.dismiss()
            advancedMessage = wfkErrorMessage(error)
        } catch {
            importManager.dismiss()
            advancedMessage = "The watch face package could not be registered."
        }
    }
}
