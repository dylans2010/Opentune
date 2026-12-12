import SwiftUI
import UniformTypeIdentifiers

// MARK: - Layout customization

struct SKLayoutCustomizationView: View {
    private var manager: SKStyleManager { .shared }

    private var layout: Binding<SKLayoutStyle> {
        Binding(
            get: { manager.resolved.layout },
            set: { v in manager.editCategory(.layout) { $0.layout = v } }
        )
    }

    var body: some View {
        SKCategoryScreen(category: .layout) {
            Section("Home Sections") {
                ForEach(SKHomeSection.allCases) { section in
                    let hidden = layout.wrappedValue.hiddenHomeSections.contains(section)
                    Toggle(section.displayName, isOn: Binding(
                        get: { !hidden },
                        set: { visible in
                            var hidden = layout.wrappedValue.hiddenHomeSections
                            if visible { hidden.removeAll { $0 == section } } else if !hidden.contains(section) { hidden.append(section) }
                            layout.wrappedValue.hiddenHomeSections = hidden
                        }
                    ))
                }
                .tint(AppTheme.accent)

                Picker("Card Size", selection: layout.homeCardSize) {
                    ForEach(SKCardSize.allCases) { s in
                        Text(s.displayName).tag(s)
                    }
                }
            }

            Section("Library") {
                Picker("Presentation", selection: layout.libraryPresentation) {
                    ForEach(SKLibraryPresentation.allCases) { p in
                        Text(p.displayName).tag(p)
                    }
                }
                if layout.wrappedValue.libraryPresentation == .grid {
                    Stepper("Columns: \(layout.wrappedValue.gridColumns)", value: Binding(
                        get: { layout.wrappedValue.gridColumns },
                        set: { layout.wrappedValue.gridColumns = $0 }
                    ), in: 2...5)
                } else {
                    SKSliderRow(title: "Row Height", value: layout.libraryRowHeight, range: 0.7...1.4)
                }
                Toggle("Artwork in Rows", isOn: layout.libraryArtworkVisible)
                if layout.wrappedValue.libraryArtworkVisible {
                    SKSliderRow(title: "Artwork Size", value: layout.libraryArtworkSize, range: 0.7...1.4)
                }
                Toggle("Song Metadata", isOn: layout.showMetadata)
            }
            .tint(AppTheme.accent)

            Section("Chrome") {
                Toggle("Tab Labels", isOn: layout.showTabLabels)
                Toggle("Compact Mini Player", isOn: layout.compactMiniPlayer)
                SKSliderRow(title: "Interface Density", value: layout.densityScale, range: 0.8...1.2)
            }
            .tint(AppTheme.accent)
        }
    }
}

// MARK: - Typography customization

struct SKTypographyCustomizationView: View {
    private var manager: SKStyleManager { .shared }

    @State private var showFontImporter = false
    @State private var importError: String?

    private static let fontContentTypes: [UTType] = [
        .font,
        UTType(filenameExtension: "ttf"),
        UTType(filenameExtension: "otf"),
        UTType(filenameExtension: "ttc"),
    ].compactMap { $0 }

    private var typography: Binding<SKTypographyStyle> {
        Binding(
            get: { manager.resolved.typography },
            set: { v in manager.editCategory(.typography) { $0.typography = v } }
        )
    }

    var body: some View {
        SKCategoryScreen(category: .typography) {
            Section {
                SKSliderRow(title: "Global Size Scale", value: typography.sizeScale, range: 0.8...1.3)
                Toggle("Respect Dynamic Type", isOn: typography.respectDynamicType)
                    .tint(AppTheme.accent)
            }

            Section("Roles") {
                ForEach(SKTypeRole.allCases) { role in
                    SKTextStyleEditor(title: role.displayName, style: roleBinding(role))
                }
            }

            Section {
                Button {
                    showFontImporter = true
                } label: {
                    Label("Import Font…", systemImage: "plus.square")
                }

                let fonts = typography.wrappedValue.customFonts
                if !fonts.isEmpty {
                    ForEach(fonts) { font in
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(font.displayName)
                                Text(font.postScriptName)
                                    .font(.caption2)
                                    .foregroundStyle(AppTheme.subtle)
                            }
                            Spacer()
                            Text("Aa")
                                .font(.custom(font.postScriptName, size: 20))
                        }
                    }
                    .onDelete { indexSet in
                        for index in indexSet {
                            let font = fonts[index]
                            SKTypographyEngine.shared.removeFont(font)
                            var updated = typography.wrappedValue.customFonts
                            updated.removeAll { $0.id == font.id }
                            typography.wrappedValue.customFonts = updated
                        }
                    }
                }
            } header: {
                Text("Imported Fonts")
            } footer: {
                if let importError {
                    Text(importError)
                        .foregroundStyle(AppTheme.destructive)
                } else {
                    Text("Fonts install into the app only — they export inside .listenifystyle files.")
                }
            }
        }
        .fileImporter(
            isPresented: $showFontImporter,
            allowedContentTypes: Self.fontContentTypes,
            allowsMultipleSelection: true
        ) { result in
            switch result {
            case let .success(urls):
                importError = nil
                for url in urls {
                    do {
                        let font = try SKTypographyEngine.shared.importFont(from: url)
                        var fonts = typography.wrappedValue.customFonts
                        if !fonts.contains(font) { fonts.append(font) }
                        typography.wrappedValue.customFonts = fonts
                    } catch {
                        importError = error.localizedDescription
                    }
                }
            case let .failure(error):
                importError = error.localizedDescription
            }
        }
    }

    private func roleBinding(_ role: SKTypeRole) -> Binding<SKTextStyle> {
        switch role {
        case .base: return typography.base
        case .headings: return typography.headings
        case .body: return typography.body
        case .captions: return typography.captions
        case .songTitle: return typography.songTitle
        case .artistName: return typography.artistName
        case .playlistTitle: return typography.playlistTitle
        case .navigationTitle: return typography.navigationTitle
        case .numeric: return typography.numeric
        }
    }
}
