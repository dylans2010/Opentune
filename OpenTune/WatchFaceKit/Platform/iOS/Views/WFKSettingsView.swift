import SwiftUI
import WatchFaceKitCore

/// Watch Face Settings. Every switch maps to a real behavior implemented in
/// WatchFaceKit; nothing is stored for appearance alone.
struct WFKSettingsView: View {
    @ObservedObject private var manager = WFKManager.shared
    @ObservedObject private var templateDistribution = WFKTemplateDistributionManager.shared

    @State private var cacheBytes: Int64 = 0
    @State private var templateCacheBytes: Int64 = 0
    @State private var statusMessage: String?
    @State private var isClearing = false

    var body: some View {
        Form {
            Section {
                Toggle("Automatic Artwork Color Extraction", isOn: binding(\.automaticArtworkColorExtraction))
                Toggle("Prefer Offline Artwork", isOn: binding(\.preferOfflineArtwork))
            } header: {
                Text("Artwork & Colors")
            } footer: {
                Text("Extraction runs on this device when you choose artwork. It never sends images to a server. Prefer Offline Artwork uses music already downloaded on this iPhone first when choosing automatic artwork.")
            }

            Section {
                Toggle("Sync Saved Designs", isOn: binding(\.syncSavedDesigns))
                Toggle("Sync Artwork Assets", isOn: binding(\.syncArtworkAssets))
            } header: {
                Text("Apple Watch Sync")
            } footer: {
                Text("Designs, privacy and favorite presets sync over Listenify Connect's existing Apple Watch connection. The watch keeps using its cached designs when the iPhone is unavailable, and changes are queued until it reconnects.")
            }

            Section {
                Toggle("Personalized Recommendations", isOn: binding(\.personalizedRecommendations))
            } footer: {
                Text("Uses your library, play counts and saved faces on this iPhone. No listening data leaves the device, and no external AI service is used.")
            }

            Section {
                Picker(
                    "Complication Privacy",
                    selection: Binding(
                        get: { manager.configuration.preferences.complicationPrivacy },
                        set: { newValue in
                            Task { await manager.updateConfiguration { $0.preferences.complicationPrivacy = newValue } }
                        }
                    )
                ) {
                    ForEach(WFKComplicationPrivacy.allCases, id: \.self) { privacy in
                        Text(privacy.title).tag(privacy)
                    }
                }
                Text(manager.configuration.preferences.complicationPrivacy.detail)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } header: {
                Text("Complication Privacy")
            }

            Section {
                Picker(
                    "Preview Appearance",
                    selection: Binding(
                        get: { manager.configuration.preferences.previewAppearance },
                        set: { newValue in
                            Task { await manager.updateConfiguration { $0.preferences.previewAppearance = newValue } }
                        }
                    )
                ) {
                    ForEach(WFKPreviewAppearance.allCases, id: \.self) { appearance in
                        Text(appearance.title).tag(appearance)
                    }
                }
                Toggle("Reduce Preview Animations", isOn: binding(\.reducePreviewAnimations))
            } header: {
                Text("Preview")
            } footer: {
                Text("Reduce Preview Animations freezes the editor clock. Listenify also follows the system Reduce Motion accessibility setting.")
            }

            Section {
                LabeledContent("Watch Face Cache", value: ByteCountFormatter.string(fromByteCount: cacheBytes, countStyle: .file))
                LabeledContent("Downloaded Watch Face Templates", value: ByteCountFormatter.string(fromByteCount: templateCacheBytes, countStyle: .file))
                Button {
                    Task { await clearCache() }
                } label: {
                    HStack(spacing: 8) {
                        if isClearing { ProgressView().controlSize(.small) }
                        Text("Clear Watch Face Cache")
                    }
                }
                .disabled(isClearing)
                Button("Reset Editor Preferences", role: .destructive) {
                    Task {
                        await manager.resetEditorPreferences()
                        statusMessage = "Editor preferences were reset. Saved watch faces and favorite presets were not changed."
                    }
                }
            } header: {
                Text("Storage")
            } footer: {
                Text("Clearing the cache removes cached previews, exports, App Group copies of prepared artwork and downloaded watch face templates. Saved designs, their artwork, imported templates and anything installed on Apple Watch are kept. Templates download again automatically when needed.")
            }

            Section {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Adding a native watch face").font(.subheadline.weight(.semibold))
                    Text("1. Open Create Watch Face, choose a design and save it.\n2. Open My Watch Faces, choose the design and select Add to Apple Watch.\n3. Listenify finds the validated template for this preset, downloads it automatically when needed and verifies its checksum.\n4. Tap Add to Apple Watch, confirm, then confirm Apple's own prompt on your Apple Watch.\n5. Check the Watch Face Gallery or the Watch app to see the added face.")
                    Text("For artwork-based faces, use Create a Photos Face from This Design on the Add to Apple Watch screen. Listenify prepares a watch-size image and guides you through Apple's Watch app Photos face; Apple does not provide an API to create that system face directly.")
                    Text("Listenify cannot list, delete, activate or modify installed system watch faces. Presets without a compatible native template stay Listenify in-app designs and work in Watch Face Mode and complications, including on Apple Watch SE models without Always-On Display.")
                    Text("Distribution note: native templates must be legitimate .watchface packages exported through Apple's Watch app. Faces that include Listenify complications are accepted by Apple only from TestFlight or App Store builds of Listenify. Listenify does not bypass that requirement and never fabricates watch face files.")
                }
                .font(.caption)
                .foregroundStyle(.secondary)
            } header: {
                Text("Installation Help")
            }

            if let statusMessage {
                Section {
                    Text(statusMessage).font(.caption).foregroundStyle(.secondary)
                }
            }
        }
        .navigationTitle("Watch Face Settings")
        .navigationBarTitleDisplayMode(.inline)
        .task {
            cacheBytes = await manager.cacheUsage()
            templateCacheBytes = await templateDistribution.cacheUsage()
        }
    }

    private func binding<T>(_ keyPath: WritableKeyPath<WFKEditorPreferences, T>) -> Binding<T> {
        Binding(
            get: { manager.configuration.preferences[keyPath: keyPath] },
            set: { newValue in
                Task { await manager.updateConfiguration { $0.preferences[keyPath: keyPath] = newValue } }
            }
        )
    }

    private func clearCache() async {
        guard !isClearing else { return }
        isClearing = true
        defer { isClearing = false }
        let freed = await manager.clearCaches()
        cacheBytes = await manager.cacheUsage()
        templateCacheBytes = await templateDistribution.cacheUsage()
        statusMessage = "Cleared \(ByteCountFormatter.string(fromByteCount: freed, countStyle: .file)) of preview cache and downloaded templates."
    }
}
