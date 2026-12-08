import SwiftUI
@preconcurrency import WhatsNewKit

struct WhatsNewSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    let announcement: WhatsNewAnnouncement

    var body: some View {
        let whatsNew = announcement.whatsNew
        let highlight = announcement.resolvedHighlightColor

        ScrollView {
            VStack(spacing: AppSpacing.xl) {
                Text(AttributedString(whatsNew.title.text.attributedString))
                    .font(.largeTitle.bold())
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 44)
                    .accessibilityAddTraits(.isHeader)

                LiquidGlassContainer(spacing: AppSpacing.sm) {
                    VStack(spacing: AppSpacing.sm) {
                        ForEach(Array(whatsNew.features.enumerated()), id: \.offset) { position, feature in
                            featureCard(feature, tint: announcement.color(forFeatureAt: position))
                        }
                    }
                }
            }
            .padding(.horizontal, AppSpacing.lg)
            .padding(.bottom, AppSpacing.lg)
            .frame(maxWidth: 560)
            .frame(maxWidth: .infinity)
        }
        .scrollIndicators(.hidden)
        .safeAreaInset(edge: .bottom) {
            Button {
                whatsNew.primaryAction.hapticFeedback?()
                dismiss()
                whatsNew.primaryAction.onDismiss?()
            } label: {
                Text(AttributedString(whatsNew.primaryAction.title.attributedString))
                    .font(.headline)
                    .foregroundStyle(whatsNew.primaryAction.foregroundColor)
                    .frame(maxWidth: .infinity)
                    .frame(minHeight: 34)
            }
            .liquidGlassButton(prominent: true, tint: whatsNew.primaryAction.backgroundColor)
            .controlSize(.large)
            .padding(.horizontal, AppSpacing.lg)
            .padding(.vertical, AppSpacing.sm)
            .frame(maxWidth: 560)
            .accessibilityIdentifier("whats-new-continue")
        }
        .background {
            WhatsNewBackdrop(colors: [highlight] + announcement.featureColors)
        }
        .presentationDetents([.large])
        .presentationDragIndicator(.visible)
        .interactiveDismissDisabled(false)
    }

    private func featureCard(_ feature: WhatsNew.Feature, tint: Color) -> some View {
        HStack(alignment: .center, spacing: AppSpacing.md) {
            feature.image.view()
            VStack(alignment: .leading, spacing: 3) {
                Text(AttributedString(feature.title.attributedString))
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(AppTheme.primaryText)
                    .fixedSize(horizontal: false, vertical: true)
                Text(AttributedString(feature.subtitle.attributedString))
                    .font(.subheadline)
                    .foregroundStyle(AppTheme.subtle)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(AppSpacing.md)
        .liquidGlass(in: RoundedRectangle(cornerRadius: AppRadius.lg, style: .continuous), tint: tint.opacity(0.07))
        .accessibilityElement(children: .combine)
    }
}

private struct WhatsNewBackdrop: View {
    let colors: [Color]

    private static let anchors: [UnitPoint] = [
        UnitPoint(x: 0.1, y: 0.05), UnitPoint(x: 0.95, y: 0.2), UnitPoint(x: 0.05, y: 0.6),
        UnitPoint(x: 0.9, y: 0.75), UnitPoint(x: 0.5, y: 1.0)
    ]

    var body: some View {
        ZStack {
            AppTheme.background
            ForEach(Array(colors.prefix(Self.anchors.count).enumerated()), id: \.offset) { position, color in
                RadialGradient(
                    colors: [color.opacity(0.26), color.opacity(0)],
                    center: Self.anchors[position],
                    startRadius: 0,
                    endRadius: 340
                )
            }
        }
        .ignoresSafeArea()
        .accessibilityHidden(true)
    }
}
