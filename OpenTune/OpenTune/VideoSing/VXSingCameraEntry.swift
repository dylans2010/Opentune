import OpenTuneCore
import SwiftUI

enum VXVideoSing {
    /// Video Sing opens only when Sing is active for the playing song and the
    /// lyrics are available to show on the camera screen.
    @MainActor
    static func isReady(for player: Player) -> Bool {
        guard FeatureFlags.isEnabled(FeatureFlags.sing) else { return false }
        guard player.current != nil else { return false }
        guard case .ready = player.singState, player.singStemsActive else { return false }
        guard let lyrics = player.lyrics else { return false }
        return lyrics.lineTexts.contains { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    }
}

struct VXSingCameraButton: View {
    var chromeTint: Color = .white
    var action: () -> Void

    var body: some View {
        Button {
            Haptics.selection()
            action()
        } label: {
            Image(internalSymbol: .videoSing)
                .resizable()
                .scaledToFit()
                .symbolRenderingMode(.multicolor)
                .symbolVariant(.none)
                .fontWeight(.regular)
                .imageScale(.medium)
                .foregroundStyle(.primary)
                .frame(width: 22, height: 22)
                .frame(width: 40, height: 40)
        }
        .buttonStyle(.plain)
        .liquidGlass(in: Capsule(), tint: chromeTint.opacity(0.16), interactive: true)
        .accessibilityLabel("Sing Camera")
        .accessibilityHint("Opens the front camera with the lyrics so you can record yourself singing")
        .accessibilityIdentifier("lyrics-video-sing")
    }
}
