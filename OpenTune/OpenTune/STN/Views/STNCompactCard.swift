import SwiftUI
import OpenTuneCore

struct STNCompactCard: View {
    @State private var presented = false
    private let coordinator = STNCoordinator.shared

    var body: some View {
        let pick = coordinator.selected
        let tint = pick?.color.tint ?? Color.secondary
        Button { presented = true } label: {
            HStack(spacing: 14) {
                if let pick {
                    Artwork(url: pick.song.thumbnailUrl, corner: 14)
                        .frame(width: 68, height: 68)
                        .id(pick.id)
                } else {
                    Image(systemName: "music.note.list")
                        .font(.title2)
                        .frame(width: 52, height: 52)
                        .background(.quaternary, in: .rect(cornerRadius: 14))
                }
                VStack(alignment: .leading, spacing: 3) {
                    Label("Song to Note", systemImage: "bubble.left.fill")
                        .font(.caption.bold())
                    if let pick {
                        Text(pick.song.title).font(.headline)
                        Text(pick.song.artist).font(.subheadline).foregroundStyle(.secondary)
                        Text("\(pick.segment.section.title) · \(pick.segment.range)")
                            .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                    } else {
                        Text(coordinator.loading ? String(localized: "Finding highlights…") : String(localized: "Find a moment to share"))
                            .font(.subheadline)
                    }
                }
                .lineLimit(1)
                Spacer(minLength: 0)
                if pick != nil {
                    Circle().fill(tint.gradient).frame(width: 26, height: 26)
                        .overlay(Circle().stroke(.primary.opacity(0.12)))
                }
                Image(systemName: "chevron.right").font(.footnote.bold()).foregroundStyle(.secondary)
            }
            .padding(14)
            .background(LinearGradient(colors: [tint.opacity(0.25), tint.opacity(0.07)],
                                       startPoint: .topLeading, endPoint: .bottomTrailing),
                        in: .rect(cornerRadius: 24))
            .overlay(RoundedRectangle(cornerRadius: 24).stroke(tint.opacity(0.18)))
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .sheet(isPresented: $presented) {
            STNMainView()
                .presentationDragIndicator(.visible)
        }
    }
}
