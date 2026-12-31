import SwiftUI
import WatchFaceKitCore
import UniformTypeIdentifiers

/// Stage F native installation screen.
///
/// Listenify only offers native installation when a validated `.watchface`
/// template is registered for the design's preset and an Apple Watch is
/// connected. It never fabricates a package, never claims to activate or
/// delete faces, and always leaves the final confirmation to Apple Watch.
struct WFKInstallationView: View {
    @ObservedObject private var manager = WFKManager.shared
    @ObservedObject private var deviceManager = WFKDeviceManager.shared
    @ObservedObject private var importManager = WFKImportManager.shared

    let design: WFKWatchFace

    @State private var showFileImporter = false
    @State private var infoMessage: String?
    @State private var isErrorMessage = false
    @State private var isWorking = false

    private var template: WFKFaceTemplate? { manager.template(id: design.templateID) }
    private var device: WFKDeviceProfile? { deviceManager.connectedWatch }

    private var nativeResult: WFKCompatibilityResult? {
        guard let template else { return nil }
        return WFKCompatibilityEngine.evaluateNativeInstallation(template: template, device: device)
    }

    private var descriptor: WFKNativeTemplateDescriptor? {
        template.flatMap { manager.templateEngine.nativeDescriptor(for: $0) }
    }

    private var packageAvailable: Bool {
        guard let descriptor else { return false }
        return manager.storage.nativeTemplateURL(fileName: descriptor.fileName) != nil
    }

    private var isReady: Bool {
        nativeResult?.nativeInstallationSupported == true && packageAvailable
    }

