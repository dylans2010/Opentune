import SwiftUI

enum PKAppearance {
    static func color(hex: String) -> Color {
        let cleaned = hex.trimmingCharacters(in: CharacterSet(charactersIn: "#"))
        var value: UInt64 = 0
        Scanner(string: cleaned).scanHexInt64(&value)
        let r, g, b, a: Double
        switch cleaned.count {
        case 8:
            r = Double((value >> 24) & 0xFF) / 255
            g = Double((value >> 16) & 0xFF) / 255
            b = Double((value >> 8) & 0xFF) / 255
            a = Double(value & 0xFF) / 255
        case 6:
            r = Double((value >> 16) & 0xFF) / 255
            g = Double((value >> 8) & 0xFF) / 255
            b = Double(value & 0xFF) / 255
            a = 1
        default:
            r = 0.55; g = 0.55; b = 0.6; a = 1
        }
        return Color(red: r, green: g, blue: b, opacity: a)
    }

    static func planColor(_ plan: PKPlan) -> Color {
        color(hex: plan.accentColor)
    }

    static func secondaryColor(_ plan: PKPlan) -> Color {
        color(hex: plan.secondaryColor)
    }
}

struct PKPlanIcon: View {
    let plan: PKPlan
    var size: CGFloat = 52

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: size * 0.28, style: .continuous)
                .fill(
                    LinearGradient(
                        colors: [PKAppearance.planColor(plan), PKAppearance.secondaryColor(plan)],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )
            Image(systemName: plan.icon)
                .font(.system(size: size * 0.42, weight: .semibold))
                .foregroundStyle(.white)
                .symbolRenderingMode(.hierarchical)
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

struct PKPlanFeatureRow: View {
    let feature: PKFeature
    var isIncluded: Bool = true
    var showsIncludedState: Bool = false
    var tint: Color = AppTheme.accent

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: feature.icon)
                .font(.body.weight(.semibold))
                .foregroundStyle(isIncluded ? tint : .secondary)
                .frame(width: 30, height: 30)
                .background((isIncluded ? tint : Color.secondary).opacity(0.12), in: RoundedRectangle(cornerRadius: 8, style: .continuous))

            VStack(alignment: .leading, spacing: 2) {
                Text(feature.name)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(isIncluded ? AppTheme.primaryText : .secondary)
                if !feature.description.isEmpty {
                    Text(feature.description)
                        .font(.caption)
                        .foregroundStyle(AppTheme.subtle)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 4)
            if showsIncludedState {
                Image(systemName: isIncluded ? "checkmark.circle.fill" : "circle")
                    .foregroundStyle(isIncluded ? tint : Color.secondary.opacity(0.5))
                    .accessibilityLabel(isIncluded ? "Included" : "Not included")
            }
        }
        .padding(.vertical, 2)
        .accessibilityElement(children: .combine)
    }
}

struct PKPlanCard: View {
    let plan: PKPlan
    var badge: String?
    var isHighlighted: Bool = false

    var body: some View {
        HStack(spacing: 14) {
            PKPlanIcon(plan: plan)
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 8) {
                    Text(plan.name)
                        .font(.headline)
                        .foregroundStyle(AppTheme.primaryText)
                    if let badge {
                        Text(badge)
                            .font(.caption2.weight(.bold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 2)
                            .background(PKAppearance.planColor(plan), in: Capsule())
                    }
                }
                if !plan.shortDescription.isEmpty {
                    Text(plan.shortDescription)
                        .font(.caption)
                        .foregroundStyle(AppTheme.subtle)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if !plan.isFree {
                    Text(plan.isLifetime ? "Lifetime membership" : durationLabel)
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(PKAppearance.planColor(plan))
                }
            }
            Spacer(minLength: 0)
        }
        .padding()
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(AppTheme.secondaryBackground, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(isHighlighted ? PKAppearance.planColor(plan) : AppTheme.separator.opacity(0.35), lineWidth: isHighlighted ? 2 : 0.8)
        }
        .accessibilityElement(children: .combine)
    }

    private var durationLabel: String {
        guard let days = plan.durationDays else { return "Configurable duration" }
        if days % 365 == 0 { return "\(days / 365) year\(days == 365 ? "" : "s")" }
        if days % 30 == 0 { return "\(days / 30) month\(days == 30 ? "" : "s")" }
        return "\(days) days"
    }
}
