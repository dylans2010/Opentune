import SwiftUI

// MARK: - Core Customization (StyleKit root interface)

struct SKCoreCustomizationView: View {
    private var manager: SKStyleManager { .shared }
    private var profileManager: SKProfileManager { .shared }

    @State private var searchText = ""
    @State private var showResetConfirm = false
    @State private var showRename = false
    @State private var renameText = ""

    private struct Destination: Identifiable {
        let id: SKDestination
        let title: String
        let subtitle: String
        let icon: String
        let advanced: Bool
    }

    private let destinations: [Destination] = [
        .init(id: .lyricsCustomization, title: "Lyrics", subtitle: "Styles, colors, animation, translation", icon: "text.quote", advanced: false),
        .init(id: .playerCustomization, title: "Now Playing", subtitle: "Layouts, artwork, controls", icon: "play.rectangle", advanced: false),
        .init(id: .themeCustomization, title: "App Themes", subtitle: "Accent, colors, materials", icon: "paintpalette", advanced: false),
        .init(id: .artworkCustomization, title: "Artwork", subtitle: "Backdrop, filters, motion", icon: "photo.artframe", advanced: false),
        .init(id: .layoutCustomization, title: "Layouts", subtitle: "Home, library, navigation", icon: "rectangle.3.group", advanced: false),
        .init(id: .typographyCustomization, title: "Typography", subtitle: "Fonts, sizes, weights", icon: "textformat", advanced: false),
        .init(id: .motionCustomization, title: "Motion & Animations", subtitle: "Speed, springs, transitions", icon: "wand.and.sparkles", advanced: false),
        .init(id: .shaderCustomization, title: "Shaders & Effects", subtitle: "Layered visual effects", icon: "sparkles", advanced: true),
        .init(id: .hapticsCustomization, title: "Haptics", subtitle: "Feedback strength and actions", icon: "waveform", advanced: false),
        .init(id: .audioExperienceCustomization, title: "Audio Experience", subtitle: "EQ, spatial, playback audio", icon: "waveform.and.mic", advanced: false),
        .init(id: .componentCustomization, title: "Components", subtitle: "Cards, buttons, controls", icon: "switch.2", advanced: true),
        .init(id: .myStyles, title: "My Styles", subtitle: "Saved and favorite styles", icon: "rectangle.stack", advanced: false),
        .init(id: .adaptiveStyles, title: "Adaptive Styles", subtitle: "Context-based style switching", icon: "circle.hexagongrid", advanced: true),
        .init(id: .styleAutomation, title: "Style Automation", subtitle: "Rules, schedules, overrides", icon: "clock.arrow.2.circlepath", advanced: true),
        .init(id: .importExport, title: "Import & Export", subtitle: ".listenifystyle files", icon: "square.and.arrow.up.on.square", advanced: true),
        .init(id: .accessibilityCustomization, title: "Accessibility", subtitle: "Motion, contrast, Dynamic Type", icon: "accessibility", advanced: false),
    ]

    private var filteredDestinations: [Destination] {
        let query = searchText.trimmingCharacters(in: .whitespaces)
        let visible = manager.settings.advancedMode ? destinations : destinations.filter { !$0.advanced }
        guard !query.isEmpty else { return visible }
        return visible.filter {
            $0.title.localizedCaseInsensitiveContains(query)
                || $0.subtitle.localizedCaseInsensitiveContains(query)
        }
    }

