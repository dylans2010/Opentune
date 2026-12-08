#if canImport(SwiftUI)
import OpenShareCore
import SwiftUI

// MARK: - Insights

struct OSInsightsView: View {
    @State private var playlist: OpenSharePlaylist?

    var body: some View {
        OSToolPage(title: "Playlist Insights", prompt: "See what a playlist is made of: its length, its artists, its decades and its versions.", playlist: $playlist) { playlist in
            OSInsightsContent(insights: OpenSharePlaylistInsights(playlist: playlist))
        }
    }
}

struct OSInsightsContent: View {
    let insights: OpenSharePlaylistInsights
    @Environment(\.osBrandAccent) private var accent

    private let columns = [GridItem(.adaptive(minimum: 140), spacing: OSMetrics.spacingS)]

    var body: some View {
        VStack(alignment: .leading, spacing: OSMetrics.spacingXL) {
            LazyVGrid(columns: columns, spacing: OSMetrics.spacingS) {
                OSStatTile(value: "\(insights.trackCount)", label: "Songs", symbol: "music.note").osAppear(0)
                OSStatTile(value: insights.tracksWithDuration > 0 ? Self.length(insights.totalDurationMs) : "—",
                           label: insights.tracksWithDuration < insights.trackCount ? "Length of \(insights.tracksWithDuration) timed songs" : "Total length",
                           symbol: "timer").osAppear(1)
                OSStatTile(value: "\(insights.uniqueArtists)", label: "Artists", symbol: "music.mic").osAppear(2)
                OSStatTile(value: insights.averageDurationMs.map(OpenShareTracklist.formatDuration) ?? "—", label: "Average song", symbol: "metronome").osAppear(3)
                OSStatTile(value: "\(insights.explicitCount)", label: "Marked explicit", symbol: "e.square").osAppear(4)
                OSStatTile(value: "\(insights.duplicateGroups)", label: insights.duplicateGroups == 1 ? "Song appears twice" : "Songs appear more than once", symbol: "square.on.square").osAppear(5)
            }

            if !insights.topArtists.isEmpty {
                VStack(alignment: .leading, spacing: OSMetrics.spacingS) {
                    OSSectionHeader(title: "Top Artists")
                    OSBarList(items: insights.topArtists.map { ($0.name, $0.count) }, tint: accent)
                }
                .osAppear(6)
            }

            if !insights.decades.isEmpty {
                VStack(alignment: .leading, spacing: OSMetrics.spacingS) {
                    OSSectionHeader(title: "Decades")
                    OSBarList(items: insights.decades.map { ($0.label, $0.count) }, tint: .orange)
                    if insights.tracksWithReleaseDate < insights.trackCount {
                        Text("\(insights.trackCount - insights.tracksWithReleaseDate) songs have no release date in the source.")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
                .osAppear(7)
            }

            if !insights.versionCounts.isEmpty {
                VStack(alignment: .leading, spacing: OSMetrics.spacingS) {
                    OSSectionHeader(title: "Versions")
                    OSFlowChips(items: insights.versionCounts.sorted { $0.value > $1.value }.map { "\(Self.versionName($0.key)) · \($0.value)" })
                }
                .osAppear(8)
            }

            if let longest = insights.longest, let shortest = insights.shortest, longest != shortest {
                VStack(alignment: .leading, spacing: OSMetrics.spacingS) {
                    OSSectionHeader(title: "Extremes")
                    VStack(spacing: 0) {
                        OSTrackLine(title: longest.title, subtitle: "Longest · \(longest.durationMs.map(OpenShareTracklist.formatDuration) ?? "")", symbol: "arrow.up.right", tint: .purple)
                            .padding(.vertical, 8)
                        Divider()
                        OSTrackLine(title: shortest.title, subtitle: "Shortest · \(shortest.durationMs.map(OpenShareTracklist.formatDuration) ?? "")", symbol: "arrow.down.right", tint: .teal)
                            .padding(.vertical, 8)
                    }
                    .padding(.horizontal, OSMetrics.spacingM)
                    .osCardBackground()
                }
                .osAppear(9)
            }

            Text("ISRC codes are known for \(insights.isrcCount) of \(insights.trackCount) songs; they make matching exact.")
                .font(.caption).foregroundStyle(.secondary)
        }
    }

    static func length(_ ms: Int64) -> String {
        let minutes = Int(ms / 60_000)
        return minutes >= 60 ? "\(minutes / 60) h \(minutes % 60) min" : "\(minutes) min"
    }

    static func versionName(_ key: String) -> String {
        switch key {
        case "radioEdit": return "Radio edit"
        case "spedUp": return "Sped up"
        default: return key.prefix(1).uppercased() + key.dropFirst()
        }
    }
}

struct OSBarList: View {
    let items: [(String, Int)]
    let tint: Color
    @State private var grown = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let maximum = max(1, items.map(\.1).max() ?? 1)
        VStack(spacing: OSMetrics.spacingS) {
            ForEach(Array(items.enumerated()), id: \.offset) { index, item in
                HStack(spacing: OSMetrics.spacingS) {
                    Text(item.0).font(.subheadline).lineLimit(1).frame(width: 120, alignment: .leading)
                    GeometryReader { geometry in
                        Capsule().fill(tint.gradient)
                            .frame(width: max(6, geometry.size.width * CGFloat(item.1) / CGFloat(maximum) * (grown ? 1 : 0.02)))
                            .animation(reduceMotion ? nil : OSMotion.entrance.delay(OSMotion.stagger(index)), value: grown)
                    }
                    .frame(height: 10)
                    Text("\(item.1)").font(.caption.monospacedDigit()).foregroundStyle(.secondary).frame(minWidth: 28, alignment: .trailing)
                }
                .accessibilityElement(children: .combine)
            }
        }
        .padding(OSMetrics.spacingM)
        .osCardBackground()
        .onAppear { grown = true }
    }
}

struct OSFlowChips: View {
    let items: [String]
    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: OSMetrics.spacingS) {
                ForEach(items, id: \.self) { item in
                    Text(item).font(.caption.weight(.semibold)).padding(.horizontal, 10).padding(.vertical, 6).osCardBackground(cornerRadius: 20)
                }
            }
        }
    }
}

