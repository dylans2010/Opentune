import OpenTuneCore
import SwiftUI

/// The shuffle-mode selector. Deliberately small: advanced choices live in
/// Settings, so this sheet stays a one-tap decision.
struct ShuffleModeSheet: View {
    @ObservedObject private var presenter = ShuffleModePresenter.shared
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(spacing: AppSpacing.sm) {
            Text("Shuffle Mode")
                .font(.headline)
                .foregroundStyle(AppTheme.primaryText)
                .padding(.top, AppSpacing.sm)

            option(
                title: "Shuffle",
                description: "Play songs in a randomized order.",
                selected: presenter.isShuffled && presenter.currentMode == .standard,
                icon: ShuffleModeIcon(mode: .standard, isShuffled: presenter.isShuffled && presenter.currentMode == .standard)
            ) {
                presenter.select(.standard)
            }

            if presenter.smartShuffleAvailable {
                option(
                    title: "Smart Shuffle",
                    description: "A personalized mix that adapts to your music taste and listening habits.",
                    selected: presenter.isShuffled && presenter.currentMode == .intelligent,
                    icon: ShuffleModeIcon(mode: .intelligent, isShuffled: presenter.isShuffled && presenter.currentMode == .intelligent)
                ) {
                    presenter.select(.intelligent)
                }
            }

            option(
                title: "Off",
                description: "Play songs in their original order.",
                selected: !presenter.isShuffled,
                icon: ShuffleModeIcon(mode: .standard, isShuffled: false)
            ) {
                presenter.disableShuffle()
            }

            Spacer(minLength: 0)
        }
        .padding(.horizontal, AppSpacing.md)
        .padding(.bottom, AppSpacing.sm)
    }

    private func option(
        title: LocalizedStringKey,
        description: LocalizedStringKey,
        selected: Bool,
        icon: some View,
        action: @escaping () -> Void
    ) -> some View {
        Button {
            Haptics.selection()
            action()
            dismiss()
        } label: {
            HStack(spacing: AppSpacing.sm) {
                icon
                    .frame(width: 30)

                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.body.weight(.semibold))
                        .foregroundStyle(AppTheme.primaryText)
                    Text(description)
                        .font(.caption)
                        .foregroundStyle(AppTheme.subtle)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .multilineTextAlignment(.leading)

                Spacer(minLength: AppSpacing.xs)

                Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 20))
                    .foregroundStyle(selected ? AppTheme.accent : AppTheme.subtle.opacity(0.5))
            }
            .padding(.horizontal, AppSpacing.sm)
            .padding(.vertical, AppSpacing.sm)
            .frame(maxWidth: .infinity, minHeight: 56)
            .liquidGlass(
                in: RoundedRectangle(cornerRadius: AppRadius.md, style: .continuous),
                tint: selected ? AppTheme.accent.opacity(0.22) : nil,
                interactive: true
            )
            .contentShape(RoundedRectangle(cornerRadius: AppRadius.md, style: .continuous))
        }
        .buttonStyle(.plain)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.18), value: selected)
        .accessibilityLabel(Text(title))
        .accessibilityValue(Text(selected ? "Selected" : ""))
        .accessibilityAddTraits(selected ? [.isSelected] : [])
    }
}
