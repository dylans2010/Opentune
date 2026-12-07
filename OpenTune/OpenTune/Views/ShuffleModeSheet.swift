import OpenTuneCore
import SwiftUI

/// The two-mode selector. Deliberately small: advanced choices live in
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
                mode: .standard,
                title: "Shuffle",
                description: "Play songs in a randomized order.",
                icon: AnyView(Image(systemName: "shuffle"))
            )

            if presenter.smartShuffleAvailable {
                option(
                    mode: .intelligent,
                    title: "Smart Shuffle",
                    description: "A personalized mix that adapts to your music taste and listening habits.",
                    icon: AnyView(
                        ZStack(alignment: .topTrailing) {
                            Image(systemName: "shuffle")
                            Image(systemName: "sparkles")
                                .font(.system(size: 8, weight: .bold))
                                .offset(x: 5, y: -5)
                        }
                        .frame(width: 26, height: 24)
                    )
                )
            }

            Spacer(minLength: 0)
        }
        .padding(.horizontal, AppSpacing.md)
        .padding(.bottom, AppSpacing.sm)
        .background(AppTheme.background)
    }

    private func option(
        mode: ShuffleMode,
        title: LocalizedStringKey,
        description: LocalizedStringKey,
        icon: AnyView
    ) -> some View {
        let selected = presenter.currentMode == mode && presenter.isShuffled
        return Button {
            Haptics.selection()
            presenter.select(mode)
            dismiss()
        } label: {
            HStack(spacing: AppSpacing.sm) {
                icon
                    .font(.system(size: 19, weight: .semibold))
                    .foregroundStyle(selected ? AppTheme.accent : AppTheme.primaryText)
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
            .background(
                RoundedRectangle(cornerRadius: AppRadius.md, style: .continuous)
                    .fill(selected ? AppTheme.accent.opacity(0.12) : AppTheme.card)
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