// MARK: - Duplicates

struct OSDuplicatesView: View {
    @State private var playlist: OpenSharePlaylist?

    var body: some View {
        OSToolPage(title: "Find Duplicates", prompt: "Find songs that appear more than once. Live, remixed and other versions are different recordings and are kept.", playlist: $playlist) { playlist in
            let groups = OpenShareDuplicateFinder.groups(in: playlist.tracks)
            if groups.isEmpty {
                VStack(spacing: OSMetrics.spacingM) {
                    OSSuccessMark()
                    Text("No duplicates").font(.headline)
                    Text("Every song in this playlist appears once.").font(.subheadline).foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, OSMetrics.spacingXL)
            } else {
                let extras = groups.reduce(0) { $0 + $1.extras.count }
                VStack(alignment: .leading, spacing: OSMetrics.spacingS) {
                    OSSectionHeader(title: "Repeated Songs", count: groups.count)
                    ForEach(Array(groups.enumerated()), id: \.offset) { index, group in
                        HStack(spacing: OSMetrics.spacingM) {
                            Text("×\(group.tracks.count)")
                                .font(.headline.monospacedDigit()).foregroundStyle(.orange).frame(width: 40)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(group.keep.title).font(.body).lineLimit(1)
                                Text("\(group.keep.artistText) · positions \(group.tracks.map { "\($0.position + 1)" }.joined(separator: ", "))")
                                    .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                            }
                            Spacer(minLength: 0)
                        }
                        .padding(OSMetrics.spacingM)
                        .osCardBackground()
                        .osAppear(index)
                    }
                }
                let cleaned = OpenShareTrackTools.playlist(playlist, title: playlist.title, tracks: OpenShareDuplicateFinder.removingDuplicates(from: playlist.tracks))
                Text("Removing \(extras) repeat\(extras == 1 ? "" : "s") keeps the first appearance of each song: \(cleaned.tracks.count) songs remain.")
                    .font(.footnote).foregroundStyle(.secondary)
                OSPlaylistOutputActions(playlist: cleaned, primaryTitle: "Create Without Duplicates")
            }
        }
    }
}

// MARK: - Filters

