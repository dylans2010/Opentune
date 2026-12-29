import OpenAuthKit
import OpenShare
import OpenTuneCore
import SwiftUI
import UIKit
#if DEBUG
import AdKit
#endif

enum SettingsDestination: Hashable {
    case hub
    case general
    case backgroundTasks
    case appearance
    case coreCustomization
    case playback
    case cleanMusic
    case smartShuffle
    case downloads
    case library
    case lyrics
    case lyricsCustomization
    case lyricsEditor(String)
    case lyricsSources
    case translationLanguages
    case lyricsLiveActivity
    case sing
    case haptics
    case openShare
    case cacheStorage
    case privacy
    case about
    case diagnostics
    case performance
    case openShareHistory
    case licenses
    case providerPrivacy
    case musicMemory
    case intelligence
    case djVoice
    case transitionStudio
    case audioEffects
    case audioExperience
    case intelligentDownloads
    case openShareExport
    case openShareSync
    case openShareMerge
    case openShareHub
    case backupRestore
    case deviceSync
    case cloudSync
    case manageDevices
    case checkForUpdates
    case feedback
    case crashFeedback(String)
    case crashLog(String)
    case social
    case siri
    case systemControls
}

struct AppearanceView: View {
    @EnvironmentObject private var authManager: OpenAuthManager
    @State private var showAccountBoard = false
    @State private var welcomeViewsReset = false
    @State private var showFirebaseDebug = false
    #if DEBUG
    @State private var showAdManagement = false
    #endif

    @ViewBuilder
    var body: some View {
        #if DEBUG
        contentWithAdSheet
        #else
        coreContent
        #endif
    }

    private var coreContent: some View {
        List {
            if FeatureFlags.isEnabled(FeatureFlags.authService) {
                Section("Account") {
                if let user = authManager.currentUser {
                    HStack(spacing: AppSpacing.md) {
                        Image(internalSymbol: .account)
                            .symbolRenderingMode(.multicolor)
                            .font(.system(size: 36))
                            .foregroundStyle(AppTheme.accent)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(user.displayName)
                                .font(.headline)
                            if let email = user.email, !email.isEmpty {
                                Text(email)
                                    .font(.caption)
                                    .foregroundStyle(AppTheme.subtle)
                            }
                        }
                    }
                    .padding(.vertical, 2)

                    NavigationLink(value: SocialDestination.account) {
                        Label("Manage Social Account", internalSymbol: .account)
                    }

                    Button(role: .destructive) {
                        Task { await authManager.signOut() }
                    } label: {
                        Label("Sign Out", systemImage: "rectangle.portrait.and.arrow.right")
                    }
                } else {
                    Button {
                        Haptics.selection()
                        showAccountBoard = true
                    } label: {
                        HStack(spacing: AppSpacing.md) {
                            Image(internalSymbol: .account)
                                .symbolRenderingMode(.multicolor)
                                .font(.title2)
                                .foregroundStyle(AppTheme.accent)
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Listenify Account")
                                    .font(.headline)
                                    .foregroundStyle(AppTheme.primaryText)
                                Text("Optional — sign in or create an account to use Social features")
                                    .font(.caption)
                                    .foregroundStyle(AppTheme.subtle)
                            }
                        }
                        .padding(.vertical, 2)
                    }
                }
                }
            }

            Section("General") {
                NavigationLink(value: SettingsDestination.general) {
                    Label("General", systemImage: "gearshape")
                }
                NavigationLink(value: SettingsDestination.appearance) {
                    Label("Appearance", internalSymbol: .appearance)
                }
                if FeatureFlags.isEnabled(FeatureFlags.stylesConfig) {
                    NavigationLink(value: SettingsDestination.coreCustomization) {
                        FeatureTitleLabel("Core Customization", systemImage: "slider.horizontal.3", flag: FeatureFlags.stylesConfig)
                    }
                }
            }

            Section("Playback & Audio") {
                NavigationLink(value: SettingsDestination.playback) {
                    FeatureTitleLabel("Playback", systemImage: "play.fill", flag: FeatureFlags.playbackEngine)
                }
                if FeatureFlags.isEnabled(FeatureFlags.musicCleanMode) {
                    NavigationLink(value: SettingsDestination.cleanMusic) {
                        FeatureTitleLabel("Clean Music", systemImage: "waveform.badge.checkmark", flag: FeatureFlags.musicCleanMode)
                    }
                }
                if FeatureFlags.isEnabled(FeatureFlags.smartShuffle) {
                    NavigationLink(value: SettingsDestination.smartShuffle) {
                        FeatureTitleLabel("Smart Shuffle", systemImage: "shuffle", flag: FeatureFlags.smartShuffle)
                    }
                }
                NavigationLink(value: SettingsDestination.audioExperience) {
                    FeatureTitleLabel("Audio Experience", systemImage: "waveform.and.mic", flag: FeatureFlags.audioExperienceService)
                }
                NavigationLink(value: SettingsDestination.haptics) {
                    FeatureTitleLabel("Haptics", systemImage: "waveform", flag: FeatureFlags.musicHaptics)
                }
            }