    var body: some View {
        List {
            if let infoMessage {
                Section {
                    Label(infoMessage, systemImage: isErrorMessage ? "exclamationmark.triangle.fill" : "info.circle.fill")
                        .font(.caption)
                        .foregroundStyle(isErrorMessage ? .orange : .secondary)
                }
            }

            Section("Readiness") {
                readinessRow("Apple Watch connected", ok: device?.isPaired == true)
                readinessRow("Watch model and watchOS version known", ok: device?.hasKnownIdentity == true)
                readinessRow("watchOS 9 or later on Apple Watch", ok: device?.supportsNativeFaceInstallation == true)
                readinessRow("Validated .watchface template for this preset", ok: template?.nativeCapability.isValidated == true)
                readinessRow("Template file available on this iPhone", ok: packageAvailable)
                if let identity = device, identity.isPaired, !identity.hasKnownIdentity {
                    Text("Listenify cannot confirm this Apple Watch model and watchOS version yet. Keep the watch nearby and open Listenify on it once, then return here.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            Section {
                if isReady, let descriptor {
                    Button {
                        Task { await sendToWatch(descriptor) }
                    } label: {
                        Label("Send to Apple Watch", systemImage: "applewatch.radiowaves.left.and.right")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(isWorking)
                    Text("Your Apple Watch receives the validated .watchface package and shows Apple's own confirmation prompt. Keep the watch nearby and awake with Listenify installed.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } else {
                    Text("Native installation is not available for this design. Save it as a Listenify watch face and use it in Watch Face Mode, or import a .watchface exported from Apple's Watch app.")
                        .font(.subheadline)
                    if let issues = nativeResult?.issues, !issues.isEmpty {
                        ForEach(issues) { issue in
                            VStack(alignment: .leading, spacing: 2) {
                                Text(issue.message).font(.caption)
                                if let recovery = issue.recovery {
                                    Text(recovery).font(.caption2).foregroundStyle(.secondary)
                                }
                            }
                        }
                    }
                }
                Button {
                    showFileImporter = true
                } label: {
                    Label("Import .watchface File…", systemImage: "square.and.arrow.down")
                }
            } header: {
                Text("Add to Apple Watch")
            } footer: {
                Text("A .watchface file must be exported from Apple's Watch app or supplied by a developer as a legitimate template. Listenify only checks the file type, location and size and never reads or edits the proprietary contents.")
            }

            Section("Watch Face Mode") {
                Text("Every saved design works in Listenify's Watch Face Mode on Apple Watch, including Apple Watch SE models without Always-On Display. Watch Face Mode is an app screen with a full-screen clock, artwork, colors and playback controls; it is not a system watch face and never prevents the watch from sleeping.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section("What Listenify Cannot Do") {
                Text("Listenify cannot list, delete, activate or modify the watch faces installed on Apple Watch, and cannot confirm which face is currently active. Deleting a Listenify design never removes a face from Apple Watch.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .navigationTitle("Add to Apple Watch")
        .navigationBarTitleDisplayMode(.inline)
        .fileImporter(
            isPresented: $showFileImporter,
            allowedContentTypes: [.appleWatchFace],
            allowsMultipleSelection: false,
            onCompletion: handleFileImport
        )
    }

    private func readinessRow(_ title: String, ok: Bool) -> some View {
        HStack(spacing: 10) {
            Image(systemName: ok ? "checkmark.circle.fill" : "xmark.circle")
                .foregroundStyle(ok ? .green : .secondary)
                .accessibilityHidden(true)
            Text(title).font(.subheadline)
            Spacer(minLength: 0)
            Text(ok ? "Ready" : "Not Yet")
                .font(.caption)
                .foregroundStyle(ok ? .green : .secondary)
        }
        .accessibilityElement(children: .combine)
    }

    private func sendToWatch(_ descriptor: WFKNativeTemplateDescriptor) async {
        guard let url = manager.storage.nativeTemplateURL(fileName: descriptor.fileName) else {
            infoMessage = "The validated .watchface file is missing. Import it again."
            isErrorMessage = true
            return
        }
        let isDirectory = (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) ?? false
        if isDirectory {
            infoMessage = "This .watchface package is a folder. WatchConnectivity can send single files only. Add the face from Apple Watch's own Watch Face Gallery, or import the package on Apple Watch."
            isErrorMessage = true
            return
        }
        let queued = WFKWatchConnectivityAdapter.shared.transferFile(
            at: url,
            kind: WFKConstants.ConnectivityKey.nativeFaceFileKind,
            fileName: descriptor.fileName,
            transferID: "wfkface-\(descriptor.id.prefix(8))",
            extra: [
                WFKConstants.ConnectivityKey.templateID: descriptor.id,
                WFKConstants.ConnectivityKey.templatePresetID: descriptor.presetID,
                WFKConstants.ConnectivityKey.templateName: descriptor.displayName,
            ]
        )
        if queued {
            infoMessage = "Sent to Apple Watch. When it arrives, open Listenify on your watch and tap “Add Watch Face” to show Apple's confirmation prompt."
            isErrorMessage = false
        } else {
            infoMessage = "Could not queue the transfer. Make sure your Apple Watch is paired, nearby and has Listenify installed."
            isErrorMessage = true
        }
    }

    private func handleFileImport(_ result: Result<[URL], Error>) {
        switch result {
        case .failure(let error):
            if (error as NSError).code == NSUserCancelledError { return }
            infoMessage = "The file could not be opened."
            isErrorMessage = true
        case .success(let urls):
            guard let url = urls.first else { return }
            Task { @MainActor in
                await registerNative(from: url)
            }
        }
    }

    private func registerNative(from url: URL) async {
        guard !isWorking else { return }
        isWorking = true
        defer { isWorking = false }
        guard let preview = await importManager.importFile(at: url), preview.kind == .nativeWatchFace else {
            infoMessage = importManager.lastError.map(wfkErrorMessage) ?? "The file is not a valid .watchface package."
            isErrorMessage = true
            return
        }
        guard let template else {
            importManager.dismiss()
            infoMessage = "This design uses a template that is not available in this version of Listenify."
            isErrorMessage = true
            return
        }
        do {
            let descriptor = try await importManager.confirmNativeImport(
                preview: preview,
                presetID: template.id,
                displayName: template.displayName
            )
            importManager.pendingPreview = nil
            infoMessage = "Registered “\(descriptor.fileName)” for \(template.displayName). You can now send it to Apple Watch."
            isErrorMessage = false
        } catch let error as WFKError {
            importManager.dismiss()
            infoMessage = wfkErrorMessage(error)
            isErrorMessage = true
        } catch {
            importManager.dismiss()
            infoMessage = "The watch face package could not be registered."
            isErrorMessage = true
        }
    }
}
