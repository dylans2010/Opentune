import SwiftUI
import UniformTypeIdentifiers

// MARK: - Import & export (.listenifystyle)

struct SKImportExportView: View {
    private var manager: SKStyleManager { .shared }

    @State private var showImporter = false
    @State private var exportProfileID: String?
    @State private var exportDocument: SKStyleFileDocument?
    @State private var showExporter = false
    @State private var importResult: String?
    @State private var importIsError = false

    var body: some View {
        List {
            Section {
                Label("Styles are portable files: one .listenifystyle document holds a complete style — every category, plus any imported fonts.", systemImage: "doc.zipper")
                    .font(.footnote)
                    .foregroundStyle(AppTheme.subtle)
            }

            Section("Export") {
                ForEach(manager.profiles.filter { !$0.isArchived }) { profile in
                    Button {
                        export(profile)
                    } label: {
                        HStack {
                            RoundedRectangle(cornerRadius: 5, style: .continuous)
                                .fill(SKColorParser.color(from: profile.theme.tokens.accentHex ?? "#FF5A65"))
                                .frame(width: 22, height: 22)
                            Text(profile.name)
                                .foregroundStyle(AppTheme.primaryText)
                            Spacer()
                            Image(systemName: "square.and.arrow.up")
                                .font(.caption)
                                .foregroundStyle(AppTheme.accent)
                        }
                    }
                }
            }

            Section("Import") {
                Button {
                    showImporter = true
                } label: {
                    Label("Import a Style File…", systemImage: "square.and.arrow.down")
                }
                if let imported = SKImportExportEngine.shared.lastImportedName {
                    Label("Last imported: \(imported)", systemImage: "checkmark.circle")
                        .font(.footnote)
                        .foregroundStyle(AppTheme.subtle)
                }
                if let importResult {
                    Text(importResult)
                        .font(.footnote)
                        .foregroundStyle(importIsError ? AppTheme.destructive : AppTheme.success)
                }
            }

            Section("Sync") {
                Toggle("Sync Styles via Listenify Connect", isOn: Binding(
                    get: { manager.settings.synchronizeStyles },
                    set: { v in manager.updateSettings { $0.synchronizeStyles = v } }
                ))
                .tint(AppTheme.accent)
                if let synced = SKSynchronizationEngine.shared.lastSyncAt {
                    HStack {
                        Text("Last Synced")
                        Spacer()
                        Text(synced.formatted(date: .abbreviated, time: .shortened))
                            .foregroundStyle(AppTheme.subtle)
                    }
                }
            } footer: {
                Text("Sync carries your custom styles and rules inside the settings snapshot that already moves between your devices.")
            }
        }
        .navigationTitle("Import & Export")
        .navigationBarTitleDisplayMode(.inline)
        .fileImporter(
            isPresented: $showImporter,
            allowedContentTypes: [.listenifyStyle, .json],
            allowsMultipleSelection: true
        ) { result in
            handleImport(result)
        }
        .fileExporter(
            isPresented: $showExporter,
            document: exportDocument,
            contentType: .listenifyStyle,
            defaultFilename: exportProfileID.flatMap { manager.profile(id: $0)?.name } ?? "Style"
        ) { _ in }
    }

    private func export(_ profile: SKStyleProfile) {
        do {
            let data = try SKImportExportEngine.shared.exportData(profile: profile)
            exportProfileID = profile.id
            exportDocument = SKStyleFileDocument(data: data)
            showExporter = true
        } catch {
            importResult = error.localizedDescription
            importIsError = true
        }
    }

    private func handleImport(_ result: Result<[URL], Error>) {
        switch result {
        case let .success(urls):
            var names: [String] = []
            var errors: [String] = []
            for url in urls {
                do {
                    let profile = try SKImportExportEngine.shared.importStyle(from: url)
                    names.append(profile.name)
                } catch {
                    errors.append("\(url.lastPathComponent): \(error.localizedDescription)")
                }
            }
            if !names.isEmpty {
                importResult = "Imported \(names.joined(separator: ", "))"
                importIsError = false
                SKHapticsEngine.shared.notification(.success)
            }
            if let first = errors.first {
                importResult = first
                importIsError = true
                SKHapticsEngine.shared.notification(.error)
            }
        case let .failure(error):
            importResult = error.localizedDescription
            importIsError = true
        }
    }
}

/// Minimal FileDocument wrapper for .listenifystyle export.
struct SKStyleFileDocument: FileDocument {
    static var readableContentTypes: [UTType] { [.listenifyStyle, .json] }
    var data: Data

    init(data: Data) { self.data = data }

    init(configuration: ReadConfiguration) throws {
        data = configuration.file.regularFileContents ?? Data()
    }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: data)
    }
}

// MARK: - Accessibility customization

struct SKAccessibilityCustomizationView: View {
    private var manager: SKStyleManager { .shared }
    private var accessibility: SKAccessibilityEngine { .shared }

    var body: some View {
        List {
            Section {
                Label("System accessibility settings always win over style choices. This screen shows what StyleKit currently honors.", systemImage: "accessibility")
                    .font(.footnote)
                    .foregroundStyle(AppTheme.subtle)
            }

            Section("System Status") {
                statusRow("Reduce Motion", on: accessibility.reduceMotion)
                statusRow("Reduce Transparency", on: accessibility.reduceTransparency)
                statusRow("Increase Contrast", on: accessibility.increaseContrast)
                statusRow("VoiceOver", on: accessibility.voiceOverRunning)
            }

            Section("StyleKit Behavior") {
                Toggle("Extra Animation Reduction", isOn: Binding(
                    get: { manager.resolved.motion.reducedAnimationMode },
                    set: { v in manager.editCategory(.motion) { $0.motion.reducedAnimationMode = v } }
                ))
                Toggle("Disable Optional Animations", isOn: Binding(
                    get: { manager.resolved.motion.disableOptionalAnimations },
                    set: { v in manager.editCategory(.motion) { $0.motion.disableOptionalAnimations = v } }
                ))
                Toggle("Respect Dynamic Type", isOn: Binding(
                    get: { manager.resolved.typography.respectDynamicType },
                    set: { v in manager.editCategory(.typography) { $0.typography.respectDynamicType = v } }
                ))
                Toggle("Reduce Effects on Low Power", isOn: Binding(
                    get: { manager.settings.reduceEffectsOnLowPower },
                    set: { v in manager.updateSettings { $0.reduceEffectsOnLowPower = v } }
                ))
            }
            .tint(AppTheme.accent)

            Section("Preview With Dynamic Type") {
                let style = manager.resolved.typography
                VStack(alignment: .leading, spacing: AppSpacing.xs) {
                    Text("Song Title")
                        .font(style.songTitle.font(size: 17 * style.sizeScale))
                    Text("Artist name")
                        .font(style.artistName.font(size: 14 * style.sizeScale))
                        .foregroundStyle(AppTheme.subtle)
                    Text("A caption line that wraps to show the current body and caption typography choices.")
                        .font(style.captions.font(size: 12 * style.sizeScale))
                        .foregroundStyle(AppTheme.subtle)
                }
                .padding(.vertical, 4)
            }
        }
        .navigationTitle("Accessibility")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func statusRow(_ title: String, on: Bool) -> some View {
        HStack {
            Text(title)
            Spacer()
            Image(systemName: on ? "checkmark.circle.fill" : "circle")
                .foregroundStyle(on ? AppTheme.accent : AppTheme.subtle)
        }
        .accessibilityElement(children: .combine)
        .accessibilityValue(on ? "On" : "Off")
    }
}