            Section("Library & Content") {
                NavigationLink(value: SettingsDestination.downloads) {
                    FeatureTitleLabel("Downloads & Storage", systemImage: "arrow.down.circle", flag: FeatureFlags.downloads)
                }
                NavigationLink(value: SettingsDestination.library) {
                    FeatureTitleLabel("Library", systemImage: "music.note.list", flag: FeatureFlags.library)
                }
                NavigationLink(value: SettingsDestination.lyrics) {
                    FeatureTitleLabel("Lyrics", systemImage: "text.quote", flag: FeatureFlags.lyrics)
                }
                NavigationLink(value: SettingsDestination.sing) {
                    FeatureTitleLabel("Sing", systemImage: InternalSymbol.sing.name, flag: FeatureFlags.sing)
                }
                if FeatureFlags.isEnabled(FeatureFlags.songToNote) { STNSettingsView() }
            }

            Section("Intelligence") {
                NavigationLink(value: SettingsDestination.musicMemory) {
                    FeatureTitleLabel("Music Memory", systemImage: "brain", flag: FeatureFlags.musicMemory)
                }
                NavigationLink(value: SettingsDestination.intelligence) {
                    Label("Music Intelligence", systemImage: "sparkles")
                }
                NavigationLink(value: SettingsDestination.djVoice) {
                    FeatureTitleLabel("DJ Voice", systemImage: "waveform", flag: FeatureFlags.djVoice)
                }
            }

            Section("Integrations") {
                if FeatureFlags.isEnabled(FeatureFlags.appIntents) {
                    NavigationLink(value: SettingsDestination.siri) {
                        Label {
                            Text("Siri & Apple Intelligence")
                        } icon: {
                            IntelligenceSymbol(size: 16)
                        }
                    }
                    NavigationLink(value: SettingsDestination.systemControls) {
                        FeatureTitleLabel("System Controls", systemImage: "switch.2", flag: FeatureFlags.systemControls)
                    }
                }
            }

            Section("Sharing") {
                if FeatureFlags.isEnabled(FeatureFlags.socialFeatures), authManager.isAuthenticated {
                    NavigationLink(value: SettingsDestination.social) {
                        FeatureTitleLabel("Social", systemImage: InternalSymbol.social.name, flag: FeatureFlags.socialFeatures)
                    }
                }
                NavigationLink(value: SettingsDestination.openShare) {
                    FeatureTitleLabel("Open Share", systemImage: "arrow.left.arrow.right", flag: FeatureFlags.openShare)
                }
                NavigationLink(value: SettingsDestination.deviceSync) {
                    FeatureTitleLabel("Devices", systemImage: "laptopcomputer.and.iphone", flag: FeatureFlags.deviceSync)
                }
            }

            Section("Data") {
                NavigationLink(value: SettingsDestination.backupRestore) {
                    Label("Backup & Restore", systemImage: "externaldrive")
                }
                NavigationLink(value: SettingsDestination.cacheStorage) {
                    Label("Cache & Storage", systemImage: "internaldrive")
                }
                NavigationLink(value: SettingsDestination.performance) {
                    Label("Performance", systemImage: "gauge.with.dots.needle.67percent")
                }
                NavigationLink(value: SettingsDestination.privacy) {
                    Label("Privacy", internalSymbol: .privacy)
                }
            }

            Section {
                Button {
                    Haptics.notification(.success)
                    WhatsNewManager.shared.resetAll()
                    welcomeViewsReset = true
                } label: {
                    Label("Show Welcome Views", systemImage: "sparkles.rectangle.stack")
                }
                .accessibilityIdentifier("settings-show-welcome-views")
            } footer: {
                Text(welcomeViewsReset
                    ? "Done. Each What's New view will appear again the next time you open its part of the app."
                    : "Shows every What's New view again, as if you had never seen them.")
            }

            Section("App") {
                Button {
                    Haptics.selection()
                    NotificationCenter.default.post(name: .openTuneOpenOnboarding, object: nil)
                } label: {
                    Label("Open Onboarding", systemImage: "sparkles")
                }
                NavigationLink(value: SettingsDestination.about) {
                    Label("About", systemImage: "info.circle")
                }
            }

