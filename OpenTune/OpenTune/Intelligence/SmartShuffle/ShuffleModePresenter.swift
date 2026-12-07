import OpenTuneCore
import SwiftUI

/// One place every Shuffle control calls. With the Smart Shuffle flag on it
/// presents the compact Shuffle Mode sheet; with the flag off it keeps ordinary
/// Shuffle working exactly as before and never exposes Smart Shuffle.
@MainActor
final class ShuffleModePresenter: ObservableObject {
    static let shared = ShuffleModePresenter()

    @Published var isPresented = false
    private weak var player: Player?
    private var pendingPlayback: (songs: [Song], source: PlaybackSource?)?

    private init() {}

    var smartShuffleAvailable: Bool {
        FeatureFlags.isEnabled(FeatureFlags.smartShuffle)
    }

    var currentMode: ShuffleMode {
        player?.shuffleMode ?? .standard
    }

    var isShuffled: Bool {
        player?.shuffled ?? false
    }

    /// Entry point for every shuffle button, menu item and command.
    /// `songs` is supplied by collection-level Shuffle buttons that start a new
    /// playback context; the toggle controls omit it.
    func activate(for player: Player, songs: [Song]? = nil, source: PlaybackSource? = nil) {
        self.player = player
        if let songs {
            pendingPlayback = (songs, source)
        } else {
            pendingPlayback = nil
        }
        if smartShuffleAvailable {
            isPresented = true
        } else {
            apply(.standard, for: player)
        }
    }

    func select(_ mode: ShuffleMode, for player: Player? = nil) {
        guard let target = player ?? self.player else {
            isPresented = false
            return
        }
        apply(mode, for: target)
        isPresented = false
    }

    func disableShuffle(for player: Player? = nil) {
        guard let target = player ?? self.player else {
            isPresented = false
            return
        }
        if let pending = pendingPlayback {
            pendingPlayback = nil
            target.play(pending.songs, source: pending.source)
        }
        if target.shuffled {
            target.toggleShuffle()
        }
        isPresented = false
    }

    private func apply(_ mode: ShuffleMode, for player: Player) {
        if let pending = pendingPlayback {
            pendingPlayback = nil
            player.play(pending.songs, source: pending.source)
        }
        player.selectShuffleMode(mode, enable: true)
    }
}

struct ShuffleModeIcon: View {
    var mode: ShuffleMode
    var isShuffled: Bool
    var size: CGFloat = 19

    var body: some View {
        Group {
            if mode == .intelligent {
                ZStack(alignment: .topTrailing) {
                    Image(systemName: "shuffle")
                    Image(systemName: "sparkles")
                        .font(.system(size: size * 0.42, weight: .bold))
                        .offset(x: size * 0.26, y: -size * 0.26)
                }
                .frame(width: size * 1.37, height: size * 1.26)
            } else {
                Image(systemName: "shuffle")
            }
        }
        .font(.system(size: size, weight: .semibold))
        .foregroundStyle(isShuffled ? AppTheme.accent : AppTheme.subtle)
        .accessibilityHidden(true)
    }
}

extension View {
    /// Attach once per presentation host (root and the full-screen player).
    /// The root host passes `suppressed: true` while the player cover is up, so
    /// only the visible host tries to present the sheet.
    func shuffleModeSheet(suppressed: Bool = false) -> some View {
        modifier(ShuffleModeSheetModifier(suppressed: suppressed))
    }
}

private struct ShuffleModeSheetModifier: ViewModifier {
    @ObservedObject private var presenter = ShuffleModePresenter.shared
    var suppressed = false

    private var presented: Binding<Bool> {
        suppressed
            ? .constant(false)
            : Binding(get: { presenter.isPresented }, set: { presenter.isPresented = $0 })
    }

    func body(content: Content) -> some View {
        content.sheet(isPresented: presented) {
            ShuffleModeSheet()
                .presentationDetents([.height(presenter.smartShuffleAvailable ? 312 : 236)])
                .presentationDragIndicator(.visible)
        }
    }
}
