import SwiftUI
import UIKit

/// Appearance → Player Animation. Opened as a sheet only while
/// `com.listenify.PlayerTransitions.isEnabled` is on.
struct PTPlayerAnimationView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @EnvironmentObject private var player: Player
    @ObservedObject private var preferences = PTTransitionPreferences.shared
    @ObservedObject private var preview = PTPreviewEngine.shared

    @State private var searchText = ""

    private let cardShape = RoundedRectangle(cornerRadius: 22, style: .continuous)

    private var speed: Double {
        min(max(preferences.customization.speed, 0.5), 1.5)
    }

    private var accentForeground: Color {
        var red: CGFloat = 0
        var green: CGFloat = 0
        var blue: CGFloat = 0
        var alpha: CGFloat = 0
        guard UIColor(AppTheme.accent).getRed(&red, green: &green, blue: &blue, alpha: &alpha) else { return .white }
        let luminance = 0.2126 * red + 0.7152 * green + 0.0722 * blue
        return luminance > 0.62 ? .black : .white
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    previewSection
                    selectedSection
                    customizationSection
                    favoritesSection
                    recentSection
                    catalogSection
                    resetSection
                }
                .padding(.horizontal, 18)
                .padding(.top, 6)
                .padding(.bottom, 34)
            }
            .background(AppTheme.background.ignoresSafeArea())
            .navigationTitle("Player Animation")
            .navigationBarTitleDisplayMode(.inline)
            .searchable(text: $searchText, placement: .navigationBarDrawer(displayMode: .always), prompt: "Search styles")
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") {
                        preview.stop()
                        preview.setLooping(false)
                        preview.reset()
                        dismiss()
                    }
                }
            }
            .onDisappear {
                preview.stop()
                preview.setLooping(false)
                preview.reset()
            }
        }
    }

    // MARK: Preview

    private var previewSection: some View {
        VStack(spacing: 12) {
            PTTransitionPreviewView(
                engine: preview,
                artworkURL: player.current?.thumbnailUrl,
                songTitle: player.current?.title ?? String(localized: "Preview Song"),
                songArtist: player.current?.artist ?? String(localized: "Listenify"),
                expandingStyle: preferences.effectiveStyle(for: .expanding),
                collapsingStyle: preferences.effectiveStyle(for: .collapsing),
                customization: preferences.customization
            )
            .frame(height: 330)
            .background(Color.black)
            .clipShape(RoundedRectangle(cornerRadius: 26, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 26, style: .continuous)
                    .strokeBorder(Color.white.opacity(0.1), lineWidth: 1)
            }

            previewControls

            HStack(spacing: 10) {
                Image(systemName: "arrow.left.and.right")
                    .font(.caption)
                    .foregroundStyle(AppTheme.subtle)
                Slider(
                    value: Binding(
                        get: { Double(preview.progress) },
                        set: { preview.scrub(to: CGFloat($0)) }
                    ),
                    in: 0...1
                )
                .tint(AppTheme.accent)
                .accessibilityLabel("Transition progress")
                .accessibilityValue(preview.isExpanded ? "Expanded player" : "Mini player")
            }
            .padding(.horizontal, 4)
        }
        .padding(12)
        .background(cardShape.fill(AppTheme.secondaryBackground))
    }

    private var previewControls: some View {
        HStack(spacing: 8) {
            Button {
                Haptics.selection()
                preview.toggle(speed: speed)
            } label: {
                Label(
                    preview.isExpanded ? "Collapse" : "Expand",
                    systemImage: preview.isExpanded ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right"
                )
                .font(.footnote.weight(.semibold))
                .frame(maxWidth: .infinity)
                .padding(.vertical, 10)
                .background(Capsule().fill(AppTheme.accent))
                .foregroundStyle(accentForeground)
                .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("pt-preview-toggle")

            Button {
                Haptics.selection()
                preview.replay(speed: speed)
            } label: {
                controlLabel("Replay", "arrow.counterclockwise")
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("pt-preview-replay")

            Button {
                Haptics.selection()
                preview.setLooping(!preview.isLooping)
            } label: {
                controlLabel("Loop", "repeat", active: preview.isLooping)
            }
            .buttonStyle(.plain)
            .accessibilityAddTraits(preview.isLooping ? .isSelected : [])
            .accessibilityIdentifier("pt-preview-loop")
        }
    }

    private func controlLabel(_ title: LocalizedStringKey, _ symbol: String, active: Bool = false) -> some View {
        Label(title, systemImage: symbol)
            .font(.footnote.weight(.semibold))
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .background(Capsule().fill(active ? AppTheme.accent.opacity(0.24) : Color.white.opacity(0.08)))
            .foregroundStyle(active ? AppTheme.textAccent : AppTheme.primaryText)
            .contentShape(Capsule())
    }

    // MARK: Selected

    private var selectedSection: some View {
        let style = preferences.style
        return HStack(spacing: 12) {
            Image(systemName: style.symbol)
                .font(.title3.weight(.semibold))
                .foregroundStyle(AppTheme.textAccent)
                .frame(width: 42, height: 42)
                .background(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(AppTheme.accent.opacity(0.16))
                )
            VStack(alignment: .leading, spacing: 2) {
                Text("Selected Style")
                    .font(.caption)
                    .foregroundStyle(AppTheme.subtle)
                Text(preferences.currentStyleName)
                    .font(.headline)
                    .foregroundStyle(AppTheme.primaryText)
                Text(style.detail)
                    .font(.caption)
                    .foregroundStyle(AppTheme.subtle)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .padding(14)
        .background(cardShape.fill(AppTheme.secondaryBackground))
        .accessibilityElement(children: .combine)
    }

    // MARK: Customize

    private var customizationSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            sectionTitle("Customize")
            VStack(alignment: .leading, spacing: 14) {
                sliderRow(
                    "Animation Speed",
                    value: "\(Int(round(preferences.customization.speed * 100)))%",
                    binding: doubleBinding(\.speed),
                    range: 0.5...1.5,
                    step: 0.05
                )
                sliderRow(
                    "Spring Intensity",
                    value: "\(Int(round(preferences.customization.springIntensity * 100)))%",
                    binding: doubleBinding(\.springIntensity),
                    range: 0...1,
                    step: 0.05
                )
                sliderRow(
                    "Motion Intensity",
                    value: "\(Int(round(preferences.customization.motionIntensity * 100)))%",
                    binding: doubleBinding(\.motionIntensity),
                    range: 0...1,
                    step: 0.05
                )
                divider
                Toggle("Artwork Movement", isOn: boolBinding(\.artworkMovement))
                Toggle("Background Animation", isOn: boolBinding(\.backgroundAnimation))
                Toggle("Haptic Feedback", isOn: boolBinding(\.hapticFeedback))
                Toggle("Glass Effects", isOn: boolBinding(\.glassEffects))
                Toggle("Blur Effects", isOn: boolBinding(\.blurEffects))
                divider
                Toggle("Separate Expand & Collapse Styles", isOn: $preferences.advancedPair)
                if preferences.advancedPair {
                    Picker("Expand Style", selection: Binding(
                        get: { preferences.expandStyle },
                        set: { preferences.select($0, for: .expanding) }
                    )) {
                        ForEach(PTTransitionStyle.allCases) { item in
                            Text(item.title).tag(item)
                        }
                    }
                    .pickerStyle(.menu)
                    Picker("Collapse Style", selection: Binding(
                        get: { preferences.collapseStyle },
                        set: { preferences.select($0, for: .collapsing) }
                    )) {
                        ForEach(PTTransitionStyle.allCases) { item in
                            Text(item.title).tag(item)
                        }
                    }
                    .pickerStyle(.menu)
                }
            }
            .font(.subheadline)
            .foregroundStyle(AppTheme.primaryText)
            .tint(AppTheme.accent)
            .padding(14)
            .background(cardShape.fill(AppTheme.secondaryBackground))

            if reduceMotion {
                Text("Reduce Motion is on. Every style plays as a short crossfade in the player and in this preview.")
                    .font(.caption)
                    .foregroundStyle(AppTheme.subtle)
                    .padding(.horizontal, 4)
            }
            if !preferences.customization.glassEffects {
                Text("Liquid, Glass Bloom, Frost and Refraction fall back to a non-glass style while Glass Effects is off.")
                    .font(.caption)
                    .foregroundStyle(AppTheme.subtle)
                    .padding(.horizontal, 4)
            }
        }
    }

    private var divider: some View {
        Divider().overlay(AppTheme.subtle.opacity(0.22))
    }

    private func sliderRow(
        _ title: LocalizedStringKey,
        value: String,
        binding: Binding<Double>,
        range: ClosedRange<Double>,
        step: Double
    ) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(title)
                    .font(.subheadline)
                    .foregroundStyle(AppTheme.primaryText)
                Spacer()
                Text(value)
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(AppTheme.subtle)
            }
            Slider(value: binding, in: range, step: step)
                .tint(AppTheme.accent)
                .accessibilityLabel(Text(title))
        }
    }

    private func doubleBinding(_ keyPath: WritableKeyPath<PTTransitionCustomization, Double>) -> Binding<Double> {
        Binding(
            get: { preferences.customization[keyPath: keyPath] },
            set: { newValue in
                updateCustomization { $0[keyPath: keyPath] = newValue }
            }
        )
    }

    private func boolBinding(_ keyPath: WritableKeyPath<PTTransitionCustomization, Bool>) -> Binding<Bool> {
        Binding(
            get: { preferences.customization[keyPath: keyPath] },
            set: { newValue in
                Haptics.selection()
                updateCustomization { $0[keyPath: keyPath] = newValue }
            }
        )
    }

    private func updateCustomization(_ change: (inout PTTransitionCustomization) -> Void) {
        var updated = preferences.customization
        change(&updated)
        let clamped = updated.clamped
        if clamped != preferences.customization {
            preferences.customization = clamped
        }
    }

    // MARK: Favorites + recents

    @ViewBuilder
    private var favoritesSection: some View {
        let favorites = PTTransitionStyle.allCases.filter { preferences.favoriteStyles.contains($0) }
        if !favorites.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                sectionTitle("Favorites")
                chipRow(favorites)
            }
        }
    }

    @ViewBuilder
    private var recentSection: some View {
        let recents = preferences.recentStyles
        if !recents.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                sectionTitle("Recently Used")
                chipRow(recents)
            }
        }
    }

    private func chipRow(_ styles: [PTTransitionStyle]) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(styles) { item in
                    let selected = preferences.style == item
                    Button {
                        selectStyle(item)
                    } label: {
                        Label(item.title, systemImage: item.symbol)
                            .font(.footnote.weight(.medium))
                            .padding(.horizontal, 12)
                            .padding(.vertical, 8)
                            .background(Capsule().fill(selected ? AppTheme.accent : AppTheme.secondaryBackground))
                            .foregroundStyle(selected ? accentForeground : AppTheme.primaryText)
                            .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(selected ? .isSelected : [])
                }
            }
            .padding(.horizontal, 4)
            .padding(.vertical, 2)
        }
        .scrollClipDisabled()
    }

    // MARK: Catalog

    private var catalogSection: some View {
        VStack(alignment: .leading, spacing: 18) {
            ForEach(PTTransitionCategory.allCases) { category in
                let styles = PTTransitionRegistry.search(searchText, in: PTTransitionStyle.styles(in: category))
                if !styles.isEmpty {
                    VStack(alignment: .leading, spacing: 10) {
                        sectionTitle(category.title)
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 152), spacing: 12)], spacing: 12) {
                            ForEach(styles) { item in
                                PTTransitionCard(
                                    style: item,
                                    isSelected: preferences.style == item,
                                    isFavorite: preferences.favoriteStyles.contains(item),
                                    onSelect: { selectStyle(item) },
                                    onToggleFavorite: {
                                        Haptics.selection()
                                        preferences.toggleFavorite(item)
                                    }
                                )
                            }
                        }
                    }
                }
            }
            if PTTransitionRegistry.search(searchText).isEmpty {
                Text("No styles match “\(searchText)”.")
                    .font(.subheadline)
                    .foregroundStyle(AppTheme.subtle)
                    .frame(maxWidth: .infinity, alignment: .center)
                    .padding(.vertical, 24)
            }
        }
    }

    private func selectStyle(_ item: PTTransitionStyle) {
        Haptics.selection()
        preferences.select(item)
        preview.replay(speed: speed)
    }

    // MARK: Reset

    private var resetSection: some View {
        Button(role: .destructive) {
            Haptics.notification(.warning)
            preferences.resetToDefault()
            preview.reset()
        } label: {
            Label("Reset to Default (Fluid)", systemImage: "arrow.counterclockwise")
                .font(.subheadline.weight(.semibold))
                .frame(maxWidth: .infinity, alignment: .center)
                .padding(.vertical, 14)
                .background(cardShape.fill(AppTheme.secondaryBackground))
        }
        .buttonStyle(.plain)
        .foregroundStyle(.red)
        .accessibilityIdentifier("pt-reset")
    }

    private func sectionTitle(_ title: String) -> some View {
        Text(title)
            .font(.title3.weight(.semibold))
            .foregroundStyle(AppTheme.primaryText)
            .padding(.horizontal, 2)
    }
}