            if FeatureFlags.isEnabled(FeatureFlags.socialFeatures), FeatureFlags.isEnabled(FeatureFlags.firebaseDiagnostics), authManager.isAuthenticated {
                Section("Debug") {
                    Button {
                        Haptics.selection()
                        showFirebaseDebug = true
                    } label: {
                        FeatureTitleLabel("Check Firebase Connections", systemImage: "bolt.horizontal.circle", flag: FeatureFlags.firebaseDiagnostics)
                    }
                }
            }

            #if DEBUG
            Section("Developer") {
                Button {
                    Haptics.selection()
                    showAdManagement = true
                } label: {
                    Label("Advertisement Management", systemImage: "megaphone")
                }
                .accessibilityIdentifier("settings-advertisement-management")
            }
            #endif
        }
        .navigationTitle("Settings")
        .navigationBarTitleDisplayMode(.automatic)
        .sheet(isPresented: $showAccountBoard) {
            OpenTuneAccountBoard()
        }
        .sheet(isPresented: $showFirebaseDebug) {
            SocialDebugView()
        }
    }

    #if DEBUG
    private var contentWithAdSheet: some View {
        coreContent.sheet(isPresented: $showAdManagement) {
            AKAdvertisementManagementRepresentable()
        }
    }
    #endif
}

struct SettingsDestinationView: View {
    @EnvironmentObject private var openShare: OpenShareCenter
    @EnvironmentObject private var cloud: CloudAccountServices
    let destination: SettingsDestination

    var body: some View {
        switch destination {
        case .hub: AppearanceView().whatsNew(.settings)
        case .general: GeneralSettingsView()
        case .backgroundTasks: BackgroundTasksSettingsView()
        case .appearance: AppearanceCustomizationView().whatsNew(.appIcons)
        case .coreCustomization:
            if FeatureFlags.isEnabled(FeatureFlags.stylesConfig) {
                SKCoreCustomizationView()
            } else {
                ContentUnavailableView(
                    "Core Customization Unavailable",
                    systemImage: "slider.horizontal.3",
                    description: Text("This experimental customization system is disabled.")
                )
            }
        case .playback: PlaybackSettingsView().whatsNew(.soundQuality)
        case .cleanMusic: CleanMusicSettingsView()
        case .smartShuffle: SmartShuffleSettingsView()
        case .downloads: DownloadsSettingsView()
        case .library: LibrarySettingsView()
        case .lyrics: LyricsSettingsView()
        case .lyricsCustomization: LyricsCustomizationView()
        case .lyricsEditor(let section): LyricsSectionEditorView(section: section)
        case .lyricsSources: LyricsSourcesView()
        case .translationLanguages: TranslationLanguagesView()
        case .lyricsLiveActivity: LyricsLiveActivitySettingsView()
        case .sing: SingContentView().whatsNew(.sing)
        case .haptics: HapticsSettingsView()
        case .openShare: OpenShareSettingsView()
        case .cacheStorage: SettingsCacheStorageView()
        case .privacy: PrivacySettingsView()
        case .about: AboutSettingsView()
        case .diagnostics: DiagnosticsSettingsView()
        case .performance: PerformanceSettingsView().whatsNew(.performance)
        case .openShareHistory: OpenShareHistoryView(configuration: openShare.configuration)
        case .licenses: OpenSourceLicensesView()
        case .providerPrivacy: ProviderPrivacyView()
        case .musicMemory: MusicMemorySettingsView()
        case .intelligence: IntelligencePrivacyView()
        case .djVoice: DJCustomizeVoiceView()
        case .transitionStudio: TransitionStudioView()
        case .audioEffects: AudioEffectsView()
        case .audioExperience: AudioExperienceSettingsScreen()
        case .intelligentDownloads: IntelligentDownloadsSettingsView()
        case .openShareExport: OpenShareExportView(configuration: openShare.configuration)
        case .openShareSync: OpenShareSyncView(configuration: openShare.configuration)
        case .openShareMerge: OpenShareMergeView(configuration: openShare.configuration)
        case .openShareHub: OpenShareHubView(configuration: openShare.configuration).whatsNew(.transfer)
        case .backupRestore: BackupRestoreView()
        case .deviceSync: DeviceSyncView()
        case .cloudSync: CloudAccountSettingsView(services: cloud)
        case .manageDevices: ManageDevicesDestinationView(services: cloud)
        case .checkForUpdates: CheckForUpdatesView()
        case .feedback: FeedbackView()
        case .crashFeedback(let recordID): FeedbackView(crashRecord: AppCrashController.shared.record(id: recordID))
        case .crashLog(let recordID): CrashLogView(recordID: recordID)
        case .social: SocialSettingsView()
        case .siri: SiriAppToolsView()
        case .systemControls: SCSystemControlsView()
        }
    }
}

func appFontDesign(_ name: String) -> Font.Design {
    switch name {
    case "rounded": return .rounded
    case "serif": return .serif
    case "monospaced": return .monospaced
    default: return .default
    }
}

