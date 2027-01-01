import SwiftUI
import WatchFaceKitCore

/// Guided workflow for an artwork-based Apple Watch face. Apple does not
/// document an API that turns an arbitrary image into a native Photos watch
/// face, so Listenify exports a finished image and guides the user through
/// Apple's own Watch app.
struct WFKPhotoFaceGuideView: View {
    @Environment(\.dismiss) private var dismiss

    let design: WFKWatchFace

    @State private var exportedURL: URL?
    @State private var isExporting = false
    @State private var message: String?
    @State private var shareItem: WFKPhotoShareItem?

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Text("Apple Watch adds art from your photo library through the Photos watch face in Apple's Watch app. Listenify cannot create that system face directly, so it prepares a finished watch-size image for you.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } header: {
                    Text("How This Works")
                }

                Section {
                    Button {
                        Task { await preparePhoto() }
                    } label: {
                        HStack(spacing: 8) {
                            if isExporting { ProgressView().controlSize(.small) }
                            Label(isExporting ? "Preparing Photo…" : "Prepare Photo for Photos Face", systemImage: "photo")
                        }
                    }
                    .disabled(isExporting)

                    if let exportedURL {
                        Button {
                            shareItem = WFKPhotoShareItem(url: exportedURL)
                        } label: {
                            Label("Share Photo…", systemImage: "square.and.arrow.up")
                        }
                        Text("In the share sheet, choose Save Image to add it to Photos. You do not need to grant Listenify photo library access.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    if let message {
                        Text(message)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                } header: {
                    Text("1. Prepare and Save the Image")
                } footer: {
                    Text("The image uses your chosen artwork, crop, brightness, contrast, blur, gradient overlay and palette. Ring/complication data is not part of this image.")
                }

                Section {
                    guideStep(1, "Open the Watch app on this iPhone, then open Face Gallery.")
                    guideStep(2, "Choose Photos, then choose the photo you saved from Listenify.")
                    guideStep(3, "Adjust the time position, color and photo framing in the Watch app.")
                    guideStep(4, "Tap Add, then choose which positions use Listenify complications in the Watch app.")
                } header: {
                    Text("2. Add the Photos Face in Apple's Watch App")
                }

                Section {
                    Label("The Photos face updates its photo from your library on Apple's schedule. It does not follow the current song automatically and does not include Listenify's Watch Face Mode controls.", systemImage: "info.circle")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Label("Only save artwork you have the right to use. Third-party album art stays on this device and is never uploaded by Listenify.", systemImage: "checkmark.shield")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .navigationTitle("Photos Face")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
            .sheet(item: $shareItem) { item in
                WFKShareSheet(
                    url: item.url,
                    title: "Share Photos Face Image",
                    message: "Choose Save Image to add it to Photos, then pick it in the Watch app's Photos face."
                )
                .onDisappear {
                    Task { await WFKManager.shared.storage.removeExportFile(at: item.url) }
                }
            }
            .onDisappear {
                if let exportedURL {
                    let url = exportedURL
                    Task { await WFKManager.shared.storage.removeExportFile(at: url) }
                }
            }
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

    private func preparePhoto() async {
        guard !isExporting else { return }
        isExporting = true
        defer { isExporting = false }
        message = nil
        do {
            exportedURL = try await WFKPhotoFaceExportManager.shared.exportPhoto(for: design)
        } catch let error as WFKError {
            message = wfkErrorMessage(error)
        } catch {
            message = "The photo could not be prepared. Try choosing artwork again."
        }
    }
}

private struct WFKPhotoShareItem: Identifiable {
    let id = UUID()
    let url: URL
}
