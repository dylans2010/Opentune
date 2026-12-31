import SwiftUI
import WatchFaceKitCore

/// Saved Listenify designs. Deleting a design here removes only the Listenify
/// configuration; it never removes anything from Apple Watch.
struct WFKMyWatchFacesView: View {
    @ObservedObject private var manager = WFKManager.shared
    @ObservedObject private var deviceManager = WFKDeviceManager.shared

    enum CompatFilter: String, CaseIterable, Identifiable {
        case all = "All Designs"
        case compatible = "Compatible with Watch"
        case inAppOnly = "In-App Only"
        case nativeReady = "Native Ready"

        var id: String { rawValue }
    }

    enum SortOption: String, CaseIterable, Identifiable {
        case modified = "Recently Modified"
        case created = "Recently Created"
        case name = "Name"

        var id: String { rawValue }
    }

    @State private var query = ""
    @State private var compatFilter: CompatFilter = .all
    @State private var categoryFilter: WFKFaceCategory?
    @State private var sort: SortOption = .modified

    @State private var editTarget: EditTarget?
    @State private var installTarget: WFKWatchFace?
    @State private var renameTarget: WFKWatchFace?
    @State private var renameText = ""
    @State private var deleteTarget: WFKWatchFace?
    @State private var shareItem: ShareItem?
    @State private var errorMessage: String?

