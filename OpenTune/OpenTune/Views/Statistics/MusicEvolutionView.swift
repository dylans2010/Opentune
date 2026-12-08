import Charts
import OpenTuneCore
import SwiftUI

struct MusicEvolutionView: View {
    private struct Point: Identifiable {
        let series: String
        let bucket: String
        let order: Int
        let share: Double
        let plays: Int

        var id: String { "\(series)|\(order)" }
    }

    @State private var granularity = EvolutionGranularity.month
    @State private var span = 12
    @State private var activityMetric = 0

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: AppSpacing.lg) {
                HStack(spacing: AppSpacing.sm) {
                    Picker("Grouping", selection: $granularity) {
                        Text("Months").tag(EvolutionGranularity.month)
                        Text("Quarters").tag(EvolutionGranularity.quarter)
                        Text("Years").tag(EvolutionGranularity.year)
                    }
                    .pickerStyle(.segmented)
                    Menu {
                        Picker("Range", selection: $span) {
                            Text("Last 6").tag(6)
                            Text("Last 12").tag(12)
                            Text("Everything").tag(0)
                        }
                    } label: {
                        Label(span == 0 ? String(localized: "All") : String(localized: "Last \(span)"), systemImage: "calendar")
                            .font(.footnote.weight(.semibold))
                            .lineLimit(1)
                    }
                    .fixedSize()
                    .tint(AppTheme.textAccent)
                }
                .padding(AppSpacing.sm)
                .statisticsCard()
                StatisticsLoader(granularity) { [granularity] store in
                    try await store.evolution(granularity)
                } content: { report in
                    if report.isEmpty {
                        StatisticsEmptyState()
                    } else {
                        content(trimmed(report))
                    }
                }
            }
            .padding(AppSpacing.md)
            .statisticsPage()
        }
        .bottomScrollClearance()
        .background(AppTheme.background)
        .navigationTitle("Music Evolution")
        .navigationBarTitleDisplayMode(.large)
    }

    private func trimmed(_ report: EvolutionReport) -> EvolutionReport {
        guard span > 0, report.buckets.count > span else { return report }
        var result = report
        result.buckets = Array(report.buckets.suffix(span))
        result.artistSeries = report.artistSeries.map { trim($0) }
        result.genreSeries = report.genreSeries.map { trim($0) }
        return result
    }

    private func trim(_ series: EvolutionSeries) -> EvolutionSeries {
        var result = series
        result.plays = Array(series.plays.suffix(span))
        result.shares = Array(series.shares.suffix(span))
        return result
    }

    private func label(_ bucket: EvolutionBucket, in report: EvolutionReport) -> String {
        StatFormat.bucket(bucket.id, startDay: bucket.startDay, granularity: report.granularity)
    }

    @ViewBuilder
    private func content(_ report: EvolutionReport) -> some View {
        if let latest = report.buckets.last(where: { $0.plays > 0 }) {
            latestPeriod(latest, report: report)
        }
        let hasTime = report.buckets.contains(where: { $0.listenedMs > 0 })
        section("Activity", activityMetric == 0 || !hasTime ? String(localized: "Plays in each period") : String(localized: "Hours in each period")) {
            if hasTime {
                Picker("Measure", selection: $activityMetric) {
                    Text("Plays").tag(0)
                    Text("Hours").tag(1)
                }
                .pickerStyle(.segmented)
            }
            Chart(report.buckets) { bucket in
                let hours = Double(bucket.listenedMs) / 3_600_000
                BarMark(
                    x: .value("Period", label(bucket, in: report)),
                    y: activityMetric == 1 && hasTime ? .value("Hours", hours) : .value("Plays", Double(bucket.plays))
                )
                .foregroundStyle(AppTheme.accent.gradient)
                .cornerRadius(4)
                .accessibilityLabel(label(bucket, in: report))
                .accessibilityValue(activityMetric == 1 ? StatFormat.duration(bucket.listenedMs) : "\(StatFormat.plays(bucket.plays)), \(bucket.activeDays) days with listening")
            }
            .evolutionAxis()
            .evolutionScroll(report, label: label)
            .frame(height: 190)
            .animation(.snappy(duration: 0.3), value: activityMetric)
        }
        section("Discovery", "Songs and artists heard for the first time") {
            Chart(report.buckets) { bucket in
                BarMark(x: .value("Period", label(bucket, in: report)), y: .value("Count", bucket.newSongs))
                    .foregroundStyle(by: .value("Kind", String(localized: "New songs")))
                    .position(by: .value("Kind", String(localized: "New songs")))
                    .accessibilityLabel("\(label(bucket, in: report)), new songs")
                    .accessibilityValue("\(bucket.newSongs)")
                BarMark(x: .value("Period", label(bucket, in: report)), y: .value("Count", bucket.newArtists))
                    .foregroundStyle(by: .value("Kind", String(localized: "New artists")))
                    .position(by: .value("Kind", String(localized: "New artists")))
                    .accessibilityLabel("\(label(bucket, in: report)), new artists")
                    .accessibilityValue("\(bucket.newArtists)")
            }
            .chartForegroundStyleScale(range: [AppTheme.accent, AppTheme.accent.opacity(0.45)])
            .chartLegend(position: .top, alignment: .leading)
            .evolutionAxis()
            .evolutionScroll(report, label: label)
            .frame(height: 200)
            .accessibilityLabel("First-time songs and artists per period")
        }
        shares("Artists", "Share of plays for your most played artists", report.artistSeries, report: report)
        if !report.genreSeries.isEmpty {
            shares("Genres", "Share of plays by genre", report.genreSeries, report: report)
        }
        StatisticsFootnote(lines: footnotes(report))
    }

    private func footnotes(_ report: EvolutionReport) -> [String] {
        var lines: [String] = []
        if let since = report.trackedSince {
            lines.append(String(localized: "Based on listening recorded since \(since.formatted(date: .abbreviated, time: .omitted))."))
        }
        lines.append(String(localized: "The first period always looks like a burst of discovery because nothing was recorded before it."))
        lines.append(report.genreSeries.isEmpty
            ? String(localized: "None of the songs you played carry genre metadata, so there is no genre trend to show.")
            : StatisticsDefinitions.genres)
        return lines
    }

    private func latestPeriod(_ latest: EvolutionBucket, report: EvolutionReport) -> some View {
        VStack(alignment: .leading, spacing: AppSpacing.sm) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Latest Period")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(AppTheme.subtle)
                Text(label(latest, in: report))
                    .font(.title2.weight(.bold))
                    .foregroundStyle(AppTheme.primaryText)
            }
            StatisticsStatStrip(items: [
                .init(title: "Plays", value: latest.plays.formatted(), systemImage: "play.fill"),
                .init(title: "Songs", value: latest.uniqueSongs.formatted(), systemImage: "music.note"),
                .init(title: "Artists", value: latest.uniqueArtists.formatted(), systemImage: "music.mic"),
                .init(title: "New", value: StatFormat.percent(latest.discoveryRate), systemImage: "sparkles"),
            ])
            if !latest.topArtists.isEmpty {
                VStack(spacing: AppSpacing.xs) {
                    ForEach(latest.topArtists) { artist in
                        HStack(spacing: AppSpacing.sm) {
                            Text(artist.name)
                                .font(.subheadline.weight(.medium))
                                .foregroundStyle(AppTheme.primaryText)
                                .lineLimit(1)
                            Spacer()
                            Text(StatFormat.percent(artist.share))
                                .font(.caption.weight(.semibold).monospacedDigit())
                                .foregroundStyle(AppTheme.textAccent)
                            Text(StatFormat.plays(artist.plays))
                                .font(.caption.monospacedDigit())
                                .foregroundStyle(AppTheme.subtle)
                                .frame(minWidth: 60, alignment: .trailing)
                        }
                        .accessibilityElement(children: .combine)
                    }
                }
                .padding(AppSpacing.md)
                .statisticsCard()
            }
        }
    }

    private func section<Content: View>(_ title: LocalizedStringKey, _ strapline: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: AppSpacing.sm) {
            VStack(alignment: .leading, spacing: 1) {
                Text(title)
                    .font(.title3.weight(.bold))
                    .foregroundStyle(AppTheme.primaryText)
                    .accessibilityAddTraits(.isHeader)
                if !strapline.isEmpty {
                    Text(strapline)
                        .font(.subheadline)
                        .foregroundStyle(AppTheme.subtle)
                }
            }
            VStack(alignment: .leading, spacing: AppSpacing.sm, content: content)
                .padding(AppSpacing.md)
                .frame(maxWidth: .infinity, alignment: .leading)
                .statisticsCard()
        }
    }

    @ViewBuilder
    private func shares(_ title: LocalizedStringKey, _ strapline: String, _ series: [EvolutionSeries], report: EvolutionReport) -> some View {
        let points = series.flatMap { item in
            report.buckets.enumerated().compactMap { index, bucket -> Point? in
                guard index < item.shares.count else { return nil }
                return Point(series: item.name, bucket: label(bucket, in: report), order: index, share: item.shares[index], plays: item.plays[index])
            }
        }
        if !points.isEmpty {
            section(title, strapline) {
                Chart(points) { point in
                    if report.buckets.count > 1 {
                        LineMark(x: .value("Period", point.bucket), y: .value("Share", point.share * 100))
                            .foregroundStyle(by: .value("Name", point.series))
                            .interpolationMethod(.monotone)
                            .accessibilityLabel("\(point.series), \(point.bucket)")
                            .accessibilityValue("\(StatFormat.percent(point.share)), \(StatFormat.plays(point.plays))")
                    }
                    PointMark(x: .value("Period", point.bucket), y: .value("Share", point.share * 100))
                        .foregroundStyle(by: .value("Name", point.series))
                        .symbolSize(report.buckets.count > 1 ? 24 : 80)
                        .accessibilityLabel("\(point.series), \(point.bucket)")
                        .accessibilityValue("\(StatFormat.percent(point.share)), \(StatFormat.plays(point.plays))")
                }
                .chartYAxis {
                    AxisMarks { value in
                        AxisGridLine()
                        AxisValueLabel {
                            if let share = value.as(Double.self) { Text("\(Int(share))%") }
                        }
                    }
                }
                .chartLegend(position: .bottom, alignment: .leading)
                .evolutionAxis()
                .evolutionScroll(report, label: label)
                .frame(height: 240)
            }
        }
    }
}

private extension View {
    func evolutionAxis() -> some View {
        chartXAxis {
            AxisMarks(values: .automatic(desiredCount: 5)) { _ in
                AxisValueLabel(collisionResolution: .greedy, orientation: .horizontal)
                    .font(.caption2)
            }
        }
    }

    @ViewBuilder
    func evolutionScroll(_ report: EvolutionReport, label: (EvolutionBucket, EvolutionReport) -> String) -> some View {
        if report.buckets.count > 12 {
            chartScrollableAxes(.horizontal)
                .chartXVisibleDomain(length: 12)
                .chartScrollPosition(initialX: label(report.buckets[report.buckets.count - 12], report))
        } else {
            self
        }
    }
}
