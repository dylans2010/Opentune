import SwiftUI
import OpenTuneCore

struct STNMainView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @EnvironmentObject private var library: Library
    @EnvironmentObject private var status: NowPlayingStatus
    @State private var coordinator = STNCoordinator.shared
    @State private var feedbackRequest: STNFeedbackRequest?
    @State private var history = false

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
                        if let pick = coordinator.selected {
                            STNNotePreviewView(pick: pick)
                                .id("preview")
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
                                Button("Check Library") { coordinator.rescan() }.buttonStyle(.glass)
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
                    Button("Recommendation history", systemImage: "clock.arrow.circlepath") { history = true }
                }
            }
        }
        .onAppear { coordinator.viewing = true }
        .onDisappear { coordinator.viewing = false }
        .animation(reduceMotion ? nil : .smooth(duration: 0.3), value: coordinator.selected?.selectionID)
        .sheet(item: $feedbackRequest) { request in
            STNFeedbackView(pick: request.pick, vote: request.vote)
        }
        .sheet(isPresented: $history) { STNHistoryView(entries: coordinator.feedback.history) }
        .task(id: coordinator.selected?.momentID) {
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
                    } label: {
                        Circle().fill(color.tint.gradient)
                            .frame(width: 40, height: 40)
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

    private func actions(_ pick: STNRecommendation) -> some View {
        VStack(spacing: 12) {
            HStack(spacing: 12) {
                Button {
                    coordinator.submit(STNFeedback(vote: .accepted), for: pick, store: library.intelligenceStore)
                } label: {
                    Image(systemName: "hand.thumbsup").frame(width: 30, height: 34)
                }
                .buttonStyle(.glass).accessibilityLabel("Like this Note")
                Button {
                    feedbackRequest = STNFeedbackRequest(pick: pick, vote: .rejected)
                } label: {
                    Image(systemName: "hand.thumbsdown").frame(width: 30, height: 34)
                }
                .buttonStyle(.glass).accessibilityLabel("Dislike this Note")
                if coordinator.picks.count > 1 {
                    Button {
                        coordinator.next()
                    } label: {
                        Label("Next", systemImage: "forward.end.fill")
                            .font(.headline)
                            .frame(maxWidth: .infinity, minHeight: 36)
                            .foregroundStyle(pick.color.ink)
                    }
                    .buttonStyle(.glassProminent).tint(pick.color.tint)
                    .accessibilityLabel("Next Recommendation")
                }
            }
            if coordinator.saving {
                ProgressView()
            } else {
                Button("Submit Feedback") {
                    feedbackRequest = STNFeedbackRequest(pick: pick, vote: .general)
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
                Button { coordinator.select(pick) } label: {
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

private struct STNHistoryView: View {
    let entries: [STNHistoryEntry]
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List(entries) { item in
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Text(item.shownAt, format: .dateTime.month().day().hour().minute())
                        Spacer()
                        if let vote = item.feedback?.vote {
                            switch vote {
                            case .accepted: Label("Liked", systemImage: "hand.thumbsup.fill")
                            case .rejected: Label("Disliked", systemImage: "hand.thumbsdown.fill")
                            case .general: Label("Feedback", systemImage: "text.bubble")
                            }
                        }
                    }.font(.caption).foregroundStyle(.secondary)
                    STNTrackRow(song: item.song, color: item.color, detail: item.segment.range + " · " + item.color.hex)
                }.padding(.vertical, 4)
            }
            .overlay { if entries.isEmpty { ContentUnavailableView("No Notes yet", systemImage: "clock") } }
            .navigationTitle("Note history")
            .toolbar {
                Button("Done") { dismiss() }
            }
        }
    }
}