func textWeight(_ name: String) -> Font.Weight {
    switch name {
    case "bold": return .bold
    case "medium": return .medium
    default: return .regular
    }
}

struct AppAccentTint: ViewModifier {
    func body(content: Content) -> some View {
        content.tint(AppTheme.accent)
    }
}

struct AppReadability: ViewModifier {
    @AppStorage("appearance.font") private var font = "system"
    @AppStorage("appearance.weight") private var weight = "regular"

    @ViewBuilder
    func body(content: Content) -> some View {
        if weight == "regular" {
            content.fontDesign(appFontDesign(font))
        } else {
            content.fontDesign(appFontDesign(font)).fontWeight(textWeight(weight))
        }
    }
}

struct AppearanceCustomizationView: View {
    @AppStorage("appearance.artworkColors") private var artworkColors = true
    @AppStorage(AppearanceStore.showTabLabelsKey) private var showTabLabels = true
    @AppStorage("player.animatedBackground") private var animatedBackgrounds = true
    @AppStorage("appearance.carNowPlayingView") private var carNowPlayingViewEnabled = false
    @AppStorage(Haptics.enabledKey) private var hapticsEnabled = true
    @AppStorage(MotionArtworkPreference.storageKey) private var motionArtwork = MotionArtworkPreference.always.rawValue

    @State private var customColor: Color = AccentStore.shared.activeColor
    @State private var showResetConfirm = false
    @State private var showsPlayerAnimation = false
    @State private var playerTransitionsEnabled = PTFeatureFlag.isEnabled
    @ObservedObject private var ptPreferences = PTTransitionPreferences.shared

    private var appearance: AppearanceStore { AppearanceStore.shared }
    private var accentStore: AccentStore { AccentStore.shared }

    private var motionArtworkEnabled: Binding<Bool> {
        Binding(
            get: { motionArtworkPreference.isEnabled },
            set: { motionArtwork = ($0 ? MotionArtworkPreference.always : .off).rawValue }
        )
    }

    private var motionArtworkPreference: MotionArtworkPreference {
        MotionArtworkPreference(rawValue: motionArtwork) ?? .always
    }

    private var motionArtworkNetwork: Binding<MotionArtworkPreference> {
        Binding(
            get: { motionArtworkPreference == .wifiOnly ? .wifiOnly : .always },
            set: { motionArtwork = $0.rawValue }
        )
    }

