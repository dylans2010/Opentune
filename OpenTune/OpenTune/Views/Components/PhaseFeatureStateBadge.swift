import SwiftUI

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
            Label {
                Text(title)
            } icon: {
                Image.symbol(systemImage)
                    .symbolRenderingMode(InternalSymbols.symbol(named: systemImage) == nil ? nil : .multicolor)
            }
            PhaseFeatureStateBadge(flag)
        }
    }
}

extension FeatureDevelopmentPhase {
    var badgeColor: Color {
        switch self {
        case .internalPhase: return .red
        case .beta: return .yellow
        case .production: return .clear
        }
    }
}
