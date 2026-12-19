import OpenTuneCore
import SwiftUI

struct ShuffleModeSheet: View {
    @ObservedObject private var presenter = ShuffleModePresenter.shared
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var drift = false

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
                smartShuffleOption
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

    /// The Smart Shuffle entry: a quiet colour-washed card with a slow gradient
    /// drift instead of the plain glass row the other modes use.
    private var smartShuffleOption: some View {
        let selected = presenter.isShuffled && presenter.currentMode == .intelligent
        return Button {
            Haptics.selection()
            presenter.select(.intelligent)
            dismiss()
        } label: {
            HStack(spacing: AppSpacing.sm) {
                ShuffleModeIcon(mode: .intelligent, isShuffled: selected, inactiveTint: .white)
                    .frame(width: 30)
                    .symbolEffect(.pulse, options: .repeat(.periodic(delay: 2.4)), isActive: !reduceMotion && selected)

                VStack(alignment: .leading, spacing: 2) {
                    Text("Smart Shuffle")
                        .font(.body.weight(.semibold))
                        .foregroundStyle(.white)
                    Text("A personalized mix that adapts to your music taste and listening habits.")
                        .font(.caption)
                        .foregroundStyle(.white.opacity(0.78))
                        .fixedSize(horizontal: false, vertical: true)
                }
                .multilineTextAlignment(.leading)

                Spacer(minLength: AppSpacing.xs)

                Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 20))
                    .foregroundStyle(selected ? .white : .white.opacity(0.55))
            }
            .padding(.horizontal, AppSpacing.sm)
            .padding(.vertical, AppSpacing.sm)
            .frame(maxWidth: .infinity, minHeight: 56)
            .background {
                ZStack {
                    RoundedRectangle(cornerRadius: AppRadius.md, style: .continuous)
                        .fill(LinearGradient(
                            colors: [
                                AppTheme.accent.opacity(0.55),
                                Color(hue: 0.76, saturation: 0.42, brightness: 0.46),
                                Color(hue: 0.52, saturation: 0.38, brightness: 0.38),
                            ],
                            startPoint: drift ? .topLeading : .bottomLeading,
                            endPoint: drift ? .bottomTrailing : .topTrailing
                        ))
                    RoundedRectangle(cornerRadius: AppRadius.md, style: .continuous)
                        .fill(.white.opacity(selected ? 0.08 : 0))
                }
                .overlay(
                    RoundedRectangle(cornerRadius: AppRadius.md, style: .continuous)
                        .strokeBorder(.white.opacity(0.16), lineWidth: 0.5)
                )
                .shadow(color: AppTheme.accent.opacity(0.28), radius: selected ? 18 : 10, y: 6)
            }
            .contentShape(RoundedRectangle(cornerRadius: AppRadius.md, style: .continuous))
            .scaleEffect(selected ? 1.01 : 1)
        }
        .buttonStyle(.plain)
        .animation(reduceMotion ? nil : .smooth(duration: 0.35), value: selected)
        .onAppear {
            guard !reduceMotion else { return }
            withAnimation(.easeInOut(duration: 5).repeatForever(autoreverses: true)) {
                drift = true
            }
        }
        .accessibilityLabel("Smart Shuffle")
        .accessibilityValue(selected ? "Selected" : "")
        .accessibilityAddTraits(selected ? [.isSelected] : [])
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
