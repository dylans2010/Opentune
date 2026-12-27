import AppIntents
import Foundation
import OpenTuneCore

@available(iOS 27.3, *)
@AppIntent(.tool)
struct DownloadListenifySongIntent: SiriCataloguedIntent {
    static let title: LocalizedStringResource = "Download Song in Listenify"
    static let description: IntentDescription? = IntentDescription(
        "Queues a song for download in Listenify so it can be played offline. Uses the song playing now when no song is given. The download continues in the background; this reports that it was queued, not that it finished.",
        categoryName: "Downloads",
        searchKeywords: ["download this song", "save offline", "make available offline"]
    )
    static let supportedModes: IntentModes = .background

    @Parameter(title: "Song", description: "The song to download. The current song is used when empty.")
    var song: ListenifySong?

    static var parameterSummary: some ParameterSummary {
        Summary("Download \(\.$song) in Listenify")
    }

    @Dependency private var siri: SiriManager

    func perform() async throws -> some IntentResult & ProvidesDialog {
        let title = try await siri.run(Self.catalog.id) { manager in
            let target = try song.map(manager.song(for:)) ?? manager.currentSong()
            _ = try manager.download([target], title: nil)
            return target.title
        }
        return .result(dialog: "Queued \(title) for download.")
    }

    static let catalog = SiriActionDescriptor(
        DownloadListenifySongIntent.self, .downloads, "arrow.down.circle",
        examples: ["Download this song in Listenify", "Download Blinding Lights in Listenify"],
        parameters: [.optional("Song", "Defaults to the song playing now.")],
        content: ["Songs"], features: [.downloads],
        keywords: ["download", "offline", "save"]
    )
}

@available(iOS 27.3, *)
struct DownloadListenifyPlaylistIntent: SiriCataloguedIntent {
    static let title: LocalizedStringResource = "Download Playlist in Listenify"
    static let description: IntentDescription? = IntentDescription(
        "Queues every song of a playlist that isn't downloaded yet for download in Listenify. Reports how many were queued.",
        categoryName: "Downloads"
    )
    static let supportedModes: IntentModes = .background

    @Parameter(title: "Playlist")
    var playlist: ListenifyPlaylist

    static var parameterSummary: some ParameterSummary {
        Summary("Download \(\.$playlist) in Listenify")
    }

    @Dependency private var siri: SiriManager

    func perform() async throws -> some ReturnsValue<Int> & ProvidesDialog {
        let queued = try await siri.run(Self.catalog.id) { manager in
            let resolved = try manager.playlist(for: playlist)
            guard !resolved.songs.isEmpty else { throw SiriError.emptyPlaylist }
            return try manager.download(resolved.songs, title: resolved.name)
        }
        if queued == 0 {
            return .result(value: queued, dialog: "Every song in \(playlist.title) is already downloaded.")
        }
        return .result(value: queued, dialog: "Queued \(queued) songs from \(playlist.title) for download.")
    }

    static let catalog = SiriActionDescriptor(
        DownloadListenifyPlaylistIntent.self, .downloads, "arrow.down.to.line.circle",
        examples: ["Download my Late Night playlist in Listenify"],
        parameters: [.required("Playlist", "One of your playlists.")],
        content: ["Playlists"], features: [.downloads, .playlists],
        keywords: ["download", "playlist", "offline"]
    )
}

@available(iOS 27.3, *)
struct DownloadListenifyAlbumIntent: SiriCataloguedIntent {
    static let title: LocalizedStringResource = "Download Album in Listenify"
    static let description: IntentDescription? = IntentDescription(
        "Queues the songs of an album in the library that aren't downloaded yet for download in Listenify.",
        categoryName: "Downloads"
    )
    static let supportedModes: IntentModes = .background

    @Parameter(title: "Album")
    var album: ListenifyAlbum

    static var parameterSummary: some ParameterSummary {
        Summary("Download \(\.$album) in Listenify")
    }

    @Dependency private var siri: SiriManager

    func perform() async throws -> some ReturnsValue<Int> & ProvidesDialog {
        let queued = try await siri.run(Self.catalog.id) { manager in
            let resolved = try manager.album(for: album)
            return try manager.download(resolved.songs, title: resolved.title)
        }
        if queued == 0 {
            return .result(value: queued, dialog: "\(album.title) is already downloaded.")
        }
        return .result(value: queued, dialog: "Queued \(queued) songs from \(album.title) for download.")
    }

    static let catalog = SiriActionDescriptor(
        DownloadListenifyAlbumIntent.self, .downloads, "square.and.arrow.down.on.square",
        examples: ["Download the album After Hours in Listenify"],
        parameters: [.required("Album", "An album in your library.")],
        content: ["Albums"], features: [.downloads],
        keywords: ["download", "album", "offline"]
    )
}

@available(iOS 27.3, *)
@AppIntent(.tool)
struct GetListenifyDownloadStatusIntent: SiriCataloguedIntent {
    static let title: LocalizedStringResource = "Read Listenify Download Status"
    static let description: IntentDescription? = IntentDescription(
        "Returns how many songs are downloaded in Listenify, how many downloads are active, queued, paused or failed, the overall progress of unfinished downloads, and the storage downloads use. Read-only.",
        categoryName: "Downloads",
        searchKeywords: ["download progress", "are my downloads done", "pending downloads", "how much storage"]
    )
    static let supportedModes: IntentModes = .background

    @Dependency private var siri: SiriManager

