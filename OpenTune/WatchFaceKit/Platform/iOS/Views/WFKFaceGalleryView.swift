import SwiftUI
import WatchFaceKitCore
import UIKit

/// Browsable template catalogue with category filters, search, live previews
/// and compatibility filtering for the connected Apple Watch.
///
/// Used as a stage inside `WFKCreateWatchFaceView` (when `onSelect` is set)
/// and as a standalone sheet for Browse Collections / Featured faces.
struct WFKFaceGalleryView: View {
    @ObservedObject private var manager = WFKManager.shared
    @ObservedObject private var deviceManager = WFKDeviceManager.shared

    var title: String = "Watch Faces"
    var initialCategory: WFKFaceCategory? = nil
    var initialCollectionID: String? = nil
    var onSelect: ((WFKFaceTemplate) -> Void)? = nil

    @State private var query = ""
    @State private var category: WFKFaceCategory? = nil
    @State private var didApplyInitial = false
    @State private var selectedTemplate: WFKFaceTemplate?
    @State private var previewTemplate: WFKFaceTemplate?

    private var engine: WFKTemplateEngine { manager.templateEngine }
    private var device: WFKDeviceProfile? { deviceManager.connectedWatch }

    private var templates: [WFKFaceTemplate] {
        var list: [WFKFaceTemplate]
        if let collectionID = initialCollectionID,
           let collection = engine.collections.first(where: { $0.id == collectionID }) {
            list = engine.templates(ids: collection.templateIDs)
        } else {
            list = engine.templates
        }
        list = WFKCompatibilityEngine.availableTemplates(list, for: device)
        if let category {
            list = list.filter { $0.category == category }
        }
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if !needle.isEmpty {
            list = list.filter { template in
                template.displayName.lowercased().contains(needle)
                    || template.summary.lowercased().contains(needle)
                    || template.category.title.lowercased().contains(needle)
                    || template.keywords.contains { $0.lowercased().contains(needle) }
            }
        }
        return list
    }

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 14) {
                if initialCollectionID == nil {
                    categoryPicker
                } else if let collectionID = initialCollectionID,
                          let collection = engine.collections.first(where: { $0.id == collectionID }) {
                    Text(collection.subtitle)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                if templates.isEmpty {
                    ContentUnavailableView(
                        "No Templates",
                        systemImage: "applewatch",
                        description: Text(emptyMessage)
                    )
                    .padding(.top, 24)
                } else {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 154), spacing: 14)], spacing: 16) {
                        ForEach(templates) { template in
                            WFKGalleryCard(
                                template: template,
                                isFavorite: manager.configuration.favoriteTemplateIDs.contains(template.id),
                                onPreview: { previewTemplate = template },
                                onFavorite: { toggleFavorite(template) }
                            )
                            .onTapGesture { choose(template) }
                            .contextMenu {
                                Button { choose(template) } label: {
                                    Label("Customize", systemImage: "slider.horizontal.3")
                                }
                                Button { previewTemplate = template } label: {
                                    Label("Preview", systemImage: "eye")
                                }
                                Button { toggleFavorite(template) } label: {
                                    Label(
                                        manager.configuration.favoriteTemplateIDs.contains(template.id) ? "Remove Favorite" : "Favorite Preset",
                                        systemImage: "star"
                                    )
                                }
                            }
                            .accessibilityElement(children: .combine)
                            .accessibilityAddTraits(.isButton)
                            .accessibilityHint("Opens this template in the editor")
                        }
                    }
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
        }
        .navigationTitle(title)
        .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .automatic), prompt: "Search templates")
        .onAppear {
            guard !didApplyInitial else { return }
            didApplyInitial = true
            if let initialCategory { category = initialCategory }
        }
        .sheet(item: $previewTemplate) { template in
            NavigationStack {
                WFKFacePreviewView(design: previewDesign(for: template), template: template)
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) {
                            Button("Close") { previewTemplate = nil }
                        }
                    }
            }
        }
        .sheet(item: $selectedTemplate) { template in
            WFKCreateWatchFaceView(initialTemplate: template)
        }
    }

    private var emptyMessage: String {
        if !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return "No template matches “\(query)”."
        }
        if device != nil {
            return "No template in this collection is compatible with the connected Apple Watch."
        }
        return "No templates are available in this collection."
    }

    private var categoryPicker: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                categoryChip(title: "All", symbol: "square.grid.2x2", selected: category == nil) {
                    category = nil
                }
                ForEach(WFKFaceCategory.allCases, id: \.self) { item in
                    categoryChip(title: item.title, symbol: item.symbol, selected: category == item) {
                        category = category == item ? nil : item
                    }
                }
            }
            .padding(.vertical, 2)
        }
    }

    private func categoryChip(title: String, symbol: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: symbol)
                .font(.caption.weight(.semibold))
                .padding(.horizontal, 12)
                .padding(.vertical, 7)
                .background(selected ? Color.accentColor : Color(.secondarySystemFill), in: Capsule())
                .foregroundStyle(selected ? Color.white : Color.primary)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func previewDesign(for template: WFKFaceTemplate) -> WFKWatchFace {
        WFKWatchFace(
            name: template.displayName,
            templateID: template.id,
            style: template.preview.style,
            complications: WFKFaceDefaults.complications(for: template)
        )
    }

    private func choose(_ template: WFKFaceTemplate) {
        if let onSelect {
            onSelect(template)
        } else {
            selectedTemplate = template
        }
    }

    private func toggleFavorite(_ template: WFKFaceTemplate) {
        let isFavorite = manager.configuration.favoriteTemplateIDs.contains(template.id)
        Task { await manager.setFavoriteTemplate(template.id, isFavorite: !isFavorite) }
    }
}

