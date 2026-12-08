import SwiftUI

struct DJVoiceSpeakingIndicator: View {
    @ObservedObject private var coordinator = DJVoicePlaybackCoordinator.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Group {
            if coordinator.voiceState == .speaking {
                if reduceMotion {
                    Circle()
                        .fill(AppTheme.accent)
                        .frame(width: 8, height: 8)
                        .accessibilityLabel("DJ voice is speaking")
                } else {
                    HStack(alignment: .center, spacing: 2.5) {
                        ForEach(0..<3, id: \.self) { index in
                            Capsule()
                                .fill(AppTheme.accent)
                                .frame(width: 3, height: barHeight(for: index))
                        }
                    }
                    .frame(height: 16)
                    .animation(.linear(duration: 0.09), value: coordinator.speakingLevel)
                    .accessibilityLabel("DJ voice is speaking")
                }
            }
        }
        .accessibilityHidden(coordinator.voiceState != .speaking)
    }

    private func barHeight(for index: Int) -> CGFloat {
        let level = CGFloat(min(1, max(0, coordinator.speakingLevel)))
        let phase: CGFloat = [0.55, 1.0, 0.75][index]
        return 4 + 12 * level * phase
    }
}

extension DJVoicePlaybackCoordinator {
    var isSpeakingVoice: Bool { voiceState == .speaking }
}
