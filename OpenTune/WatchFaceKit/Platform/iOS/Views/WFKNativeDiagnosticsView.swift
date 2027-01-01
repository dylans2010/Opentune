#if DEBUG
import SwiftUI
import WatchFaceKitCore
import UIKit

/// Developer-only native template diagnostics. Shows identifiers, statuses,
/// versions, sanitized paths and Apple's documented error domain/code. It never
/// displays tokens, account data, artwork or full container paths.
struct WFKNativeDiagnosticsView: View {
    @ObservedObject var model: WFKNativeInstallationModel
    @ObservedObject private var nativeTemplates = WFKNativeTemplateManager.shared

    let presetID: String
    let device: WFKDeviceProfile?

    @State private var message: String?
    @State private var showDeveloperImporter = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let snapshot = model.diagnostics {
                VStack(alignment: .leading, spacing: 6) {
                    row("Preset ID", snapshot.selectedPresetID)
                    row("Template ID", snapshot.resolvedTemplateID)
                    row("Template source", snapshot.templateSource)
                    row("Resource file", snapshot.resourceFileName)
                    row("Resource location", snapshot.resourceURL)
                    row("Resource available", snapshot.resourceAvailable ? "yes" : "no")
                    row("Integrity status", snapshot.integrityStatus)
                    row("Compatibility", snapshot.compatibilityStatus)
                    row("Template version", snapshot.templateVersion.map(String.init))
                    row("Release status", snapshot.releaseStatus)
                    row("Download status", snapshot.downloadStatus)
                    row("Installation state", snapshot.installationState)
                    row("System error domain", snapshot.systemErrorDomain)
                    row("System error code", snapshot.systemErrorCode.map(String.init))
                    row("Complications", snapshot.complicationRegistrationStatus)
                    row("Registry entries", "\(snapshot.templateRegistryCount)")
                    row("Feature enabled", snapshot.featureEnabled ? "yes" : "no")
                    if !snapshot.notes.isEmpty {
                        Text(snapshot.notes.joined(separator: "\n"))
                            .font(.caption2.monospaced())
                            .foregroundStyle(.secondary)
                    }
                }
                .padding(10)
                .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            } else {
                Text("Diagnostics are not available yet.").font(.caption).foregroundStyle(.secondary)
            }

            VStack(alignment: .leading, spacing: 8) {
                Text("Debug Actions").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                Button("Refresh Template Registry") {
                    Task {
                        await nativeTemplates.refresh(forceRemote: true)
                        await model.retry()
                    }
                }
                Button("Clear Template Cache") {
                    Task {
                        await nativeTemplates.clearTemplateCache()
                        await model.retry()
                    }
                }
                Button("Revalidate Template") {
                    Task {
                        await nativeTemplates.revalidate()
                        await model.retry()
                    }
                }
                Button("Download Template Again") {
                    Task {
                        if let template = model.resolution?.template {
                            await nativeTemplates.removeCachedTemplate(id: template.id)
                        }
                        await model.retry()
                    }
                }
                Button("Import Developer Template…") {
                    showDeveloperImporter = true
                }
                Button("Test Installation (ClockKit)") {
                    Task {
                        if model.requestInstallation() {
                            await model.confirmInstallation()
                        }
                    }
                }
                .disabled(model.state != .readyToInstall)
                Button("Copy Sanitized Diagnostics") {
                    if let snapshot = model.diagnostics {
                        UIPasteboard.general.string = snapshot.sanitizedJSON()
                        message = "Sanitized diagnostics copied. No tokens or account data are included."
                    }
                }
                if let snapshot = model.diagnostics {
                    ShareLink(item: snapshot.sanitizedJSON()) {
                        Label("Export Sanitized Diagnostics", systemImage: "square.and.arrow.up")
                    }
                }
            }
            .font(.footnote)

            if let message {
                Text(message).font(.caption2).foregroundStyle(.secondary)
            }
        }
        .fileImporter(
            isPresented: $showDeveloperImporter,
            allowedContentTypes: [.appleWatchFace],
            allowsMultipleSelection: false
        ) { result in
            guard case .success(let urls) = result, let url = urls.first else { return }
            Task { @MainActor in
                do {
                    _ = try await nativeTemplates.importDeveloperTemplate(from: url, presetID: presetID)
                    await model.retry()
                    message = "Developer template imported. It still needs checksum and compatibility validation."
                } catch let error as WFKError {
                    message = wfkErrorMessage(error)
                } catch {
                    message = "The developer template could not be imported."
                }
            }
        }
    }

    private func row(_ title: String, _ value: String?) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Text(title)
                .font(.caption2.weight(.semibold))
                .foregroundStyle(.secondary)
                .frame(width: 120, alignment: .leading)
            Text(value?.isEmpty == false ? value! : "—")
                .font(.caption2.monospaced())
                .textSelection(.enabled)
            Spacer(minLength: 0)
        }
    }
}
#endif