struct OSFilterView: View {
    @State private var playlist: OpenSharePlaylist?
    @State private var filter = OpenShareTrackFilter()
    @State private var useMinimum = false
    @State private var useMaximum = false
    @State private var minimumMinutes = 1.0
    @State private var maximumMinutes = 8.0
    @State private var excludedArtistText = ""

    private static let versionOptions: [(String, OpenShareRecordingVersion)] = [
        ("Live", .live), ("Remixes", .remix), ("Acoustic", .acoustic), ("Instrumental", .instrumental), ("Karaoke", .karaoke),
        ("Sped Up", .spedUp), ("Slowed", .slowed), ("Demos", .demo), ("Extended", .extended), ("Radio Edits", .radioEdit),
    ]

    var body: some View {
        OSToolPage(title: "Smart Filters", prompt: "Keep only the songs you want: by explicit content, version, length or artist.", playlist: $playlist) { playlist in
            let effective = effectiveFilter
            let result = effective.apply(playlist.tracks)
            VStack(alignment: .leading, spacing: OSMetrics.spacingL) {
                VStack(alignment: .leading, spacing: OSMetrics.spacingM) {
                    Picker("Explicit Songs", selection: $filter.explicitness) {
                        Text("All").tag(OpenShareTrackFilter.Explicitness.any)
                        Text("Clean").tag(OpenShareTrackFilter.Explicitness.cleanOnly)
                        Text("Explicit").tag(OpenShareTrackFilter.Explicitness.explicitOnly)
                    }
                    .pickerStyle(.segmented)
                    Text("Leave out").font(.subheadline.weight(.semibold))
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 110), spacing: 8)], spacing: 8) {
                        ForEach(Self.versionOptions, id: \.0) { option in
                            let on = filter.excludedVersions.contains(option.1)
                            Button {
                                if on { filter.excludedVersions.remove(option.1) } else { filter.excludedVersions.insert(option.1) }
                            } label: {
                                Label(option.0, systemImage: on ? "minus.circle.fill" : "circle")
                                    .font(.caption.weight(.semibold)).frame(maxWidth: .infinity).padding(.vertical, 8)
                                    .foregroundStyle(on ? Color.white : Color.primary)
                                    .background(on ? AnyShapeStyle(Color.orange.gradient) : AnyShapeStyle(OSColor.cardBackground), in: Capsule())
                                    .contentTransition(.symbolEffect(.replace))
                            }
                            .buttonStyle(OSPressableStyle())
                        }
                    }
                    Toggle("Shortest length", isOn: $useMinimum.animation(OSMotion.content))
                    if useMinimum {
                        Stepper("At least \(Int(minimumMinutes)) min", value: $minimumMinutes, in: 1...20)
                    }
                    Toggle("Longest length", isOn: $useMaximum.animation(OSMotion.content))
                    if useMaximum {
                        Stepper("At most \(Int(maximumMinutes)) min", value: $maximumMinutes, in: 1...60)
                    }
                    TextField("Leave out artists (comma separated)", text: $excludedArtistText)
                        .textFieldStyle(.roundedBorder)
                    TextField("Title contains", text: $filter.titleContains)
                        .textFieldStyle(.roundedBorder)
                }
                .padding(OSMetrics.spacingM)
                .osCardBackground()

                HStack {
                    OSStatTile(value: "\(result.kept.count)", label: "Kept", symbol: "checkmark.circle")
                    OSStatTile(value: "\(result.removed.count)", label: "Left out", symbol: "minus.circle")
                }
                .animation(OSMotion.content, value: result.kept.count)
                if !result.removed.isEmpty {
                    OSTrackListSection(title: "Left Out", tracks: result.removed, limit: 50, symbol: "minus.circle", tint: .orange)
                }
                OSPlaylistOutputActions(playlist: OpenShareTrackTools.playlist(playlist, title: "\(playlist.title) (Filtered)", tracks: result.kept), primaryTitle: "Create Filtered Playlist")
                Text("Songs with no length in the source are never left out by a length rule.").font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    private var effectiveFilter: OpenShareTrackFilter {
        var value = filter
        value.minimumDurationSeconds = useMinimum ? Int(minimumMinutes * 60) : nil
        value.maximumDurationSeconds = useMaximum ? Int(maximumMinutes * 60) : nil
        value.excludedArtists = Set(excludedArtistText.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty })
        return value
    }
}

