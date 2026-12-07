import OpenTuneCore
import SwiftUI
import UIKit

struct GeneralSettingsView: View {
    @AppStorage("general.language") private var language = Locale.current.language.languageCode?.identifier ?? "en"
    @AppStorage("general.region") private var region = Locale.current.region?.identifier ?? "US"
    @AppStorage("general.startupTab") private var startupTab = AppTab.home.rawValue
    @AppStorage("general.restoreSession") private var restoreSession = true

    private let languages: [(code: String, name: String)] = [
        ("en", "English"),
        ("es", "Español"),
        ("fr", "Français"),
        ("de", "Deutsch"),
        ("ja", "日本語"),
        ("ko", "한국어"),
        ("pt", "Português")
    ]

    private let regions: [(code: String, name: String)] = [
        ("US", "United States"),
        ("GB", "United Kingdom"),
        ("CA", "Canada"),
        ("AU", "Australia"),
        ("DE", "Germany"),
        ("FR", "France"),
        ("JP", "Japan"),
        ("KR", "South Korea"),
        ("BR", "Brazil")
    ]

    var body: some View {
        Form {
            Section {
                Picker("Language", selection: $language) {
                    ForEach(languageOptions, id: \.code) { item in
                        Text(item.name).tag(item.code)
                    }
                }
                .onChange(of: language) { _, newLang in
                    Task { await Innertube.shared.setLocale(language: newLang, region: region) }
                }

                Picker("Region", selection: $region) {
                    ForEach(regionOptions, id: \.code) { item in
                        Text(item.name).tag(item.code)
                    }
                }
                .onChange(of: region) { _, newRegion in
                    Task { await Innertube.shared.setLocale(language: language, region: newRegion) }
                }

                Picker("Startup tab", selection: $startupTab) {
                    ForEach(AppTab.primary) { tab in
                        Text(tab.title).tag(tab.rawValue)
                    }
                }

                Toggle("Restore playback session", isOn: $restoreSession)
            } footer: {
                Text("Language and region pick the catalogue OpenTune searches and browses.")
            }
        }
        .navigationTitle("General")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            // A stored startup tab outside the primary tabs (e.g. from an
            // older build) leaves the Picker with no matching tag and a blank
            // selection; fall back to Home instead.
            if !AppTab.primary.contains(where: { $0.rawValue == startupTab }) {
                startupTab = AppTab.home.rawValue
            }
        }
    }

    // The device locale can be a language or region outside the short lists
    // below. Without a matching tag the Picker renders a blank selection, so
    // keep the stored value visible as an extra row instead of dropping it.
    private var languageOptions: [(code: String, name: String)] {
        guard !languages.contains(where: { $0.code == language }) else { return languages }
        let name = Locale.current.localizedString(forLanguageCode: language) ?? language
        return languages + [(language, name)]
    }

    private var regionOptions: [(code: String, name: String)] {
        guard !regions.contains(where: { $0.code == region }) else { return regions }
        let name = Locale.current.localizedString(forRegionCode: region) ?? region
        return regions + [(region, name)]
    }
}

struct AppearanceSettingsView: View {
    @AppStorage("appearance.colorScheme") private var colorSchemeSetting = "system"
    @AppStorage("appearance.artworkColors") private var artworkColors = true
    @AppStorage("player.animatedBackground") private var animatedBackgrounds = true
    @AppStorage(Haptics.enabledKey) private var hapticsEnabled = true
    @AppStorage("appearance.font") private var font = "system"
    @AppStorage("appearance.weight") private var weight = "regular"
    @AppStorage(MotionArtworkPreference.storageKey) private var motionArtwork = MotionArtworkPreference.always.rawValue

    private var motionArtworkEnabled: Binding<Bool> {
        Binding(
            get: { motionArtworkPreference.isEnabled },
            set: { motionArtwork = ($0 ? MotionArtworkPreference.always : .off).rawValue }
        )
    }

    private var motionArtworkPreference: MotionArtworkPreference {
        MotionArtworkPreference(rawValue: motionArtwork) ?? .always
    }

    /// The switch owns "off"; these two are the only playing states.
    private var motionArtworkNetwork: Binding<MotionArtworkPreference> {
        Binding(
            get: { motionArtworkPreference == .wifiOnly ? .wifiOnly : .always },
            set: { motionArtwork = $0.rawValue }
        )
    }

    var body: some View {
        Form {
            Section {
                Picker("Theme", selection: $colorSchemeSetting) {
                    Text("System").tag("system")
                    Text("Light").tag("light")
                    Text("Dark").tag("dark")
                }

                Toggle("Artwork-based colors", isOn: $artworkColors)
                Toggle("Animated backgrounds", isOn: $animatedBackgrounds)
            }

            Section {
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
            } footer: {
                Text("Plays a short, silent video loop in place of the cover on album pages and in Now Playing, and offers it to the system Now Playing display when available. Loops pause with Reduce Motion, Auto-Play Video Previews off, Low Power Mode, or when the device is hot.")
            }

            Section {
                AccentSwatchGrid()
                    .listRowInsets(EdgeInsets(top: AppSpacing.sm, leading: AppSpacing.md, bottom: AppSpacing.sm, trailing: AppSpacing.md))
            } header: {
                HStack {
                    Text("Accent Color")
                    Spacer()
                    Text(AppTheme.currentPreset.displayName)
                        .foregroundStyle(AppTheme.textAccent)
                }
            } footer: {
                Text("The accent applies across the app, widgets and Live Activities as soon as you pick it.")
            }

            Section("Text") {
                Picker("Font", selection: $font) {
                    Text("System sans").tag("system")
                    Text("Rounded").tag("rounded")
                    Text("Serif").tag("serif")
                    Text("Monospace").tag("monospaced")
                }

                Picker("Text weight", selection: $weight) {
                    Text("Regular").tag("regular")
                    Text("Medium").tag("medium")
                    Text("Bold").tag("bold")
                }
            }

            Section {
                Toggle("Tap & selection feedback", isOn: $hapticsEnabled)
            } footer: {
                Text("Tap and selection feedback. Music Haptics — feeling the music while it plays — has its own section.")
            }
        }
        .navigationTitle("Appearance")
        .navigationBarTitleDisplayMode(.inline)
    }
}

private struct AccentSwatchGrid: View {
    private let columns = [GridItem(.adaptive(minimum: 44), spacing: AppSpacing.sm)]

    // The checkmark sits directly on the saturated preset fill, so white is
    // unreadable on the light presets (gold, lime, mint, amber, sky). Pick
    // black or white from the fill's luminance instead.
    private func checkmarkColor(for preset: AppTheme.AccentPreset) -> Color {
        var red: CGFloat = 0
        var green: CGFloat = 0
        var blue: CGFloat = 0
        var alpha: CGFloat = 0
        guard UIColor(preset.color).getRed(&red, green: &green, blue: &blue, alpha: &alpha) else { return .white }
        let luminance = 0.2126 * red + 0.7152 * green + 0.0722 * blue
        return luminance > 0.55 ? .black : .white
    }

    var body: some View {
        let selected = AppTheme.currentPreset
        LazyVGrid(columns: columns, spacing: AppSpacing.sm) {
            ForEach(AppTheme.AccentPreset.allCases) { preset in
                Button {
                    Haptics.selection()
                    withAnimation(.snappy(duration: 0.25)) { AccentStore.shared.select(preset) }
                } label: {
                    ZStack {
                        Circle()
                            .fill(preset.color.gradient)
                            .frame(width: 36, height: 36)
                        if preset == selected {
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
                .accessibilityAddTraits(preset == selected ? [.isSelected] : [])
            }
        }
    }
}
