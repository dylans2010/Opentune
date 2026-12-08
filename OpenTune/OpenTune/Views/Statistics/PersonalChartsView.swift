import Charts
import OpenTuneCore
import SwiftUI

struct PersonalChartsView: View {
    @State private var period = StatisticsPeriod.week(containing: StatisticsDay.today(), firstWeekday: Calendar.current.firstWeekday)
    @State private var category = StatisticsRankedEntry.Kind.song
    @ScaledMetric(relativeTo: .caption) private var chartRowHeight: CGFloat = 36

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: AppSpacing.lg) {
                StatisticsPeriodBar(period: $period, kinds: [.day, .week, .month, .year, .allTime])
                Picker("Chart", selection: $category.animation(.snappy(duration: 0.25))) {
                    Text("Songs").tag(StatisticsRankedEntry.Kind.song)
                    Text("Artists").tag(StatisticsRankedEntry.Kind.artist)
                    Text("Albums").tag(StatisticsRankedEntry.Kind.album)
                    Text("Genres").tag(StatisticsRankedEntry.Kind.genre)
                }
                .pickerStyle(.segmented)
                StatisticsLoader(period) { [period] store in
                    try await store.summary(for: period, limit: 50)
                } content: { summary in
                    content(summary)
                }
            }
            .padding(AppSpacing.md)
            .statisticsPage()
        }
        .bottomScrollClearance()
        .background(AppTheme.background)
        .navigationTitle("Personal Charts")
        .navigationBarTitleDisplayMode(.large)
    }

    private func chartName(_ name: String) -> String {
        name.count > 30 ? String(name.prefix(30)).trimmingCharacters(in: .whitespaces) + "…" : name
    }

    private var emptyMessage: LocalizedStringKey {
        switch category {
        case .genre: return "None of the songs played in this period carry genre metadata."
        case .album: return "None of the songs played in this period carry album information."
        case .song, .artist: return "Listenify has no plays recorded for these dates."
        }
    }

    @ViewBuilder
    private func content(_ summary: PeriodSummary) -> some View {
        let entries = summary.entries(category)
        if entries.isEmpty {
            StatisticsEmptyState(title: "Nothing to chart for this period", message: emptyMessage)
        } else {
            let top = Array(entries.prefix(8))
            StatisticsSection(title: "Top \(top.count)", subtitle: StatFormat.period(summary.period)) {
            Chart(top) { entry in
                BarMark(x: .value("Plays", entry.plays), y: .value("Name", "\(entry.rank). \(chartName(entry.name))"))
                    .foregroundStyle(AppTheme.accent.gradient)
                    .cornerRadius(4)
                    .annotation(position: .trailing, spacing: 6) {
                        Text("\(entry.plays)")
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(AppTheme.subtle)
                    }
                    .accessibilityLabel("\(entry.rank). \(entry.name)")
                    .accessibilityValue("\(StatFormat.plays(entry.plays)), \(StatFormat.duration(entry.listenedMs))")
            }
            .chartXAxis(.hidden)
            .chartYAxis {
                AxisMarks { _ in AxisValueLabel(horizontalSpacing: 8).font(.caption.weight(.medium)) }
            }
            .frame(height: CGFloat(top.count) * chartRowHeight + 12)
            .padding(AppSpacing.md)
            .statisticsCard()
            .accessibilityLabel("Top \(top.count) by plays")
            }

            StatisticsSection(title: "Full Chart", subtitle: String(localized: "\(entries.count) ranked")) {
                VStack(spacing: AppSpacing.xs) {
                    ForEach(entries) { StatisticsRankRow(entry: $0, showsMovement: summary.comparedToPrevious) }
                }
                .padding(AppSpacing.md)
                .statisticsCard()
            }

            StatisticsFootnote(lines: footnotes(summary))
        }
    }

    private func footnotes(_ summary: PeriodSummary) -> [String] {
        var lines = [String(localized: "Ranked by plays, then listening time.")]
        if let previous = summary.period.previous {
            lines.append(
                summary.comparedToPrevious
                    ? String(localized: "Arrows compare positions with \(StatFormat.period(previous)).")
                    : String(localized: "No listening was recorded for \(StatFormat.period(previous)), so rank movement is not shown.")
            )
        }
        if category == .genre { lines.append(StatisticsDefinitions.genres) }
        if category == .artist { lines.append(StatisticsDefinitions.artists) }
        if summary.totals.untimedPlays > 0 { lines.append(StatisticsDefinitions.untimed) }
        return lines
    }
}
