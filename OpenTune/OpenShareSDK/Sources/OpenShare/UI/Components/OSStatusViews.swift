#if canImport(SwiftUI)
import OpenShareCore
import SwiftUI

extension OpenShareTrackTransferState {
    var color: Color {
        switch self {
        case .queued: return OSColor.queued
        case .inProgress: return OSColor.inProgress
        case .done: return OSColor.done
        case .error: return OSColor.error
        }
    }
}

struct OSStatusBadge: View {
    let state: OpenShareTrackTransferState
    var showsLabel = true

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(spacing: OSMetrics.spacingXS) {
            symbol
            if showsLabel {
                Text(state.label)
                    .font(.caption.weight(.semibold))
                    .lineLimit(1)
            }
        }
        .foregroundStyle(state.color)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(state.label)
    }

    @ViewBuilder
    private var symbol: some View {
        let image = Image(systemName: state.symbolName).font(.body.weight(.semibold)).imageScale(.medium)
        if state == .inProgress, !reduceMotion {
            image.symbolEffect(.rotate, options: .repeat(.continuous))
        } else {
            image
        }
    }
}

struct OSProviderChip: View {
    let provider: OpenShareProviderID
    let name: String

    var body: some View {
        Label {
            Text(name)
        } icon: {
            if ThirdPartyIcons.hasLogo(provider) {
                ThirdPartyIconView(provider: provider, size: 18)
            } else {
                Image(systemName: Self.symbol(for: provider))
            }
        }
            .font(.caption.weight(.semibold))
            .foregroundStyle(provider.osBrandColor)
            .lineLimit(1)
            .padding(.horizontal, OSMetrics.spacingS)
            .padding(.vertical, 4)
            .background(OSColor.cardBackground, in: Capsule())
            .accessibilityLabel("Source: \(name)")
    }

    static func symbol(for provider: OpenShareProviderID) -> String {
        provider.osSymbol
    }
}

extension OpenShareTransferOutcome {
    var title: String { OSTransferReport.outcomeTitle(self) }

    var symbolName: String {
        switch self {
        case .completed: return "checkmark.circle.fill"
        case .completedWithErrors: return "exclamationmark.triangle.fill"
        case .failed: return "xmark.octagon.fill"
        case .cancelled: return "slash.circle.fill"
        }
    }

    var color: Color {
        switch self {
        case .completed: return OSColor.done
        case .completedWithErrors: return .orange
        case .failed: return OSColor.error
        case .cancelled: return .secondary
        }
    }
}
#endif