// MARK: - Sort

struct OSSortView: View {
    @State private var playlist: OpenSharePlaylist?
    @State private var order: OpenSharePlaylistOrder = .artist
    @State private var seed = UInt64.random(in: 1...UInt64.max)

    var body: some View {
        OSToolPage(title: "Sort & Shuffle", prompt: "Reorder a playlist by title, artist, album, length or release date — or shuffle it.", playlist: $playlist) { playlist in
            let sorted = order.apply(playlist.tracks, seed: seed)
            VStack(alignment: .leading, spacing: OSMetrics.spacingL) {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: OSMetrics.spacingS) {
                        ForEach(OpenSharePlaylistOrder.allCases) { option in
                            Button {
                                if option == .shuffled, order == .shuffled { seed = UInt64.random(in: 1...UInt64.max) }
                                order = option
                            } label: {
                                Label(option.title, systemImage: option.symbol)
                                    .font(.caption.weight(.semibold)).padding(.horizontal, 12).padding(.vertical, 8)
                                    .foregroundStyle(order == option ? Color.white : Color.primary)
                                    .background(order == option ? AnyShapeStyle(Color.accentColor.gradient) : AnyShapeStyle(OSColor.cardBackground), in: Capsule())
                            }
                            .buttonStyle(OSPressableStyle())
                        }
                    }
                }
                .sensoryFeedback(.selection, trigger: order)
                OSTrackListSection(title: order == .shuffled ? "Shuffled — tap Shuffled again for another order" : order.title, tracks: sorted, limit: 120)
                    .id("\(order.rawValue)-\(seed)")
                    .transition(.opacity)
                OSPlaylistOutputActions(playlist: OpenShareTrackTools.playlist(playlist, title: "\(playlist.title) (\(order.title))", tracks: sorted), primaryTitle: "Create Sorted Playlist")
            }
            .animation(OSMotion.content, value: order)
            .animation(OSMotion.content, value: seed)
        }
    }
}

// MARK: - Split

struct OSSplitView: View {
    enum Mode: String, CaseIterable, Identifiable {
        case count = "By Size", artist = "By Artist", decade = "By Decade", duration = "By Time"
        var id: String { rawValue }
    }

    @State private var playlist: OpenSharePlaylist?
    @State private var mode: Mode = .count
    @State private var size = 50
    @State private var minutes = 60

    var body: some View {
        OSToolPage(title: "Split Playlist", prompt: "Break a long playlist into smaller ones: every N songs, every hour, by artist or by decade.", playlist: $playlist) { playlist in
            let parts = split.apply(to: playlist)
            VStack(alignment: .leading, spacing: OSMetrics.spacingL) {
                Picker("Split", selection: $mode) { ForEach(Mode.allCases) { Text($0.rawValue).tag($0) } }
                    .pickerStyle(.segmented)
                if mode == .count {
                    Stepper("\(size) songs per playlist", value: $size, in: 5...500, step: 5)
                } else if mode == .duration {
                    Stepper("\(minutes) minutes per playlist", value: $minutes, in: 10...600, step: 10)
                }
                OSSectionHeader(title: "Playlists", count: parts.count)
                ForEach(Array(parts.prefix(60).enumerated()), id: \.offset) { index, part in
                    OSSplitPartRow(part: part).osAppear(index)
                }
                if parts.count > 60 {
                    Text("Showing the first 60 of \(parts.count) playlists.").font(.caption).foregroundStyle(.secondary)
                }
            }
            .animation(OSMotion.content, value: parts.count)
        }
    }

    private var split: OpenSharePlaylistSplit {
        switch mode {
        case .count: return .everyCount(size)
        case .artist: return .byArtist
        case .decade: return .byDecade
        case .duration: return .byDurationMinutes(minutes)
        }
    }
}

private struct OSSplitPartRow: View {
    let part: OpenSharePlaylist
    @State private var expanded = false

