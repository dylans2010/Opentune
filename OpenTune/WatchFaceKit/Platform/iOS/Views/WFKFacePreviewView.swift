import SwiftUI
import WatchFaceKitCore
import UIKit

/// Full preview (Stage E): live clock, artwork, complications, colors,
/// screen sizes, dimmed display and sample or real data. Always labelled as a
/// simulated preview.
struct WFKFacePreviewView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ObservedObject private var manager = WFKManager.shared
    @ObservedObject private var deviceManager = WFKDeviceManager.shared

    let design: WFKWatchFace
    let template: WFKFaceTemplate
    var artworkImage: UIImage? = nil

    @State private var appearance: WFKPreviewAppearance = .dark
    @State private var isDimmed = false
    @State private var sizeIndex = 2
    @State private var useSampleData = true
    @State private var liveSnapshot: WFKSharedSnapshot?
    @State private var artwork: UIImage?
    @State private var showInstallation = false
    @State private var didLoad = false

    private let sizes: [(label: String, size: CGSize)] = [
        ("40 mm", CGSize(width: 156, height: 190)),
        ("41 mm", CGSize(width: 162, height: 198)),
        ("45 mm", CGSize(width: 182, height: 222)),
        ("49 mm", CGSize(width: 196, height: 238)),
    ]

    /// The installation screen prepares and verifies the native template
    /// automatically. Any paired watch can open it; missing compatibility is
    /// explained there with alternatives and Watch Face Mode.
    private var canOpenInstallation: Bool {
        deviceManager.connectedWatch?.isPaired == true
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 18) {
                WFKWatchPreviewFrame(size: sizes[min(sizeIndex, sizes.count - 1)].size) {
                    WFKFaceCanvasView(
                        template: template,
                        style: design.style,
                        complications: design.complications,
                        artworkImage: artwork,
                        appearance: appearance,
                        isDimmed: isDimmed,
                        useSampleData: useSampleData,
                        liveSnapshot: liveSnapshot,
                        frozenDate: reduceMotion ? Date() : nil
                    )
                }

                VStack(alignment: .leading, spacing: 6) {
                    Label("Simulated Preview", systemImage: "eye")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                    Text("This preview is drawn by Listenify. watchOS renders native watch faces and complications itself, so colors, layout and refresh timing can differ. Complications refresh on the system's schedule, so playback details can be briefly out of date.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(12)
                .background(Color(.systemBackground), in: RoundedRectangle(cornerRadius: 12, style: .continuous))

                VStack(spacing: 12) {
                    Toggle("Dimmed Display", isOn: $isDimmed)
                    Divider()
                    Toggle("Use Sample Data", isOn: $useSampleData)
                    Divider()
                    HStack {
                        Text("Screen Size")
                        Spacer()
                        Picker("Screen Size", selection: $sizeIndex) {
                            ForEach(sizes.indices, id: \.self) { index in
                                Text(sizes[index].label).tag(index)
                            }
                        }
                        .pickerStyle(.segmented)
                        .frame(maxWidth: 220)
                    }
                    Divider()
                    Picker("Appearance", selection: $appearance) {
                        Text("Dark").tag(WFKPreviewAppearance.dark)
                        Text("Light").tag(WFKPreviewAppearance.light)
                    }
                    .pickerStyle(.segmented)
                }
                .font(.subheadline)
                .padding(14)
                .background(Color(.systemBackground), in: RoundedRectangle(cornerRadius: 14, style: .continuous))

                if canOpenInstallation {
                    Button {
                        showInstallation = true
                    } label: {
                        Label("Add to Apple Watch…", systemImage: "applewatch.radiowaves.left.and.right")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.large)
                } else {
                    Label("Connect an Apple Watch in Listenify Connect to add a native face. You can still use this design in Watch Face Mode.", systemImage: "info.circle")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 16)
            .frame(maxWidth: .infinity)
        }
        .background(Color(.systemGroupedBackground))
        .navigationTitle(design.name)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button("Done") { dismiss() }
            }
        }
        .task {
            guard !didLoad else { return }
            didLoad = true
            if artwork == nil { artwork = artworkImage }
            if artwork == nil,
               let fileName = design.style.artwork.reference?.localFileName,
               let url = manager.storage.artworkURL(fileName: fileName),
               let data = try? Data(contentsOf: url) {
                artwork = UIImage(data: data)
            }
            appearance = manager.configuration.preferences.previewAppearance == .light ? .light : .dark
            if !useSampleData {
                liveSnapshot = WFKAppIntegration.shared.previewSnapshot()
            }
        }
        .onChange(of: useSampleData) { _, useSample in
            if !useSample {
                liveSnapshot = WFKAppIntegration.shared.previewSnapshot()
            }
        }
        .sheet(isPresented: $showInstallation) {
            NavigationStack {
                WFKInstallationView(design: design)
                    .toolbar {
                        ToolbarItem(placement: .confirmationAction) {
                            Button("Done") { showInstallation = false }
                        }
                    }
            }
        }
    }
}
