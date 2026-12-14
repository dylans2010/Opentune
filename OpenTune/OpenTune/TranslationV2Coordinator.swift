import Foundation
import OpenTuneCore

@MainActor
enum translateLyricsWithModelV2 {
    private static weak var libraryRef: Library?
    private static weak var playerRef: Player?
    private static var didStart = false

    static func configure(library: Library, player: Player) {
        libraryRef = library
        playerRef = player
    }

    static func startTranslating() {
        guard !didStart, let library = libraryRef, let player = playerRef else { return }
        didStart = true
        Task(priority: .utility) {
            try? await Task.sleep(for: .seconds(6))
            guard !AppPerformanceSystem.shared.startup.isSafeMode else { return }
            guard ProcessInfo.processInfo.thermalState.rawValue < ProcessInfo.ThermalState.serious.rawValue else {
                try? await Task.sleep(for: .seconds(180))
                guard ProcessInfo.processInfo.thermalState.rawValue < ProcessInfo.ThermalState.serious.rawValue else { return }
                await enqueue(library: library, player: player)
                return
            }
            await enqueue(library: library, player: player)
        }
    }

    private static func enqueue(library: Library, player: Player) async {
        let manager = LyricsTranslationManager.shared
        let target = manager.effectiveTargetLanguage()
        let seedIds = Set(manager.v2MigrationSeeds().map(\.recordingId))

        func prioritized(_ songs: [Song]) -> [Song] {
            guard !seedIds.isEmpty else { return songs }
            return songs.sorted { lhs, rhs in
                let left = seedIds.contains(lhs.videoId)
                let right = seedIds.contains(rhs.videoId)
                return left == right ? false : left && !right
            }
        }

        var tiers: [(priority: LyricsTranslationPriority, songs: [Song])] = []
        if let current = player.current {
            tiers.append((.nowPlaying, [current]))
        }
        let upcoming = Array(player.upNext.prefix(24))
        if !upcoming.isEmpty {
            tiers.append((.upcoming, prioritized(upcoming)))
        }

        let frequent = library.allLibrarySongs
            .filter { library.playCount(for: $0.videoId) > 0 }
            .sorted { library.playCount(for: $0.videoId) > library.playCount(for: $1.videoId) }
            .prefix(250)
        if !frequent.isEmpty {
            tiers.append((.frequent, prioritized(Array(frequent))))
        }
        if !library.liked.isEmpty {
            tiers.append((.liked, prioritized(library.liked)))
        }
        let downloaded = library.downloads.map(\.song)
        if !downloaded.isEmpty {
            tiers.append((.downloaded, prioritized(downloaded)))
        }
        if !library.allLibrarySongs.isEmpty {
            tiers.append((.other, prioritized(library.allLibrarySongs)))
        }
        await manager.prepareLibrary(tiers, target: target)

        let byId = Dictionary(library.allLibrarySongs.map { ($0.videoId, $0) }, uniquingKeysWith: { first, _ in first })
        let seeds = manager.v2MigrationSeeds()
        let alternateTargets = Dictionary(grouping: seeds, by: \.targetLanguage)
            .filter { $0.key != target.minimalIdentifier }
        for (targetCode, targetSeeds) in alternateTargets {
            let songs = targetSeeds.compactMap { byId[$0.recordingId] }
            guard !songs.isEmpty else { continue }
            await manager.prepareLibrary(
                [(priority: .other, songs: songs)],
                target: Locale.Language(identifier: targetCode)
            )
        }
    }
}
