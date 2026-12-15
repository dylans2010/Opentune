import SwiftUI
import OpenTuneCore

enum STNArchivePage: String, CaseIterable, Identifiable {
    case archive, saved, collections, insights, replay
    var id: Self { self }
    var title: String {
        switch self {
        case .archive: String(localized: "Note archive")
        case .saved: String(localized: "Saved Notes")
        case .collections: String(localized: "Collections")
        case .insights: String(localized: "Note insights")
        case .replay: String(localized: "Note Replay")
        }
    }
    var symbol: String {
        switch self {
        case .archive: "clock.arrow.circlepath"
        case .saved: "bookmark"
        case .collections: "folder"
        case .insights: "chart.bar"
        case .replay: "calendar"
        }
    }
}

extension STNVote {
    var title: String {
        switch self {
        case .accepted: String(localized: "Liked")
        case .rejected: String(localized: "Disliked")
        case .general: String(localized: "Feedback")
        case .more: String(localized: "More Like This")
        case .less: String(localized: "Less Like This")
        case .used: String(localized: "Note Used")
        case .saved: String(localized: "Saved")
        case .sameMood: String(localized: "Keep Mood, Change Song")
        }
    }
}

struct STNArchiveView: View {
    let page: STNArchivePage
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var library: Library
    @State private var search = ""
    @State private var ascending = false
    @State private var vote: STNVote?
    @State private var unavailable = false
    private let coordinator = STNCoordinator.shared

    private var entries: [STNHistoryEntry] {
        let store = coordinator.feedback
        let items = page == .saved ? Array(store.social.saved.values) : store.history
        return items.filter { item in
            let values = [item.song.title, item.song.artist, item.request, item.segment.excerpt, item.segment.mood?.title]
            return (vote == nil || item.feedback?.vote == vote) &&
                (search.isEmpty || values.compactMap { $0 }.contains { $0.localizedCaseInsensitiveContains(search) })
        }.sorted { ascending ? $0.shownAt < $1.shownAt : $0.shownAt > $1.shownAt }
    }

    private func open(_ entry: STNHistoryEntry) {
        Task {
            if await coordinator.revisit(entry, store: library.intelligenceStore) { dismiss() }
            else { unavailable = true }
        }
    }

    var body: some View {
        NavigationStack {
            Group {
                switch page {
                case .archive, .saved:
                    let rows = entries
                    List(rows) { item in
                        Button { open(item) } label: {
                            VStack(alignment: .leading, spacing: 8) {
                                HStack {
                                    Text(item.shownAt, format: .dateTime.month().day().year().hour().minute())
                                    Spacer()
                                    if let vote = item.feedback?.vote { Text(vote.title) }
                                }.font(.caption).foregroundStyle(.secondary)
                                STNTrackRow(song: item.song, color: item.color, detail: item.segment.range + " · " + item.color.hex)
                                if let feedback = item.feedback {
                                    let reasons = feedback.reasons.map(\.title).sorted()
                                    if !reasons.isEmpty {
                                        Text(reasons.joined(separator: " · ")).font(.caption).foregroundStyle(.secondary)
                                    }
                                    if !feedback.text.isEmpty { Text(feedback.text).font(.footnote) }
                                }
                                if let request = item.request { Text(request).font(.footnote).foregroundStyle(.secondary) }
                            }.padding(.vertical, 4)
                        }.buttonStyle(.plain)
                        .contextMenu {
                            if page == .saved {
                                STNCollectionMenu(entry: item)
                                Button("Remove from Saved", role: .destructive) {
                                    coordinator.mutate(.unsave(item.key), store: library.intelligenceStore)
                                }
                            }
                        }
                    }
                    .searchable(text: $search)
                    .overlay { if rows.isEmpty { ContentUnavailableView("No Notes yet", systemImage: page.symbol) } }
                    .toolbar {
                        ToolbarItem(placement: .topBarLeading) {
                            Menu {
                                Button(ascending ? String(localized: "Newest first") : String(localized: "Oldest first")) {
                                    ascending.toggle()
                                }
                                if page == .archive {
                                    Picker("Feedback", selection: $vote) {
                                        Text("All").tag(nil as STNVote?)
                                        ForEach(STNVote.allCases, id: \.self) { item in Text(item.title).tag(Optional(item)) }
                                    }
                                }
                            } label: { Label("Filter", systemImage: "line.3.horizontal.decrease") }
                        }
                    }
                case .collections: STNCollectionsView(open: open)
                case .insights: STNInsightsView(history: coordinator.feedback.history)
                case .replay: STNReplayView(history: coordinator.feedback.history, open: open)
                }
            }
            .navigationTitle(page.title)
            .toolbar { Button("Done") { dismiss() } }
            .alert("This moment is no longer available in your library.", isPresented: $unavailable) {
                Button("OK") {}
            }
        }
    }
}

struct STNCollectionMenu: View {
    let entry: STNHistoryEntry
    @EnvironmentObject private var library: Library
    private let coordinator = STNCoordinator.shared

    var body: some View {
        let memory = coordinator.feedback.social
        let suggestions = memory.suggested(for: entry)
        ForEach(memory.collections) { collection in
            Button {
                coordinator.mutate(.toggle(collection.id, entry.key), store: library.intelligenceStore)
            } label: {
                let suggested = suggestions.first?.id == collection.id
                let member = collection.members.contains(entry.key)
                Label(collection.name, systemImage: member ? "checkmark" : (suggested ? "sparkles" : "folder"))
            }
        }
    }
}

struct STNCollectionsView: View {
    let open: (STNHistoryEntry) -> Void
    @EnvironmentObject private var library: Library
    @State private var name = ""
    @State private var editing: STNCollection?
    @State private var naming = false
    private let coordinator = STNCoordinator.shared

    var body: some View {
        let memory = coordinator.feedback.social
        List {
            Section {
                Button("New collection", systemImage: "folder.badge.plus") {
                    editing = nil
                    name = ""
                    naming = true
                }
                ForEach(memory.collections) { collection in
                    DisclosureGroup {
                        ForEach(collection.members.sorted(), id: \.self) { key in
                            if let item = memory.saved[key] {
                                Button { open(item) } label: {
                                    STNTrackRow(song: item.song, color: item.color, detail: item.segment.range)
                                }.buttonStyle(.plain)
                            }
                        }
                    } label: {
                        LabeledContent(collection.name, value: collection.members.count.formatted())
                    }
                    .swipeActions {
                        Button("Delete", role: .destructive) {
                            coordinator.mutate(.delete(collection.id), store: library.intelligenceStore)
                        }
                        Button("Rename") {
                            editing = collection
                            name = collection.name
                            naming = true
                        }.tint(.indigo)
                    }
                }
            }
            Section("Saved Notes") {
                ForEach(memory.saved.values.sorted { $0.shownAt > $1.shownAt }) { item in
                    Menu {
                        STNCollectionMenu(entry: item)
                    } label: {
                        HStack {
                            STNTrackRow(song: item.song, color: item.color, detail: item.segment.range)
                            Image(systemName: "folder.badge.plus")
                        }
                    }
                    .foregroundStyle(.primary)
                    .disabled(memory.collections.isEmpty)
                }
            }
        }
        .alert("Collection name", isPresented: $naming) {
            TextField("Name", text: $name)
            Button("Save") {
                let value = String(name.trimmingCharacters(in: .whitespacesAndNewlines).prefix(80))
                coordinator.mutate(editing.map { .rename($0.id, value) } ?? .create(value), store: library.intelligenceStore)
            }.disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            Button("Cancel", role: .cancel) {}
        }
    }
}
