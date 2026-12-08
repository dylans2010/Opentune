import OpenTuneCore
import SwiftUI

struct TransferOnboardingSheet: View {
    @Environment(\.dismiss) private var dismiss
    let startOpenShare: () -> Void

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: AppSpacing.lg) {
                    Image(systemName: "arrow.left.arrow.right.circle.fill")
                        .font(.system(size: 64))
                        .foregroundStyle(AppTheme.accent)
                        .accessibilityHidden(true)
                    Text("Bring Your Music")
                        .font(.largeTitle.bold())
                        .multilineTextAlignment(.center)
                    Text("Move playlists from Spotify or Apple Music into Listenify. Open Share reads the playlist from its link or a file, finds each song in Listenify's catalog, and creates the playlist for you.")
                        .font(.body)
                        .foregroundStyle(AppTheme.subtle)
                        .multilineTextAlignment(.center)
                    VStack(alignment: .leading, spacing: AppSpacing.sm) {
                        Label("Public playlist links", systemImage: "link")
                        Label("Playlist files: CSV, JSON, XML, M3U, XSPF and text", systemImage: "doc.text")
                        Label("Open Share playlist files", systemImage: "square.and.arrow.down")
                    }
                    .font(.subheadline)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .padding(AppSpacing.lg)
            }
            .safeAreaInset(edge: .bottom) {
                LiquidGlassContainer {
                    VStack(spacing: AppSpacing.sm) {
                        Button {
                            startOpenShare()
                        } label: {
                            Label(OpenShareEntry.title, systemImage: OpenShareEntry.symbol).frame(maxWidth: .infinity, minHeight: 44)
                        }
                        .liquidGlassButton(prominent: true)
                        .keyboardShortcut(.defaultAction)
                        Button {
                            dismiss()
                        } label: {
                            Text("Not Now").frame(maxWidth: .infinity, minHeight: 44)
                        }
                        .liquidGlassButton()
                        .keyboardShortcut(.cancelAction)
                    }
                }
                .padding(AppSpacing.md)
            }
        }
    }
}