    var body: some View {
        VStack(alignment: .leading, spacing: OSMetrics.spacingS) {
            Button {
                withAnimation(OSMotion.content) { expanded.toggle() }
            } label: {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(part.title).font(.subheadline.weight(.semibold)).lineLimit(1).foregroundStyle(.primary)
                        Text("\(part.tracks.count) songs").font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Image(systemName: "chevron.down").rotationEffect(.degrees(expanded ? 180 : 0)).foregroundStyle(.secondary)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            if expanded {
                OSPlaylistOutputActions(playlist: part)
                    .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
        .padding(OSMetrics.spacingM)
        .osCardBackground()
    }
}

// MARK: - Compare

struct OSCompareView: View {
    enum Slice: String, CaseIterable, Identifiable {
        case shared = "In Both", left = "Only in First", right = "Only in Second"
        var id: String { rawValue }
    }

    @State private var left: OpenSharePlaylist?
    @State private var right: OpenSharePlaylist?
    @State private var slice: Slice = .shared
    @Environment(\.osBrandAccent) private var accent

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: OSMetrics.spacingXL) {
                if let left {
                    OSLoadedPlaylistHeader(playlist: left) { self.left = nil }
                } else {
                    OSPlaylistSourceView(title: "First playlist") { left = $0 }.osAppear()
                }
                if left != nil {
                    if let right {
                        OSLoadedPlaylistHeader(playlist: right) { self.right = nil }
                    } else {
                        OSPlaylistSourceView(title: "Second playlist") { right = $0 }.osAppear()
                    }
                }
                if let left, let right {
                    result(OpenSharePlaylistComparison(left: left.tracks, right: right.tracks), left: left, right: right)
                }
            }
            .padding(OSMetrics.spacingL)
            .osReadableWidth()
            .animation(OSMotion.content, value: left?.id)
            .animation(OSMotion.content, value: right?.id)
        }
        .background(OSColor.groupedBackground.ignoresSafeArea())
        .navigationTitle("Compare Playlists")
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
    }

    @ViewBuilder
    private func result(_ comparison: OpenSharePlaylistComparison, left: OpenSharePlaylist, right: OpenSharePlaylist) -> some View {
        HStack(spacing: OSMetrics.spacingL) {
            OSOverlapRing(value: comparison.overlap, tint: accent)
            VStack(alignment: .leading, spacing: 4) {
                Text("\(comparison.sharedCount) songs in both").font(.headline)
                Text("\(comparison.onlyLeft.count) only in the first, \(comparison.onlyRight.count) only in the second.")
                    .font(.subheadline).foregroundStyle(.secondary)
                if !comparison.versionVariants.isEmpty {
                    Text("\(comparison.versionVariants.count) are a different version of a song in the other playlist.")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
        }
        .padding(OSMetrics.spacingM)
        .osCardBackground()
        .osAppear()
        Picker("Show", selection: $slice) { ForEach(Slice.allCases) { Text($0.rawValue).tag($0) } }
            .pickerStyle(.segmented)
        let tracks: [OpenShareTrack] = switch slice {
        case .shared: comparison.sharedTracks.map(\.left)
        case .left: comparison.onlyLeft
        case .right: comparison.onlyRight
        }
        OSTrackListSection(title: slice.rawValue, tracks: tracks, limit: 150)
            .id(slice)
            .transition(.opacity)
        if !tracks.isEmpty {
            let base = slice == .right ? right : left
            OSPlaylistOutputActions(playlist: OpenShareTrackTools.playlist(base, title: "\(left.title) & \(right.title): \(slice.rawValue)", tracks: tracks), primaryTitle: "Create “\(slice.rawValue)” Playlist")
        }
    }
}

struct OSOverlapRing: View {
    let value: Double
    let tint: Color
    @State private var shown = 0.0

    var body: some View {
        ZStack {
            Circle().stroke(tint.opacity(0.15), lineWidth: 10)
            Circle().trim(from: 0, to: shown).stroke(tint.gradient, style: StrokeStyle(lineWidth: 10, lineCap: .round)).rotationEffect(.degrees(-90))
            Text("\(Int((value * 100).rounded()))%").font(.headline.monospacedDigit()).contentTransition(.numericText())
        }
        .frame(width: 76, height: 76)
        .onAppear { withAnimation(.spring(response: 0.9, dampingFraction: 0.8)) { shown = value } }
        .onChange(of: value) { _, new in withAnimation(OSMotion.content) { shown = new } }
        .accessibilityLabel("\(Int((value * 100).rounded())) percent overlap")
    }
}
#endif
