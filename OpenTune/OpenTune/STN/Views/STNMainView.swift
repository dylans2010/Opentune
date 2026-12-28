import SwiftUI
import OpenTuneCore

struct STNMainView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @EnvironmentObject private var library: Library
    @EnvironmentObject private var status: NowPlayingStatus
    @State private var coordinator = STNCoordinator.shared
    @State private var feedbackRequest: STNFeedbackRequest?
    @State private var archive: STNArchivePage?
    @State private var expressing = false
    @State private var confirmingUse = false

    private struct STNFeedbackRequest: Identifiable {
        let id = UUID()
        let pick: STNRecommendation
        let vote: STNVote
    }

    var body: some View {
        NavigationStack {
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(spacing: 22) {
                        STNDiscoverView(expressing: $expressing).id("preview")
                        if let pick = coordinator.selected {
                            STNNotePreviewView(pick: pick)
                            STNSegmentPreviewView(pick: pick)
                                .id(pick.momentID)
                            palette(pick)
                            actions(pick)
                            Text(pick.explanation)
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                                .frame(maxWidth: .infinity, alignment: .leading)
                            if pick.segments.count > 1 { passages(pick) }
                            if coordinator.picks.count > 1 { alternatives }
                            Text("Recreate this Note in Instagram. Suggested colors may differ from those available there.")
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        } else if coordinator.loading {
                            ProgressView("Finding highlights…").padding(.top, 100)
                        } else {
                            ContentUnavailableView {
                                Label("Find your first Note", systemImage: "music.note.list")
                            } description: {
                                if status.isPlaying {
                                    Text("Analysis resumes when your music pauses.")
                                } else {
                                    Text("Download a song or open its synced lyrics in Listenify to find a timed highlight.")
                                }
                            } actions: {
                                Button("Check Library") { coordinator.rescan() }.liquidGlassButton()
                            }
                        }
                    }
                    .frame(maxWidth: 540)
                    .padding(.horizontal, 22)
                    .padding(.bottom, 32)
                    .frame(maxWidth: .infinity)
                }
                .onChange(of: coordinator.selected?.momentID) {
                    proxy.scrollTo("preview", anchor: .top)
                }
            }
            .background {
                LinearGradient(colors: [(coordinator.selected?.color.tint ?? .clear).opacity(0.25), .clear],
                               startPoint: .top, endPoint: .center).ignoresSafeArea()
            }
            .navigationTitle("Song to Note")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close", systemImage: "xmark") { dismiss() }
                }
                ToolbarItem(placement: .primaryAction) {
                    Menu {
                        ForEach(STNArchivePage.allCases) { page in
                            Button(page.title, systemImage: page.symbol) { archive = page }
                        }
                        if coordinator.feedback.social.undo != nil {
                            Button("Undo Feedback", systemImage: "arrow.uturn.backward") {
                                coordinator.mutate(.undo, store: library.intelligenceStore)
                            }
                        }
                    } label: { Label("Note archive", systemImage: "tray.full") }
                }
            }
        }
        .onAppear { coordinator.viewing = true }
        .onDisappear { coordinator.endSession() }
        .animation(reduceMotion ? nil : .smooth(duration: 0.3), value: coordinator.selected?.selectionID)
        .sheet(item: $feedbackRequest) { request in
            STNFeedbackView(pick: request.pick, vote: request.vote)
        }
        .sheet(item: $archive) { page in STNArchiveView(page: page) }
        .sheet(isPresented: $expressing) { STNExpressionView() }
        .confirmationDialog("Did you use this Note?", isPresented: $confirmingUse, presenting: coordinator.selected) { pick in
            Button("Note Used") { respond(.used, pick) }
        }
        .task(id: coordinator.selected?.selectionID) {
            guard let pick = coordinator.selected else { return }
            await coordinator.shown(pick, store: library.intelligenceStore)
        }
        .alert("Song to Note", isPresented: Binding(get: { coordinator.error != nil }, set: { if !$0 { coordinator.error = nil } })) {
            Button("OK") { coordinator.error = nil }
        } message: {
            Text(coordinator.error ?? "")
        }
    }

    private func palette(_ pick: STNRecommendation) -> some View {
        VStack(spacing: 12) {
            if let original = pick.unavailableOriginalColor {
                HStack(spacing: 8) {
                    Circle().fill(original.tint).frame(width: 16, height: 16)
                        .overlay(Circle().stroke(.primary.opacity(0.15)))
                    Text("Original")
                    Text(verbatim: original.hex).monospaced()
                    Spacer()
                    Text("Unavailable")
                }
                .font(.footnote)
                .foregroundStyle(.secondary)
            }
            HStack {
                Text("Suggested color").font(.headline)
                Spacer()
                Text(verbatim: pick.color.hex).monospaced().font(.subheadline).foregroundStyle(.secondary)
            }
            HStack {
                ForEach(pick.colors, id: \.self) { color in
                    Button {
                        var updated = pick
                        updated.color = color
                        coordinator.select(updated)
                        coordinator.mutate(.observe(.color, updated), store: library.intelligenceStore)
                    } label: {
                        Circle().fill(color.tint)
                            .aspectRatio(1, contentMode: .fit).frame(maxWidth: 40, maxHeight: 40)
                            .overlay {
                                if color == pick.color {
                                    Image(systemName: "checkmark").bold().foregroundStyle(color.ink)
                                }
                            }
                            .padding(4)
                            .overlay(Circle().stroke(color == pick.color ? color.tint : .clear, lineWidth: 2))
                    }
                    .accessibilityLabel(Text(verbatim: color.hex))
                    .accessibilityAddTraits(color == pick.color ? .isSelected : [])
                    if color != pick.colors.last { Spacer(minLength: 0) }
                }
            }
        }
    }

    private func respond(_ vote: STNVote, _ pick: STNRecommendation, reasons: Set<STNReason> = []) {
        coordinator.submit(STNFeedback(vote: vote, reasons: reasons), for: pick, store: library.intelligenceStore)
    }

    private func actions(_ pick: STNRecommendation) -> some View {
        VStack(spacing: 12) {
            HStack(spacing: 12) {
                Button {
                    coordinator.submit(STNFeedback(vote: .accepted), for: pick, store: library.intelligenceStore)
                } label: {
                    Image(systemName: "hand.thumbsup").frame(width: 30, height: 34)
                }
                .liquidGlassButton().accessibilityLabel("Like this Note")
                Button {
                    feedbackRequest = STNFeedbackRequest(pick: pick, vote: .rejected)
                } label: {
                    Image(systemName: "hand.thumbsdown").frame(width: 30, height: 34)
                }
                .liquidGlassButton().accessibilityLabel("Dislike this Note")
                let saved = coordinator.feedback.social.saved[pick.momentID] != nil
                Button {
                    if saved { archive = .saved } else { respond(.saved, pick) }
                } label: {
                    Image(systemName: saved ? "bookmark.fill" : "bookmark").frame(width: 30, height: 34)
                }
                .liquidGlassButton()
                .accessibilityLabel(saved ? String(localized: "Saved Notes") : String(localized: "Save for Later"))
                if coordinator.picks.count > 1 {
                    Button {
                        coordinator.skip(library.intelligenceStore)
                    } label: {
                        Label("Next", systemImage: "forward.end.fill")
                            .font(.headline)
                            .frame(maxWidth: .infinity, minHeight: 36)
                            .foregroundStyle(pick.color.ink)
                    }
                    .liquidGlassButton(prominent: true, tint: pick.color.tint)
                    .accessibilityLabel("Next Recommendation")
                }
            }
            if coordinator.saving {
                ProgressView()
            } else {
                HStack(spacing: 18) {
                    Button("Submit Feedback") {
                        feedbackRequest = STNFeedbackRequest(pick: pick, vote: .general)
                    }
                    if coordinator.feedback.history.first?.feedback?.vote == .used &&
                        coordinator.feedback.history.first?.key == pick.momentID {
                        Button("Undo Feedback") { coordinator.mutate(.undo, store: library.intelligenceStore) }
                    } else {
                        Button("Note Used") { confirmingUse = true }
                    }
                    Menu {
                        Button("More Like This", systemImage: "plus.circle") { respond(.more, pick) }
                        Button("Less Like This", systemImage: "minus.circle") { respond(.less, pick) }
                        if pick.segments.count > 1 {
                            Button("Keep Song, Change Segment", systemImage: "waveform") { respond(.general, pick, reasons: [.part]) }
                        }
                        Button("Keep Song, Change Color", systemImage: "paintpalette") { respond(.general, pick, reasons: [.color]) }
                        if pick.segment.mood != nil {
                            Button("Keep Mood, Change Song", systemImage: "shuffle") { respond(.sameMood, pick) }
                        }
                        if coordinator.feedback.social.undo != nil {
                            Button("Undo Feedback", systemImage: "arrow.uturn.backward") {
                                coordinator.mutate(.undo, store: library.intelligenceStore)
                            }
                        }
                    } label: { Label("More", systemImage: "ellipsis.circle") }
                }
                .font(.subheadline.weight(.medium)).foregroundStyle(.primary)
            }
        }
        .disabled(coordinator.saving)
    }

    private func passages(_ pick: STNRecommendation) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Other moments").font(.title3.bold())
            ForEach(pick.segments) { clip in
                Button {
                    coordinator.choose(clip)
                    if let choice = coordinator.selected {
                        coordinator.mutate(.observe(.segment, choice), store: library.intelligenceStore)
                    }
                } label: {
                    HStack {
                        Image(systemName: clip.id == pick.segment.id ? "checkmark.circle.fill" : "waveform")
                            .foregroundStyle(clip.id == pick.segment.id ? pick.color.tint : Color.secondary)
                            .frame(width: 28)
                        Text(clip.section.title).font(.subheadline.weight(.medium))
                        Spacer()
                        Text(verbatim: clip.range).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                    }
                    .padding(.vertical, 8)
                    .contentShape(.rect)
                }.buttonStyle(.plain)
            }
        }
    }

    private var alternatives: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("More for your Note").font(.title3.bold())
            ForEach(coordinator.picks.dropFirst()) { pick in
                Button {
                    coordinator.select(pick)
                    coordinator.mutate(.observe(.song, pick), store: library.intelligenceStore)
                } label: {
                    STNTrackRow(song: pick.song, color: pick.color, detail: pick.segment.range)
                }
                .buttonStyle(.plain)
            }
        }
    }
}