    var body: some View {
        Form {
            previewSection
            themeSection
            accentColorSection
            appIconSection
            artworkAndSurfacesSection
            tabBarSection
            backdropAndTintSection
            typographyAndLayoutSection
            nowPlayingTogglesSection
            playerAnimationSection
            resetSection
        }
        .navigationTitle("Appearance")
        .navigationBarTitleDisplayMode(.inline)
        .onReceive(NotificationCenter.default.publisher(for: .featureFlagsDidChange)) { _ in
            playerTransitionsEnabled = PTFeatureFlag.isEnabled
        }
        .sheet(isPresented: $showsPlayerAnimation) {
            PTPlayerAnimationView()
        }
        .confirmationDialog(
            "Reset Appearance?",
            isPresented: $showResetConfirm,
            titleVisibility: .visible
        ) {
            Button("Reset to Defaults", role: .destructive) {
                Haptics.notification(.warning)
                withAnimation(.snappy(duration: 0.25)) {
                    appearance.resetToDefaults()
                    customColor = AccentStore.shared.activeColor
                }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Restores the default theme, Crimson accent, Classic app icon, typography, and visual toggles.")
        }
    }

    @ViewBuilder
    private var previewSection: some View {
        Section {
            AppearancePreviewCard(
                themeMode: appearance.themeMode,
                cornerStyle: appearance.artworkCornerStyle,
                cardStyle: appearance.cardStyle,
                fontDesign: appearance.fontDesign,
                weightOption: appearance.textWeight,
                artworkShadow: appearance.artworkShadow,
                accent: accentStore.activeColor
            )
            .listRowInsets(EdgeInsets(top: AppSpacing.sm, leading: AppSpacing.md, bottom: AppSpacing.sm, trailing: AppSpacing.md))
            .listRowBackground(Color.clear)
        }
    }

    @ViewBuilder
    private var themeSection: some View {
        Section {
            HStack(spacing: AppSpacing.sm) {
                ForEach(AppearanceStore.ThemeMode.allCases) { mode in
                    ThemeModePreviewCard(
                        mode: mode,
                        isSelected: appearance.themeMode == mode
                    ) {
                        Haptics.selection()
                        withAnimation(.snappy(duration: 0.22)) {
                            appearance.setThemeMode(mode)
                        }
                    }
                }
            }
            .listRowInsets(EdgeInsets(top: AppSpacing.md, leading: AppSpacing.md, bottom: AppSpacing.sm, trailing: AppSpacing.md))
            .listRowBackground(AppTheme.secondaryBackground)
        } header: {
            Text("Theme")
        } footer: {
            Text("System follows the appearance of this device and changes automatically.")
        }
    }

    @ViewBuilder
    private var accentColorSection: some View {
        Section {
            ExpandedAccentSwatchGrid(customColor: $customColor)
                .listRowInsets(EdgeInsets(top: AppSpacing.sm, leading: AppSpacing.md, bottom: AppSpacing.sm, trailing: AppSpacing.md))

            ColorPicker("Custom Accent Color", selection: $customColor, supportsOpacity: false)
                .onChange(of: customColor) { _, newColor in
                    accentStore.selectCustomColor(newColor)
                }

            Toggle(isOn: Binding(
                get: { accentStore.matchSongColor },
                set: { enabled in
                    Haptics.selection()
                    withAnimation(.snappy(duration: 0.25)) {
                        accentStore.setMatchSongColor(enabled)
                    }
                    if enabled { SongColorAccent.shared.refresh() }
                }
            )) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Match Songs Color")
                    Text("Takes the accent from the artwork of the song that is playing and changes with every new song.")
                        .font(.caption)
                        .foregroundStyle(AppTheme.subtle)
                }
            }
            .accessibilityIdentifier("appearance-match-song-color")
        } header: {
            HStack {
                Text("Accent Color")
                Spacer()
                Text(accentStore.useCustomColor ? accentStore.customHex : accentStore.activeDisplayName)
                    .foregroundStyle(AppTheme.textAccent)
                    .monospacedDigit()
            }
        } footer: {
            Text("Applies across the app, widgets, and Live Activities immediately.")
        }
    }

    @ViewBuilder
    private var appIconSection: some View {
        Section {
            AppIconSelectorGrid(collection: .listenify)
                .listRowInsets(EdgeInsets(top: AppSpacing.sm, leading: AppSpacing.md, bottom: AppSpacing.sm, trailing: AppSpacing.md))
            LegacyAppIconsRow()
        } header: {
            HStack {
                Text("App Icon")
                Spacer()
                Text(appearance.selectedAppIcon.displayName)
                    .foregroundStyle(AppTheme.textAccent)
            }
        } footer: {
            Text("Choose from 25 custom app icons. Changes take effect immediately on supported devices.")
        }
    }

    @ViewBuilder
    private var artworkAndSurfacesSection: some View {
        Section("Artwork & Surfaces") {
            Picker("Artwork Corners", selection: Binding(
                get: { appearance.artworkCornerStyle },
                set: { appearance.setArtworkCornerStyle($0) }
            )) {
                ForEach(AppearanceStore.ArtworkCornerStyle.allCases) { style in
                    Text(style.displayName).tag(style)
                }
            }

            Picker("Card Style", selection: Binding(
                get: { appearance.cardStyle },
                set: { appearance.setCardStyle($0) }
            )) {
                ForEach(AppearanceStore.CardStyle.allCases) { style in
                    Text(style.displayName).tag(style)
                }
            }
        }
    }

    @ViewBuilder
    private var tabBarSection: some View {
        Section {
            Toggle("Show Tab Labels", isOn: $showTabLabels)
        } header: {
            Text("Tab Bar")
        } footer: {
            Text("Shows the names of Home, Search and Your Library beneath their icons.")
        }
    }

    @ViewBuilder
    private var backdropAndTintSection: some View {
        Section {
            VStack(alignment: .leading, spacing: AppSpacing.xs) {
                HStack {
                    Text("Backdrop Blur")
                    Spacer()
                    Text("\(Int(round(appearance.backdropBlurIntensity * 100)))%")
                        .foregroundStyle(AppTheme.subtle)
                        .monospacedDigit()
                }
                Slider(
                    value: Binding(
                        get: { appearance.backdropBlurIntensity },
                        set: { appearance.setBackdropBlurIntensity($0) }
                    ),
                    in: 0...1,
                    step: 0.05
                )
                .tint(AppTheme.accent)
            }

            VStack(alignment: .leading, spacing: AppSpacing.xs) {
                HStack {
                    Text("Tint Intensity")
                    Spacer()
                    Text("\(Int(round(appearance.backdropTintIntensity * 100)))%")
                        .foregroundStyle(AppTheme.subtle)
                        .monospacedDigit()
                }
                Slider(
                    value: Binding(
                        get: { appearance.backdropTintIntensity },
                        set: { appearance.setBackdropTintIntensity($0) }
                    ),
                    in: 0...1,
                    step: 0.05
                )
                .tint(AppTheme.accent)
            }

            HStack(spacing: AppSpacing.xs) {
                Text("Presets")
                    .foregroundStyle(AppTheme.subtle)
                Spacer()
                BackdropPresetButton(title: "Subtle", blur: 0.35, tint: 0.3)
                BackdropPresetButton(title: "Balanced", blur: 0.7, tint: 0.6)
                BackdropPresetButton(title: "Vivid", blur: 1.0, tint: 0.95)
            }
            .font(.caption.weight(.medium))
        } header: {
            Text("Backdrop & Tint")
        }
    }

    @ViewBuilder
    private var typographyAndLayoutSection: some View {
        Section("Typography & Layout") {
            Picker("Font Design", selection: Binding(
                get: { appearance.fontDesign },
                set: { appearance.setFontDesign($0) }
            )) {
                ForEach(AppearanceStore.FontDesignOption.allCases) { option in
                    Text(option.displayName).tag(option)
                }
            }

            Picker("Text Weight", selection: Binding(
                get: { appearance.textWeight },
                set: { appearance.setTextWeight($0) }
            )) {
                ForEach(AppearanceStore.TextWeightOption.allCases) { option in
                    Text(option.displayName).tag(option)
                }
            }

            Picker("UI Density", selection: Binding(
                get: { appearance.uiDensity },
                set: { appearance.setUIDensity($0) }
            )) {
                ForEach(AppearanceStore.UIDensity.allCases) { density in
                    Text(density.displayName).tag(density)
                }
            }
        }
    }

    @ViewBuilder
    private var nowPlayingTogglesSection: some View {
        Section {
            Toggle("Artwork-based colors", isOn: $artworkColors)
            Toggle("Animated backgrounds", isOn: $animatedBackgrounds)
            Toggle("Motion artwork", isOn: motionArtworkEnabled)
                .onChange(of: motionArtwork) {
                    MotionArtworkManager.shared.preferenceChanged()
                }
            if motionArtworkPreference.isEnabled {
                Picker("Motion Artwork Connection", selection: motionArtworkNetwork) {
                    Text("Wi-Fi Only").tag(MotionArtworkPreference.wifiOnly)
                    Text("Wi-Fi & Cellular").tag(MotionArtworkPreference.always)
                }
                .onChange(of: motionArtwork) {
                    MotionArtworkManager.shared.preferenceChanged()
                }
            }
            Toggle("Artwork shadow", isOn: Binding(
                get: { appearance.artworkShadow },
                set: { appearance.setArtworkShadow($0) }
            ))
            Toggle("High-contrast lyrics", isOn: Binding(
                get: { appearance.highContrastLyrics },
                set: { appearance.setHighContrastLyrics($0) }
            ))
            Toggle("Compact Mini Player", isOn: Binding(
                get: { appearance.compactMiniPlayer },
                set: { appearance.setCompactMiniPlayer($0) }
            ))
            Toggle("Car Now Playing View", isOn: $carNowPlayingViewEnabled)
            Toggle("Tap & selection feedback", isOn: $hapticsEnabled)
        } header: {
            Text("Now Playing & Mini Player")
        } footer: {
            Text("Car Now Playing View automatically replaces the player while a car audio route is connected. Motion artwork pauses with Reduce Motion, Low Power Mode, or thermal pressure.")
        }
    }

    /// Shown only while `com.listenify.PlayerTransitions.isEnabled` is on.
    @ViewBuilder
    private var playerAnimationSection: some View {
        if playerTransitionsEnabled {
            Section {
                Button {
                    Haptics.selection()
                    showsPlayerAnimation = true
                } label: {
                    HStack(spacing: 12) {
                        Label("Player Animation", systemImage: "film.stack")
                            .foregroundStyle(AppTheme.primaryText)
                        Spacer(minLength: 8)
                        Text(ptPreferences.currentStyleName)
                            .font(.subheadline)
                            .foregroundStyle(AppTheme.subtle)
                            .lineLimit(1)
                        Image(systemName: "chevron.right")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(AppTheme.subtle)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("appearance-player-animation")
            } header: {
                Text("Player")
            } footer: {
                Text("Choose how the mini player expands into Now Playing and collapses back.")
            }
        }
    }

    @ViewBuilder
    private var resetSection: some View {
        Section {
            Button(role: .destructive) {
                showResetConfirm = true
            } label: {
                Label("Reset Appearance to Defaults", systemImage: "arrow.counterclockwise")
                    .frame(maxWidth: .infinity, alignment: .center)
            }
        }
    }
}

private struct ThemeModePreviewCard: View {
    let mode: AppearanceStore.ThemeMode
    let isSelected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(spacing: AppSpacing.xs) {
                preview
                    .frame(maxWidth: .infinity)
                    .aspectRatio(1206.0 / 2622.0, contentMode: .fit)
                    .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
                    .overlay {
                        RoundedRectangle(cornerRadius: 20, style: .continuous)
                            .strokeBorder(isSelected ? AppTheme.accent : AppTheme.separator.opacity(0.45), lineWidth: isSelected ? 3 : 1)
                    }
                    .shadow(color: isSelected ? AppTheme.accent.opacity(0.45) : .black.opacity(0.14), radius: isSelected ? 10 : 5, y: 2)

                Text(mode.displayName)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(isSelected ? AppTheme.textAccent : AppTheme.subtle)
                    .frame(maxWidth: .infinity, alignment: .center)
            }
        }
        .buttonStyle(.plain)
        .frame(maxWidth: .infinity)
        .accessibilityLabel(mode.displayName)
        .accessibilityHint(mode == .system ? "Matches the device appearance" : "Switches the app to this appearance")
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    @ViewBuilder
    private var preview: some View {
        switch mode {
        case .light:
            previewImage("ThemePreviewLight")
        case .dark:
            previewImage("ThemePreviewDark")
        case .system:
            previewImage("ThemePreviewSystem")
        }
    }

    private func previewImage(_ name: String) -> some View {
        Image(name)
            .resizable()
            .scaledToFit()
    }
}

