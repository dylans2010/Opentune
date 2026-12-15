import SwiftUI
import OpenTuneCore

struct STNInsightsEngine {
    let history: [STNHistoryEntry]
    var positives: [STNHistoryEntry] {
        history.filter { entry in
            guard let vote = entry.feedback?.vote else { return false }
            return [.accepted, .more, .used].contains(vote)
        }
    }

    static func top(_ entries: [STNHistoryEntry], _ key: (STNHistoryEntry) -> String?) -> String? {
        let counts = Dictionary(grouping: entries.compactMap(key), by: { $0 }).mapValues(\.count)
        guard let first = counts.sorted(by: { $0.value == $1.value ? $0.key < $1.key : $0.value > $1.value }).first else { return nil }
        return first.key + " · " + first.value.formatted()
    }
}

struct STNInsightsView: View {
    let history: [STNHistoryEntry]

    var body: some View {
        let positive = STNInsightsEngine(history: history).positives
        let used = Set(history.filter { $0.feedback?.vote == .used }.map(\.key))
        let moments = Set(history.map(\.key))
        List {
            if !history.isEmpty {
                Section("Recommendation history") {
                    LabeledContent("Unique moments", value: moments.count.formatted())
                    LabeledContent("Note Used", value: used.count.formatted())
                    LabeledContent("Use unconfirmed", value: moments.subtracting(used).count.formatted())
                    LabeledContent("Artists discovered", value: Set(history.filter { $0.discovery == true }.map(\.song.artist)).count.formatted())
                    ForEach(STNVote.allCases, id: \.self) { vote in
                        let count = history.filter { $0.feedback?.vote == vote }.count
                        if count > 0 && vote != .used { LabeledContent(vote.title, value: count.formatted()) }
                    }
                }
            }
            if !positive.isEmpty {
                Section("Most frequent in positive feedback") {
                    if let artist = STNInsightsEngine.top(positive, { $0.song.artist }) { LabeledContent("Artist", value: artist) }
                    if let mood = STNInsightsEngine.top(positive, { $0.segment.mood?.title }) { LabeledContent("Mood", value: mood) }
                    if let genre = STNInsightsEngine.top(positive, { $0.song.genre }) { LabeledContent("Genre", value: genre) }
                    if let language = STNInsightsEngine.top(positive, { item in
                        item.language.flatMap { Locale.current.localizedString(forLanguageCode: $0) }
                    }) { LabeledContent("Language", value: language) }
                    if let section = STNInsightsEngine.top(positive, { $0.segment.section.title }) {
                        LabeledContent("Segment", value: section)
                    }
                    if let color = STNInsightsEngine.top(positive, { STNColorEngine.supported.contains($0.color) ? $0.color.hex : nil }) {
                        LabeledContent("Color", value: color)
                    }
                }
            }
            STNEvolutionView(history: history)
        }
        .overlay { if history.isEmpty { ContentUnavailableView("No Notes yet", systemImage: "chart.bar") } }
    }
}

struct STNEvolutionView: View {
    let history: [STNHistoryEntry]

    var body: some View {
        let months = Dictionary(grouping: history) {
            Calendar.current.dateInterval(of: .month, for: $0.shownAt)?.start ?? $0.shownAt
        }
        if months.count > 1 {
            Section("Evolution") {
                ForEach(months.keys.sorted(by: >), id: \.self) { date in
                    let entries = months[date] ?? []
                    let likes = STNInsightsEngine(history: entries).positives
                    VStack(alignment: .leading) {
                        HStack {
                            Text(date, format: .dateTime.month(.wide).year()).bold()
                            Spacer()
                            Label(likes.count.formatted() + " / " + entries.count.formatted(), systemImage: "hand.thumbsup")
                        }
                        if let artist = STNInsightsEngine.top(likes, { $0.song.artist }) { Text(artist) }
                        if let mood = STNInsightsEngine.top(likes, { $0.segment.mood?.title }) { Text(mood) }
                    }
                }
            }
        }
    }
}

struct STNReplayView: View {
    let history: [STNHistoryEntry]
    let open: (STNHistoryEntry) -> Void

    var body: some View {
        let positive = STNInsightsEngine(history: history).positives
        let calendar = Calendar.current
        let anniversary = history.filter { item in
            calendar.component(.year, from: item.shownAt) < calendar.component(.year, from: .now) &&
            calendar.component(.month, from: item.shownAt) == calendar.component(.month, from: .now) &&
            calendar.component(.day, from: item.shownAt) == calendar.component(.day, from: .now)
        }
        let recent = Set(history.filter { Date.now.timeIntervalSince($0.shownAt) < 90 * 86400 }.map(\.key))
        List {
            if positive.isEmpty && anniversary.isEmpty {
                moments("Recommendation history", Array(history.prefix(10)))
            }
            moments("Note Anniversary", anniversary)
            moments("Forgotten Notes", positive.filter { !recent.contains($0.key) })
            moments("Note Used", positive.filter { $0.feedback?.vote == .used })
            moments("Liked", positive.filter { $0.feedback?.vote != .used })
            STNEvolutionView(history: history)
        }
        .overlay {
            if positive.isEmpty && anniversary.isEmpty && history.isEmpty {
                ContentUnavailableView("No Notes yet", systemImage: "calendar")
            }
        }
    }

    @ViewBuilder private func moments(_ title: LocalizedStringKey, _ items: [STNHistoryEntry]) -> some View {
        if !items.isEmpty {
            Section(title) {
                ForEach(items) { item in
                    Button { open(item) } label: {
                        STNTrackRow(song: item.song, color: item.color,
                                    detail: item.shownAt.formatted(date: .abbreviated, time: .omitted) + " · " + (item.segment.mood?.title ?? item.segment.section.title))
                    }.buttonStyle(.plain)
                }
            }
        }
    }
}