private struct WFKGalleryCard: View {
    let template: WFKFaceTemplate
    let isFavorite: Bool
    let onPreview: () -> Void
    let onFavorite: () -> Void

    @State private var image: UIImage?

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ZStack(alignment: .topTrailing) {
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .fill(Color(.secondarySystemGroupedBackground))
                if let image {
                    Image(uiImage: image)
                        .resizable()
                        .scaledToFit()
                        .padding(8)
                        .accessibilityHidden(true)
                } else {
                    RoundedRectangle(cornerRadius: 18, style: .continuous)
                        .fill(
                            LinearGradient(
                                colors: [
                                    template.preview.style.palette.primary.color.opacity(0.7),
                                    template.preview.style.palette.background.color,
                                ],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                        )
                    Image(systemName: template.category.symbol)
                        .font(.title2)
                        .foregroundStyle(.white.opacity(0.85))
                        .accessibilityHidden(true)
                }
                if isFavorite {
                    Image(systemName: "star.fill")
                        .font(.caption)
                        .foregroundStyle(.yellow)
                        .padding(6)
                        .background(.ultraThinMaterial, in: Circle())
                        .padding(6)
                        .accessibilityLabel("Favorite preset")
                }
            }
            .aspectRatio(0.9, contentMode: .fit)
            .task(id: template.id) {
                guard image == nil else { return }
                image = await WFKPreviewEngine.shared.thumbnail(
                    for: template,
                    dark: true,
                    size: CGSize(width: 180, height: 216)
                )
            }

            Text(template.displayName)
                .font(.subheadline.weight(.semibold))
                .lineLimit(1)
            HStack(spacing: 6) {
                if template.nativeCapability.isValidated {
                    WFKStatusBadge(text: "Native Ready", systemImage: "checkmark.seal.fill", tint: .green)
                } else {
                    WFKStatusBadge(text: "In-App", systemImage: "applewatch", tint: .secondary)
                }
                Spacer(minLength: 0)
                Button(action: onPreview) {
                    Image(systemName: "eye")
                        .font(.footnote.weight(.semibold))
                        .padding(6)
                }
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
                .accessibilityLabel("Preview \(template.displayName)")
            }
        }
        .contentShape(Rectangle())
    }
}