private struct BackdropPresetButton: View {
    let title: String
    let blur: Double
    let tint: Double

    var body: some View {
        Button(title) {
            Haptics.selection()
            withAnimation(.snappy(duration: 0.2)) {
                AppearanceStore.shared.setBackdropBlurIntensity(blur)
                AppearanceStore.shared.setBackdropTintIntensity(tint)
            }
        }
        .buttonStyle(.bordered)
        .tint(AppTheme.accent)
        .controlSize(.small)
    }
}

private struct AppearancePreviewCard: View {
    let themeMode: AppearanceStore.ThemeMode
    let cornerStyle: AppearanceStore.ArtworkCornerStyle
    let cardStyle: AppearanceStore.CardStyle
    let fontDesign: AppearanceStore.FontDesignOption
    let weightOption: AppearanceStore.TextWeightOption
    let artworkShadow: Bool
    let accent: Color

    private var surfaceBackground: AnyShapeStyle {
        switch cardStyle {
        case .glass:
            return AnyShapeStyle(.ultraThinMaterial)
        case .frosted:
            return AnyShapeStyle(.regularMaterial)
        case .solid:
            return AnyShapeStyle(AppTheme.secondaryBackground)
        case .minimal:
            return AnyShapeStyle(Color.clear)
        }
    }