    var body: some View {
        List {
            activeStyleSection
            if searchText.isEmpty {
                recentsSection
            }
            destinationsSection
            toolsSection
            resetSection
        }
        .navigationTitle("Core Customization")
        .navigationBarTitleDisplayMode(.inline)
        .searchable(text: $searchText, placement: .navigationBarDrawer(displayMode: .automatic), prompt: "Search settings")
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                Button {
                    manager.undo()
                } label: {
                    Image(systemName: "arrow.uturn.backward")
                }
                .disabled(!manager.canUndo)
                .accessibilityLabel("Undo")

                Button {
                    manager.redo()
                } label: {
                    Image(systemName: "arrow.uturn.forward")
                }
                .disabled(!manager.canRedo)
                .accessibilityLabel("Redo")
            }
        }
        .confirmationDialog("Reset Core Customization?", isPresented: $showResetConfirm, titleVisibility: .visible) {
            Button("Reset Active Style", role: .destructive) {
                manager.resetAll()
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Restores every category of the active style to defaults. Your saved styles are kept.")
        }
        .alert("Rename Style", isPresented: $showRename) {
            TextField("Style name", text: $renameText)
            Button("Save") {
                if let id = manager.document.activeProfileID, !renameText.isEmpty {
                    manager.renameProfile(id: id, to: renameText)
                }
            }
            Button("Cancel", role: .cancel) {}
        }
    }

    // MARK: Sections

    private var activeStyleSection: some View {
        Section {
            if let profile = manager.activeProfile {
                VStack(alignment: .leading, spacing: AppSpacing.sm) {
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Active Style")
                                .font(.caption)
                                .foregroundStyle(AppTheme.subtle)
                            Text(profile.name)
                                .font(.headline)
                        }
                        Spacer()
                        if let rule = SKAdaptiveEngine.shared.activeRule {
                            Label(rule.name, systemImage: "bolt.fill")
                                .font(.caption2.weight(.medium))
                                .foregroundStyle(AppTheme.accent)
                        }
                        Menu {
                            Button("Rename…") {
                                renameText = profile.name
                                showRename = true
                            }
                            Button("Duplicate") {
                                _ = manager.duplicateProfile(id: profile.id)
                            }
                            Button(profile.isFavorite ? "Remove Favorite" : "Favorite") {
                                manager.setFavorite(!profile.isFavorite, profileID: profile.id)
                            }
                        } label: {
                            Image(systemName: "ellipsis.circle")
                                .font(.title3)
                                .foregroundStyle(AppTheme.accent)
                        }
                    }

                    SKLyricsPreviewCard(style: manager.resolved.lyrics)
                        .frame(height: 148)
                        .clipShape(RoundedRectangle(cornerRadius: AppRadius.md, style: .continuous))

                    if !manager.resolved.categorySources.isEmpty {
                        let detail = manager.resolved.categorySources
                            .map { "\($0.key.displayName): \($0.value)" }
                            .joined(separator: " · ")
                        Text(detail)
                            .font(.caption2)
                            .foregroundStyle(AppTheme.subtle)
                    }
                }
                .padding(.vertical, AppSpacing.xs)
            }
        } header: {
            HStack {
                Text("Now Playing Style")
                Spacer()
                Toggle("Advanced", isOn: Binding(
                    get: { manager.settings.advancedMode },
                    set: { v in manager.updateSettings { $0.advancedMode = v } }
                ))
                .font(.caption)
                .tint(AppTheme.accent)
                .fixedSize()
            }
        }
    }

    @ViewBuilder
    private var recentsSection: some View {
        let recents = manager.recentProfiles.filter { $0.id != manager.document.activeProfileID }
        let favorites = manager.favoriteProfiles
        if !recents.isEmpty || !favorites.isEmpty {
            Section("Recent & Favorite") {
                ForEach(recents.prefix(3)) { profile in
                    profileRow(profile, label: "Recent")
                }
                ForEach(favorites.prefix(3)) { profile in
                    profileRow(profile, label: "Favorite")
                }
            }
        }
    }

    private func profileRow(_ profile: SKStyleProfile, label: String) -> some View {
        Button {
            manager.applyProfile(id: profile.id)
        } label: {
            HStack(spacing: AppSpacing.sm) {
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(SKColorParser.color(from: profile.theme.tokens.accentHex ?? "#FF5A65"))
                    .frame(width: 28, height: 28)
                    .overlay {
                        Image(systemName: "music.note")
                            .font(.caption2)
                            .foregroundStyle(.white)
                    }
                VStack(alignment: .leading, spacing: 1) {
                    Text(profile.name)
                        .foregroundStyle(AppTheme.primaryText)
                    Text(label)
                        .font(.caption2)
                        .foregroundStyle(AppTheme.subtle)
                }
                Spacer()
                Image(systemName: "checkmark.circle.fill")
                    .foregroundStyle(profile.id == manager.document.activeProfileID ? AppTheme.accent : .clear)
            }
        }
        .accessibilityIdentifier("stylekit-profile-\(profile.id)")
    }

    private var destinationsSection: some View {
        Section("Customize") {
            ForEach(filteredDestinations) { destination in
                NavigationLink(value: destination.id) {
                    Label {
                        VStack(alignment: .leading, spacing: 1) {
                            Text(destination.title)
                            Text(destination.subtitle)
                                .font(.caption)
                                .foregroundStyle(AppTheme.subtle)
                        }
                    } icon: {
                        Image(systemName: destination.icon)
                            .foregroundStyle(AppTheme.accent)
                    }
                }
            }
        }
    }

    private var toolsSection: some View {
        Section {
            NavigationLink(value: SKDestination.styleDiagnostics) {
                Label("Style Diagnostics", systemImage: "stethoscope")
            }
            NavigationLink(value: SKDestination.myStyles) {
                Label("Create a New Style", systemImage: "plus.square.on.square")
            }
            Button {
                if let active = manager.activeProfile {
                    manager.saveDraft(active)
                }
            } label: {
                Label("Duplicate Active Style", systemImage: "doc.on.doc")
            }
            if SKAdaptiveEngine.shared.activeRule != nil {
                Button {
                    manager.pinManualOverride(until: nil)
                } label: {
                    Label("Release Manual Override", systemImage: "lock.open")
                }
            }
        }
    }

    private var resetSection: some View {
        Section {
            Menu {
                ForEach(SKStyleCategory.allCases) { category in
                    Button("Reset \(category.displayName)") {
                        manager.resetCategory(category)
                    }
                }
            } label: {
                Label("Reset a Category", systemImage: "arrow.counterclockwise")
            }

            Button(role: .destructive) {
                showResetConfirm = true
            } label: {
                Label("Reset Core Customization", systemImage: "arrow.counterclockwise.circle")
            }
        } footer: {
            Text("Category resets restore defaults for one area only. Undo is available from the toolbar.")
        }
    }
}