    var body: some View {
        List {
            Section {
                Picker("Compatibility", selection: $compatFilter) {
                    ForEach(CompatFilter.allCases) { filter in
                        Text(filter.rawValue).tag(filter)
                    }
                }
                Picker("Collection", selection: $categoryFilter) {
                    Text("All Collections").tag(Optional<WFKFaceCategory>.none)
                    ForEach(WFKFaceCategory.allCases, id: \.self) { category in
                        Text(category.title).tag(Optional(category))
                    }
                }
                Picker("Sort", selection: $sort) {
                    ForEach(SortOption.allCases) { option in
                        Text(option.rawValue).tag(option)
                    }
                }
            }

            if filtered.isEmpty {
                Section {
                    ContentUnavailableView(
                        manager.designs.isEmpty ? "No Saved Watch Faces" : "No Matching Watch Faces",
                        systemImage: manager.designs.isEmpty ? "applewatch" : "line.3.horizontal.decrease.circle",
                        description: Text(manager.designs.isEmpty
                            ? "Create a watch face and save it to see it here."
                            : "Try another search, collection or compatibility filter.")
                    )
                }
            } else {
                Section {
                    ForEach(filtered) { design in
                        Button {
                            edit(design)
                        } label: {
                            designRow(design)
                        }
                        .buttonStyle(.plain)
                        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                            Button(role: .destructive) {
                                deleteTarget = design
                            } label: {
                                Label("Delete", systemImage: "trash")
                            }
                            Button {
                                toggleFavorite(design)
                            } label: {
                                Label(design.isFavorite ? "Unfavorite" : "Favorite", systemImage: design.isFavorite ? "star.slash" : "star")
                            }
                            .tint(.yellow)
                        }
                        .swipeActions(edge: .leading, allowsFullSwipe: false) {
                            Button {
                                edit(design)
                            } label: {
                                Label("Edit", systemImage: "pencil")
                            }
                            .tint(.accentColor)
                        }
                        .contextMenu {
                            Button { edit(design) } label: { Label("Edit", systemImage: "pencil") }
                            Button { beginRename(design) } label: { Label("Rename", systemImage: "text.cursor") }
                            Button { duplicate(design) } label: { Label("Duplicate", systemImage: "plus.square.on.square") }
                            Button { toggleFavorite(design) } label: {
                                Label(design.isFavorite ? "Remove Favorite" : "Favorite", systemImage: design.isFavorite ? "star.slash" : "star")
                            }
                            Button { shareDesign(design) } label: { Label("Share Design", systemImage: "square.and.arrow.up") }
                            if canShareNative(design) {
                                Button { shareNative(design) } label: { Label("Share Native Template", systemImage: "applewatch.radiowaves.left.and.right") }
                            }
                            Button { installTarget = design } label: { Label("Add to Apple Watch…", systemImage: "applewatch") }
                            Divider()
                            Button(role: .destructive) { deleteTarget = design } label: { Label("Delete", systemImage: "trash") }
                        }
                    }
                } footer: {
                    Text("Deleting a Listenify design removes it from My Watch Faces and synced devices. It does not remove any watch face already added to your Apple Watch.")
                }
            }
        }
        .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .automatic), prompt: "Search by name")
        .navigationTitle("My Watch Faces")
        .navigationBarTitleDisplayMode(.inline)
        .sheet(item: $editTarget) { target in
            WFKFaceEditorSheet(template: target.template, design: target.design)
        }
        .sheet(item: $installTarget) { design in
            NavigationStack {
                WFKInstallationView(design: design)
                    .toolbar {
                        ToolbarItem(placement: .confirmationAction) {
                            Button("Done") { installTarget = nil }
                        }
                    }
            }
        }
        .sheet(item: $shareItem) { item in
            WFKShareSheet(url: item.url, title: item.title, message: item.message)
                .onDisappear {
                    Task { await WFKExportManager.shared.discardExport(at: item.url) }
                }
        }
        .alert(
            "Rename Watch Face",
            isPresented: Binding(
                get: { renameTarget != nil },
                set: { if !$0 { renameTarget = nil } }
            )
        ) {
            TextField("Name", text: $renameText)
            Button("Save") {
                if let target = renameTarget {
                    rename(target, to: renameText)
                }
                renameTarget = nil
            }
            Button("Cancel", role: .cancel) { renameTarget = nil }
        } message: {
            Text("Names can have up to \(WFKConstants.maxDesignNameLength) characters.")
        }
        .confirmationDialog(
            "Delete “\(deleteTarget?.name ?? "Watch Face")”?",
            isPresented: Binding(
                get: { deleteTarget != nil },
                set: { if !$0 { deleteTarget = nil } }
            ),
            titleVisibility: .visible
        ) {
            Button("Delete Listenify Configuration", role: .destructive) {
                if let target = deleteTarget {
                    delete(target)
                }
                deleteTarget = nil
            }
            Button("Cancel", role: .cancel) { deleteTarget = nil }
        } message: {
            Text("This removes the Listenify configuration from My Watch Faces and your synced devices. It does not remove any watch face already added to your Apple Watch.")
        }
        .alert(
            "Watch Faces",
            isPresented: Binding(
                get: { errorMessage != nil },
                set: { if !$0 { errorMessage = nil } }
            )
        ) {
            Button("OK") { errorMessage = nil }
        } message: {
            Text(errorMessage ?? "")
        }
    }

    private func designRow(_ design: WFKWatchFace) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 8) {
                Text(design.name)
                    .font(.body.weight(.semibold))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                if design.isFavorite {
                    Image(systemName: "star.fill")
                        .font(.caption)
                        .foregroundStyle(.yellow)
                        .accessibilityLabel("Favorite")
                }
                Spacer(minLength: 0)
                WFKStatusBadge(
                    text: design.compatibility.renderingMode == .nativeSystemFace ? "Native Ready" : "In-App",
                    tint: design.compatibility.renderingMode == .nativeSystemFace ? .green : .secondary
                )
            }
            Text("\(design.displayTemplateName) · \(design.modifiedAt.formatted(date: .abbreviated, time: .shortened))")
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)
            HStack(spacing: 4) {
                Image(systemName: syncIcon(design.syncState))
                    .font(.caption2)
                    .accessibilityHidden(true)
                Text(design.syncState.title).font(.caption2)
                if let category = manager.template(id: design.templateID)?.category.title {
                    Text("· \(category)").font(.caption2)
                }
            }
            .foregroundStyle(.tertiary)
        }
        .padding(.vertical, 2)
        .contentShape(Rectangle())
    }

    private func syncIcon(_ state: WFKDesignSyncState) -> String {
        switch state {
        case .synced: return "checkmark.icloud.fill"
        case .pending: return "clock"
        case .failed: return "exclamationmark.icloud"
        case .localOnly: return "iphone"
        }
    }

    private var filtered: [WFKWatchFace] {
        var list = manager.designs
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if !needle.isEmpty {
            list = list.filter {
                $0.name.lowercased().contains(needle) || $0.displayTemplateName.lowercased().contains(needle)
            }
        }
        if let categoryFilter {
            list = list.filter { manager.template(id: $0.templateID)?.category == categoryFilter }
        }
        switch compatFilter {
        case .all:
            break
        case .compatible:
            if let device = deviceManager.connectedWatch {
                list = list.filter { design in
                    guard let template = manager.template(id: design.templateID) else { return false }
                    return WFKCompatibilityEngine.evaluate(template: template, device: device).isCompatible
                }
            }
        case .inAppOnly:
            list = list.filter { $0.compatibility.renderingMode == .inAppSimulated }
        case .nativeReady:
            list = list.filter { design in
                design.compatibility.renderingMode == .nativeSystemFace
                    && manager.template(id: design.templateID)?.nativeCapability.isValidated == true
            }
        }
        switch sort {
        case .modified:
            list.sort { $0.modifiedAt > $1.modifiedAt }
        case .created:
            list.sort { $0.createdAt > $1.createdAt }
        case .name:
            list.sort { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        }
        return list
    }

    private func canShareNative(_ design: WFKWatchFace) -> Bool {
        manager.templateEngine.nativeDescriptor(for: manager.template(id: design.templateID) ?? WFKTemplateEngine().templates[0]) != nil
    }

    private func edit(_ design: WFKWatchFace) {
        guard let template = manager.template(id: design.templateID) else {
            errorMessage = "This design uses a template that is not available in this version of Listenify."
            return
        }
        editTarget = EditTarget(template: template, design: design)
    }

    private func beginRename(_ design: WFKWatchFace) {
        renameText = design.name
        renameTarget = design
    }

    private func rename(_ design: WFKWatchFace, to name: String) {
        Task {
            do {
                _ = try await manager.rename(id: design.id, to: name)
            } catch let error as WFKError {
                errorMessage = wfkErrorMessage(error)
            } catch {
                errorMessage = "The watch face could not be renamed."
            }
        }
    }

    private func duplicate(_ design: WFKWatchFace) {
        Task {
            do {
                _ = try await manager.duplicate(id: design.id)
            } catch let error as WFKError {
                errorMessage = wfkErrorMessage(error)
            } catch {
                errorMessage = "The watch face could not be duplicated."
            }
        }
    }

    private func toggleFavorite(_ design: WFKWatchFace) {
        Task {
            do {
                _ = try await manager.toggleFavorite(id: design.id)
            } catch let error as WFKError {
                errorMessage = wfkErrorMessage(error)
            } catch {
                errorMessage = "The favorite could not be changed."
            }
        }
    }

    private func delete(_ design: WFKWatchFace) {
        Task {
            do {
                try await manager.delete(id: design.id)
            } catch let error as WFKError {
                errorMessage = wfkErrorMessage(error)
            } catch {
                errorMessage = "The watch face could not be deleted."
            }
        }
    }

    private func shareDesign(_ design: WFKWatchFace) {
        Task {
            do {
                let url = try await WFKExportManager.shared.exportDesign(design)
                shareItem = ShareItem(
                    url: url,
                    title: "Share Listenify Watch Face Design",
                    message: "This .listenifyface file can be imported and customized by another Listenify user."
                )
            } catch let error as WFKError {
                errorMessage = wfkErrorMessage(error)
            } catch {
                errorMessage = "The design could not be exported."
            }
        }
    }

    private func shareNative(_ design: WFKWatchFace) {
        Task {
            guard let template = manager.template(id: design.templateID),
                  let descriptor = manager.templateEngine.nativeDescriptor(for: template) else {
                errorMessage = "No validated native template is available for this preset."
                return
            }
            do {
                let url = try await WFKExportManager.shared.exportNativeFace(id: descriptor.id, designName: design.name)
                shareItem = ShareItem(
                    url: url,
                    title: "Share Native Watch Face Template",
                    message: "This is a validated .watchface package. Apple Watch can open it to add the face."
                )
            } catch let error as WFKError {
                errorMessage = wfkErrorMessage(error)
            } catch {
                errorMessage = "The template could not be prepared for sharing."
            }
        }
    }
}

private struct EditTarget: Identifiable {
    let id = UUID()
    let template: WFKFaceTemplate
    let design: WFKWatchFace
}

private struct ShareItem: Identifiable {
    let id = UUID()
    let url: URL
    let title: String
    let message: String
}