    var body: some View {
        HStack(spacing: AppSpacing.md) {
            RoundedRectangle(cornerRadius: cornerStyle.cornerRadius, style: .continuous)
                .fill(
                    LinearGradient(
                        colors: [accent, accent.opacity(0.45)],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )
                .frame(width: 56, height: 56)
                .overlay {
                    Image(systemName: "music.note")
                        .font(.title2.weight(.semibold))
                        .foregroundStyle(.white)
                }
                .shadow(color: artworkShadow ? accent.opacity(0.35) : .clear, radius: 10, y: 5)

            VStack(alignment: .leading, spacing: 3) {
                Text("Midnight Resonance")
                    .font(.headline)
                    .fontDesign(appFontDesign(fontDesign.rawValue))
                    .fontWeight(textWeight(weightOption.rawValue))
                    .foregroundStyle(AppTheme.primaryText)

                Text("Listenify Studio")
                    .font(.subheadline)
                    .fontDesign(appFontDesign(fontDesign.rawValue))
                    .foregroundStyle(AppTheme.subtle)
            }

            Spacer()

            Image(systemName: "play.fill")
                .font(.title3)
                .foregroundStyle(accent)
        }
        .padding(AppSpacing.md)
        .background(surfaceBackground, in: RoundedRectangle(cornerRadius: AppRadius.lg, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: AppRadius.lg, style: .continuous)
                .strokeBorder(AppTheme.separator.opacity(cardStyle == .minimal ? 0.5 : 0.25), lineWidth: 1)
        }
    }
}

private struct ExpandedAccentSwatchGrid: View {
    @Binding var customColor: Color
    private let columns = [GridItem(.adaptive(minimum: 44), spacing: AppSpacing.sm)]

    private func checkmarkColor(for preset: AppTheme.AccentPreset) -> Color {
        var red: CGFloat = 0, green: CGFloat = 0, blue: CGFloat = 0, alpha: CGFloat = 0
        guard UIColor(preset.color).getRed(&red, green: &green, blue: &blue, alpha: &alpha) else { return .white }
        let luminance = 0.2126 * red + 0.7152 * green + 0.0722 * blue
        return luminance > 0.55 ? .black : .white
    }

