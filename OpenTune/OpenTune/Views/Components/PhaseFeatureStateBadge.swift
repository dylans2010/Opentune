import SwiftUI

/// Internal/Beta phase badge shown next to a feature's title.
///
/// Production features carry no badge. The phase comes from
/// `FeatureFlagsList.plist`, so the badge follows the flag declaration and
/// never needs its own switch:
///
/// ```swift
/// HStack {
///     Text("DJ")
///     PhaseFeatureStateBadge(FeatureFlags.dj)
/// }
/// ```
struct PhaseFeatureStateBadge: View {
    let identifier: String

    init(_ identifier: String) {
        self.identifier = identifier
    }

    var body: some View {
        if let phase = badgePhase {
            Text(phase.rawValue.uppercased())
                .font(.caption2.weight(.bold))
                .foregroundStyle(.white)
                .padding(.horizontal, 7)
                .padding(.vertical, 3)
                .background(phase.badgeColor, in: Capsule())
                .fixedSize()
                .accessibilityLabel("\(phase.rawValue) feature")
        }
    }

    private var badgePhase: FeatureDevelopmentPhase? {
        let phase = FeatureFlags.developmentPhase(identifier)
        return phase == .production ? nil : phase
    }
}

/// A feature's system image and title with its phase badge alongside.
///
/// Used for the feature rows in Settings so every non-production feature
/// announces its phase next to its name.
struct FeatureTitleLabel: View {
    let title: LocalizedStringKey
    let systemImage: String
    let flag: String

    init(_ title: LocalizedStringKey, systemImage: String, flag: String) {
        self.title = title
        self.systemImage = systemImage
        self.flag = flag
    }

    var body: some View {
        HStack(spacing: 6) {
            Label(title, systemImage: systemImage)
            PhaseFeatureStateBadge(flag)
        }
    }
}

extension FeatureDevelopmentPhase {
    /// Badge colour for a non-production phase; production is never badged.
    var badgeColor: Color {
        switch self {
        case .internalPhase: return .red
        case .beta: return .yellow
        case .production: return .clear
        }
    }
}