private struct STNNotePreviewView: View {
    let pick: STNRecommendation

    var body: some View {
        VStack(spacing: 10) {
            Artwork(url: pick.song.thumbnailUrl, size: Art.header, corner: 28)
                .frame(width: 182, height: 182)
                .shadow(color: pick.color.tint.opacity(0.4), radius: 28, y: 10)
                .id(pick.id)
                .overlay(alignment: .bottom) {
                    HStack(spacing: 8) {
                        Image(systemName: "waveform")
                        Text(pick.segment.mood?.title ?? pick.segment.section.title)
                            .font(.subheadline.weight(.semibold))
                    }
                    .fixedSize()
                    .foregroundStyle(pick.color.ink)
                    .padding(.horizontal, 18).padding(.vertical, 10)
                    .background(pick.color.tint, in: .capsule)
                    .overlay(alignment: .bottomLeading) {
                        Circle().fill(pick.color.tint).frame(width: 12, height: 12).offset(x: 14, y: 4)
                        Circle().fill(pick.color.tint).frame(width: 5, height: 5).offset(x: 8, y: 11)
                    }
                    .offset(y: 14)
                }
                .padding(.vertical, 20)
            VStack(spacing: 4) {
                Text(pick.song.title).font(.title2.bold()).lineLimit(2)
                Text(pick.song.artist).font(.body).foregroundStyle(.secondary).lineLimit(2)
            }
            .multilineTextAlignment(.center)
        }
    }
}

struct STNTrackRow: View {
    let song: Song
    let color: STNColor
    let detail: String

    var body: some View {
        HStack(spacing: 12) {
            Artwork(url: song.thumbnailUrl, corner: 12).frame(width: 56, height: 56)
            VStack(alignment: .leading, spacing: 2) {
                Text(song.title).font(.headline)
                Text(song.artist).font(.subheadline).foregroundStyle(.secondary)
                Text(detail).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
            }.lineLimit(1)
            Spacer()
            Circle().fill(color.tint).frame(width: 22, height: 22)
        }.contentShape(.rect)
    }
}