    func perform() async throws -> some ReturnsValue<ListenifyDownloadStatus> & ProvidesDialog {
        let status = try await siri.run(Self.catalog.id) { await $0.downloadStatus() }
        let pending = status.activeCount + status.queuedCount + status.pausedCount
        if pending == 0 {
            return .result(value: status, dialog: "\(status.downloadedCount) songs are downloaded, using \(status.storageMegabytes) megabytes. Nothing is downloading.")
        }
        return .result(value: status, dialog: "\(pending) downloads are unfinished at \(status.progressPercent) percent. \(status.downloadedCount) songs are already downloaded.")
    }

    static let catalog = SiriActionDescriptor(
        GetListenifyDownloadStatusIntent.self, .downloads, "chart.bar.xaxis",
        examples: ["How are my downloads going in Listenify?", "How much storage do Listenify downloads use?"],
        features: [.downloads],
        keywords: ["download", "progress", "pending", "storage"],
        preview: .downloadStatus
    )
}

@available(iOS 27.3, *)
struct ControlListenifyDownloadsIntent: SiriCataloguedIntent {
    static let title: LocalizedStringResource = "Control Listenify Downloads"
    static let description: IntentDescription? = IntentDescription(
        "Pauses, resumes, retries or cancels Listenify's unfinished downloads. Finished downloads are never removed by this action.",
        categoryName: "Downloads"
    )
    static let supportedModes: IntentModes = .background

    @Parameter(title: "Action")
    var control: ListenifyDownloadControl

    static var parameterSummary: some ParameterSummary {
        Summary("\(\.$control) in Listenify")
    }

    @Dependency private var siri: SiriManager

    func perform() async throws -> some ReturnsValue<Int> & ProvidesDialog {
        let count = try await siri.run(Self.catalog.id) { try await $0.controlDownloads(control) }
        switch control {
        case .pauseAll: return .result(value: count, dialog: count == 0 ? "No downloads are running." : "Paused \(count) downloads.")
        case .resumeAll: return .result(value: count, dialog: count == 0 ? "No downloads are paused." : "Resumed \(count) downloads.")
        case .retryFailed: return .result(value: count, dialog: count == 0 ? "No downloads have failed." : "Retrying \(count) downloads.")
        case .cancelAll: return .result(value: count, dialog: count == 0 ? "No downloads are unfinished." : "Cancelled \(count) downloads.")
        }
    }

    static let catalog = SiriActionDescriptor(
        ControlListenifyDownloadsIntent.self, .downloads, "pause.circle",
        examples: ["Pause downloads in Listenify", "Resume downloads in Listenify", "Retry failed downloads in Listenify"],
        parameters: [.required("Action", "Pause, Resume, Retry Failed or Cancel.")],
        features: [.downloads],
        keywords: ["pause", "resume", "retry", "cancel", "downloads"]
    )
}

@available(iOS 27.3, *)
struct CancelListenifyDownloadIntent: SiriCataloguedIntent {
    static let title: LocalizedStringResource = "Cancel Song Download in Listenify"
    static let description: IntentDescription? = IntentDescription("Cancels the unfinished download of one song in Listenify.", categoryName: "Downloads")
    static let supportedModes: IntentModes = .background

    @Parameter(title: "Song", description: "A song that is downloading or queued.")
    var song: ListenifySong

    static var parameterSummary: some ParameterSummary {
        Summary("Cancel downloading \(\.$song) in Listenify")
    }

    @Dependency private var siri: SiriManager

    func perform() async throws -> some IntentResult & ProvidesDialog {
        try await siri.run(Self.catalog.id) { try $0.cancelDownload(song) }
        return .result(dialog: "Cancelled the download of \(song.title).")
    }

    static let catalog = SiriActionDescriptor(
        CancelListenifyDownloadIntent.self, .downloads, "xmark.circle",
        examples: ["Cancel downloading Blinding Lights in Listenify"],
        parameters: [.required("Song", "A song that is downloading.")],
        content: ["Songs"], features: [.downloads],
        keywords: ["cancel", "download"]
    )
}

@available(iOS 27.3, *)
struct RemoveListenifyDownloadIntent: SiriCataloguedIntent {
    static let title: LocalizedStringResource = "Remove Download in Listenify"
    static let description: IntentDescription? = IntentDescription(
        "Deletes the downloaded file of one song from this device after asking for confirmation. The song stays in the library and can be streamed or downloaded again.",
        categoryName: "Downloads"
    )
    static let supportedModes: IntentModes = .background
    static let authenticationPolicy: IntentAuthenticationPolicy = .requiresAuthentication

    @Parameter(title: "Song", description: "A downloaded song.")
    var song: ListenifySong

    static var parameterSummary: some ParameterSummary {
        Summary("Remove the download of \(\.$song) in Listenify")
    }

    @Dependency private var siri: SiriManager

    func perform() async throws -> some IntentResult & ProvidesDialog {
        try await requestConfirmation(actionName: .continue, dialog: "Remove the download of \(song.title) from this device?")
        let title = try await siri.run(Self.catalog.id) { try $0.removeDownload(song) }
        return .result(dialog: "Removed the download of \(title).")
    }

    static let catalog = SiriActionDescriptor(
        RemoveListenifyDownloadIntent.self, .downloads, "trash.circle",
        examples: ["Remove the download of Blinding Lights in Listenify"],
        parameters: [.required("Song", "A downloaded song.")],
        content: ["Downloaded songs"], features: [.downloads],
        confirmation: true,
        keywords: ["remove", "delete", "download"]
    )
}

@available(iOS 27.3, *)
extension SiriActionRegistry {
    static let downloadIntents: [any SiriCataloguedIntent.Type] = [
        DownloadListenifySongIntent.self, DownloadListenifyPlaylistIntent.self, DownloadListenifyAlbumIntent.self,
        GetListenifyDownloadStatusIntent.self, ControlListenifyDownloadsIntent.self, CancelListenifyDownloadIntent.self,
        RemoveListenifyDownloadIntent.self,
    ]
}