    var body: some View {
        let store = AccentStore.shared
        LazyVGrid(columns: columns, spacing: AppSpacing.sm) {
            ForEach(AppTheme.AccentPreset.allCases) { preset in
                let isSelected = !store.useCustomColor && !store.matchSongColor && store.preset == preset
                Button {
                    Haptics.selection()
                    withAnimation(.snappy(duration: 0.25)) {
                        store.select(preset)
                        customColor = preset.color
                    }
                } label: {
                    ZStack {
                        Circle()
                            .fill(preset.color.gradient)
                            .frame(width: 36, height: 36)
                        if isSelected {
                            Circle()
                                .strokeBorder(preset.color, lineWidth: 2.5)
                                .frame(width: 46, height: 46)
                            Image(systemName: "checkmark")
                                .font(.footnote.weight(.bold))
                                .foregroundStyle(checkmarkColor(for: preset))
                        }
                    }
                    .frame(width: 48, height: 48)
                    .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(preset.displayName)
                .accessibilityAddTraits(isSelected ? [.isSelected] : [])
            }
        }
    }
}

private struct AppIconSelectorGrid: View {
    let collection: AppearanceStore.AppIconOption.Collection
    private let columns = [GridItem(.adaptive(minimum: 72), spacing: AppSpacing.sm)]

    var body: some View {
        let selected = AppearanceStore.shared.selectedAppIcon
        LazyVGrid(columns: columns, spacing: AppSpacing.md) {
            ForEach(AppearanceStore.AppIconOption.options(in: collection)) { option in
                let isSelected = option == selected
                Button {
                    withAnimation(.snappy(duration: 0.2)) {
                        AppearanceStore.shared.setAppIcon(option)
                    }
                } label: {
                    VStack(spacing: 6) {
                        Image(option.previewAssetName)
                            .resizable()
                            .interpolation(.high)
                            .aspectRatio(1, contentMode: .fit)
                            .frame(width: 58, height: 58)
                            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                            .overlay {
                                RoundedRectangle(cornerRadius: 14, style: .continuous)
                                    .strokeBorder(isSelected ? AppTheme.accent : AppTheme.separator.opacity(0.3), lineWidth: isSelected ? 2.5 : 0.5)
                            }
                            .overlay(alignment: .topTrailing) {
                                if isSelected {
                                    Image(systemName: "checkmark.circle.fill")
                                        .font(.caption.weight(.bold))
                                        .foregroundStyle(.white, AppTheme.accent)
                                        .offset(x: 5, y: -5)
                                        .transition(.scale.combined(with: .opacity))
                                }
                            }

                        Text(option.isDefault ? String(localized: "Original") : option.displayName)
                            .font(.caption2.weight(isSelected ? .semibold : .regular))
                            .foregroundStyle(isSelected ? AppTheme.textAccent : AppTheme.subtle)
                            .lineLimit(1)
                            .minimumScaleFactor(0.8)
                        if option.isDefault {
                            Text("Default")
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(AppTheme.accent)
                        }
                    }
                    .frame(maxWidth: .infinity)
                }
                .buttonStyle(.plain)
                .sensoryFeedback(.selection, trigger: isSelected)
                .accessibilityLabel(option.accessibilityDescription)
                .accessibilityAddTraits(isSelected ? [.isSelected, .isButton] : .isButton)
            }
        }
    }
}

private struct LegacyAppIconsRow: View {
    @State private var showsLegacy = false

    var body: some View {
        Button {
            showsLegacy = true
        } label: {
            HStack(spacing: AppSpacing.sm) {
                Image(systemName: "clock.arrow.circlepath")
                    .font(.body.weight(.semibold))
                    .foregroundStyle(AppTheme.accent)
                    .frame(width: 28)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Legacy")
                        .foregroundStyle(AppTheme.primaryText)
                    Text("Explore original Listenify app icons.")
                        .font(.caption)
                        .foregroundStyle(AppTheme.subtle)
                }
                Spacer(minLength: 0)
                if AppearanceStore.shared.selectedAppIcon.collection == .legacy {
                    Text(AppearanceStore.shared.selectedAppIcon.displayName)
                        .font(.caption)
                        .foregroundStyle(AppTheme.subtle)
                }
                Image(systemName: "chevron.right")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.tertiary)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityHint("Shows the original Listenify app icons")
        .sheet(isPresented: $showsLegacy) {
            LegacyAppIconsSheet()
                .presentationDetents([.large])
        }
    }
}

private struct LegacyAppIconsSheet: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: AppSpacing.md) {
                    Text("These icons come from Listenify's original identity. They stay fully available as alternate icons.")
                        .font(.footnote)
                        .foregroundStyle(AppTheme.subtle)
                    AppIconSelectorGrid(collection: .legacy)
                }
                .padding(AppSpacing.md)
            }
            .navigationTitle("Legacy")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
    }
}
