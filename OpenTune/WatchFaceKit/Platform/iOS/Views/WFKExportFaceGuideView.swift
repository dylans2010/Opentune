import SwiftUI
import WatchFaceKitCore
import UIKit
import UniformTypeIdentifiers

/// Guided workflow for making a native Apple Watch face from a Listenify design.
///
/// Apple does not publish an API that builds a `.watchface` package, so the
/// user makes the face in Apple's Watch app, shares it as a `.watchface` file,
/// and imports that genuine file here. Listenify never creates, edits or
/// fabricates a package. The imported file is kept exactly as exported and is
/// only offered to Apple's ClockKit installation prompt after confirmation.
struct WFKExportFaceGuideView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL

    let design: WFKWatchFace

    @ObservedObject private var manager = WFKManager.shared
    @ObservedObject private var importManager = WFKImportManager.shared
    @State private var showFileImporter = false
    @State private var urlBeingImported: URL?
    @State private var importedFileName: String?
    @State private var message: String?
    @State private var lastFailedImport: URL?
    @State private var presetID = ""

    private let appleGuideURL = URL(string: "https://support.apple.com/guide/watch/share-applewatch-faces-apdb3107c16a/watchos")!

    private var canOpenWatchApp: Bool {
        guard let url = watchAppURL else { return false }
        return UIApplication.shared.canOpenURL(url)
    }

    private var watchAppURL: URL? {
        URL(string: "watchapp://")
    }

    var body: some View {
        NavigationStack {
            List {
                howItWorksSection
                makeFaceSection
                shareSection
                importSection
                notesSection
            }
            .navigationTitle("Export Your Own Face")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
            .fileImporter(
                isPresented: $showFileImporter,
                allowedContentTypes: [.appleWatchFace],
                allowsMultipleSelection: false,
                onCompletion: handleImport
            )
        }
    }

    private var howItWorksSection: some View {
        Section {
            Text("Apple does not give apps a way to build a .watchface file. Listenify cannot write one for you. You can make the face in Apple's Watch app, share it as a .watchface file, then import that file here.")
                .font(.caption)
                .foregroundStyle(.secondary)
        } header: {
            Text("How This Works")
        }
    }

    private var makeFaceSection: some View {
        Section {
            guideStep(1, "Open the Watch app on this iPhone, then open Face Gallery.")
            guideStep(2, "Choose the face family and colors that fit “\(design.name)”. For an artwork face, use the Photos face guide in the Add to Apple Watch screen first.")
            guideStep(3, "Tap Add to put the face on Apple Watch. In the Apple Watch app, add the Listenify complications. They appear as Listenify widgets in the complication picker.")
            if canOpenWatchApp, let watchAppURL {
                Button {
                    openURL(watchAppURL)
                } label: {
                    Label("Open the Watch App", systemImage: "applewatch")
                }
            }
        } header: {
            Text("1. Make the Face in Apple's Watch App")
        } footer: {
            VStack(alignment: .leading, spacing: 6) {
                Text("Listenify widgets in a shared face need the App Store or TestFlight build of Listenify. A development build can share only faces with Apple's own complications.")
                Link("Apple's Guide to Sharing Faces", destination: appleGuideURL)
            }
        }
    }

    private var shareSection: some View {
        Section {
            guideStep(4, "In the Apple Watch app, select the face you made in My Faces (or Face Gallery), then tap the Share button at the top right.")
            guideStep(5, "Choose how to send the .watchface file: AirDrop to this iPhone, Messages to yourself, Mail to yourself, or another app that can save files.")
            guideStep(6, "Do not rename, unzip or edit the file. Tap the file to open it in Listenify, or use Import .watchface File below to choose it from Files.")
        } header: {
            Text("2. Share It as a .watchface File")
        }
    }

    private var importSection: some View {
        Section {
            Picker("Match with Design Type", selection: $presetID) {
                ForEach(manager.templates) { item in
                    Text(item.displayName).tag(item.id)
                }
            }
            .onAppear {
                if presetID.isEmpty {
                    presetID = design.templateID
                }
            }
            Button {
                showFileImporter = true
            } label: {
                HStack(spacing: 8) {
                    if importManager.isImporting && urlBeingImported == nil {
                        ProgressView().controlSize(.small)
                    }
                    Label("Import .watchface File…", systemImage: "square.and.arrow.down")
                }
            }
            .disabled(importManager.isImporting)
            if let importedFileName {
                Label("Imported “\(importedFileName)”.", systemImage: "checkmark.seal.fill")
                    .font(.caption)
                    .foregroundStyle(.green)
            }
            if let message {
                Text(message)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            if let lastFailedImport {
                Button("Try Again") {
                    Task { await registerNative(from: lastFailedImport) }
                }
                .font(.caption)
            }
        } header: {
            Text("3. Import the File Back into Listenify")
        } footer: {
            Text("Listenify checks the file type, location, size and checksum, and stores the file exactly as provided. It never reads or edits the package contents. After import, open Add to Apple Watch for this design to confirm and add the face. Apple Watch asks you to confirm before it adds the face. Listenify cannot confirm which face is active.")
        }
    }

    private var notesSection: some View {
        Section {
            Label("Listenify cannot list, activate, edit or delete faces on Apple Watch, and cannot confirm which face is active. The Watch app decides what the exported face includes.", systemImage: "info.circle")
                .font(.caption)
                .foregroundStyle(.secondary)
            Label("Only export faces you configured yourself. Do not share the file if it contains artwork you do not have the right to share.", systemImage: "checkmark.shield")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    private func guideStep(_ number: Int, _ text: String) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Text("\(number)")
                .font(.caption.weight(.bold))
                .frame(width: 22, height: 22)
                .background(Color.accentColor.opacity(0.16), in: Circle())
            Text(text).font(.subheadline)
        }
    }

    private func handleImport(_ result: Result<[URL], Error>) {
        switch result {
        case .failure(let error):
            if (error as NSError).code == NSUserCancelledError { return }
            lastFailedImport = nil
            message = "The file could not be opened."
        case .success(let urls):
            guard let url = urls.first else { return }
            Task { @MainActor in
                await registerNative(from: url)
            }
        }
    }

    private func registerNative(from url: URL) async {
        guard urlBeingImported == nil else { return }
        urlBeingImported = url
        defer { urlBeingImported = nil }
        lastFailedImport = nil
        message = nil
        importedFileName = nil

        let previousPreview = importManager.pendingPreview
        guard let preview = await importManager.importFile(at: url), preview.kind == .nativeWatchFace else {
            if let previousPreview {
                importManager.pendingPreview = previousPreview
            }
            lastFailedImport = url
            message = importManager.lastError.map(wfkErrorMessage) ?? "The file is not a valid .watchface package."
            return
        }
        guard let target = manager.template(id: presetID) ?? manager.templates.first else {
            importManager.dismiss()
            if let previousPreview {
                importManager.pendingPreview = previousPreview
            }
            lastFailedImport = url
            message = "This design uses a template that is not available in this version of Listenify."
            return
        }
        do {
            _ = try await importManager.confirmNativeImport(
                preview: preview,
                presetID: target.id,
                displayName: target.displayName
            )
            if previousPreview != nil {
                importManager.pendingPreview = previousPreview
            }
            importedFileName = url.lastPathComponent
            message = "The file is now ready for \(target.displayName). Open Add to Apple Watch for this design to confirm the add request."
        } catch let error as WFKError {
            importManager.dismiss()
            lastFailedImport = url
            message = wfkErrorMessage(error)
        } catch {
            importManager.dismiss()
            lastFailedImport = url
            message = "The watch face package could not be registered."
        }
    }
}
