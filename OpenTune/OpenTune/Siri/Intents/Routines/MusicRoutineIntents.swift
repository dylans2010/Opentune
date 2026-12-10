import AppIntents
import Foundation

@available(iOS 27.0, *)
struct CreateListenifyMusicRoutineIntent: SiriCataloguedIntent {
    static let title: LocalizedStringResource = "Create Listenify Music Routine"
    static let description: IntentDescription? = IntentDescription(
        "Saves a named, structured music routine. Routines run when explicitly invoked; Listenify does not claim to schedule arbitrary Siri actions by itself.",
        categoryName: "Music Routines"
    )
    static let supportedModes: IntentModes = .background

    @Parameter(title: "Name") var name: String
    @Parameter(title: "Source") var source: ListenifyPlaylistSource?
    @Parameter(title: "Playlist") var playlist: ListenifyPlaylist?
    @Parameter(title: "Artist") var artist: String?
    @Parameter(title: "Album") var album: String?
    @Parameter(title: "Genre") var genre: String?
    @Parameter(title: "Mood") var mood: ListenifyMood?
    @Parameter(title: "Shuffle") var shuffle: ListenifyShuffleSetting?
    @Parameter(title: "DJ Mode") var djMode: ListenifyDJMode?
    @Parameter(title: "Audio Setting") var audioSetting: ListenifyAudioSetting?
    @Parameter(title: "Automatic Transitions", default: false) var automaticTransitions: Bool
    @Parameter(title: "Download Offline", default: false) var downloadOffline: Bool
    @Parameter(title: "Duration Minutes") var durationMinutes: Int?
    @Parameter(title: "Recommendation Kind") var recommendationKind: ListenifyRecommendationKind?
    @Parameter(title: "Excluded Artists") var excludedArtists: [String]?
    @Parameter(title: "Require Offline Music", default: false) var requiresOffline: Bool

    static var parameterSummary: some ParameterSummary {
        Summary("Create Listenify music routine \(\.$name)") {
            \.$source
            \.$playlist
            \.$mood
            \.$shuffle
            \.$djMode
            \.$downloadOffline
        }
    }

    @Dependency private var siri: SiriManager

    func perform() async throws -> some ReturnsValue<ListenifyMusicRoutine> & ProvidesDialog {
        let routine = try await siri.run(Self.catalog.id) { manager in
            let configuration = try manager.validatedRoutineConfiguration(
                source: source, playlist: playlist, artist: artist, album: album, genre: genre, mood: mood,
                shuffle: shuffle, djMode: djMode, audioSetting: audioSetting,
                automaticTransitions: automaticTransitions, downloadOffline: downloadOffline,
                durationMinutes: durationMinutes, recommendationKind: recommendationKind,
                excludedArtists: excludedArtists, requiresOffline: requiresOffline
            )
            return try manager.createRoutine(named: name, configuration: configuration)
        }
        return .result(value: routine, dialog: "Created the \(routine.name) music routine.")
    }

    static let catalog = SiriActionDescriptor(
        CreateListenifyMusicRoutineIntent.self, .musicRoutines, "calendar.badge.plus",
        examples: ["Create a morning music routine in Listenify", "Save a workout music routine in Listenify"],
        parameters: [.required("Name", "A unique routine name."), .optional("Source", "A music source."), .optional("Playlist", "A specific playlist."), .optional("Mood", "A mood."), .optional("Download Offline", "Whether to queue downloads."), .optional("Require Offline Music", "Use only downloaded music.")],
        content: ["Music routines"], features: [.playlists], keywords: ["routine", "create", "music"]
    )
}

@available(iOS 27.0, *)
struct RunListenifyMusicRoutineIntent: SiriCataloguedIntent {
    static let title: LocalizedStringResource = "Run Listenify Music Routine"
    static let description: IntentDescription? = IntentDescription(
        "Runs a saved music routine immediately: validates its source, applies configured audio options, optionally queues downloads and starts playback or a DJ session.",
        categoryName: "Music Routines"
    )
    static let supportedModes: IntentModes = .background

    @Parameter(title: "Routine") var routine: ListenifyMusicRoutine

    static var parameterSummary: some ParameterSummary {
        Summary("Run \(\.$routine) in Listenify")
    }

    @Dependency private var siri: SiriManager

    func perform() async throws -> some ReturnsValue<Int> & ProvidesDialog {
        let (count, queued, direction) = try await siri.run(Self.catalog.id, exclusive: true) { try await $0.executeRoutine(routine) }
        if let direction {
            return .result(value: count, dialog: "Started the \(routine.name) routine as a \(direction) DJ session with \(count) seeded songs.")
        }
        let downloads = queued > 0 ? " Queued \(queued) new downloads." : ""
        return .result(value: count, dialog: "Started the \(routine.name) routine with \(count) songs.\(downloads)")
    }

    static let catalog = SiriActionDescriptor(
        RunListenifyMusicRoutineIntent.self, .musicRoutines, "play.circle",
        examples: ["Run my morning music routine in Listenify", "Start my workout routine in Listenify"],
        parameters: [.required("Routine", "A saved music routine.")],
        content: ["Music routines"], features: [.playlists], keywords: ["routine", "run", "start", "music"]
    )
}

@available(iOS 27.0, *)
struct RenameListenifyMusicRoutineIntent: SiriCataloguedIntent {
    static let title: LocalizedStringResource = "Rename Listenify Music Routine"
    static let description: IntentDescription? = IntentDescription("Renames a saved music routine.", categoryName: "Music Routines")
    static let supportedModes: IntentModes = .background

    @Parameter(title: "Routine") var routine: ListenifyMusicRoutine
    @Parameter(title: "New Name") var newName: String

    static var parameterSummary: some ParameterSummary { Summary("Rename \(\.$routine) to \(\.$newName)") }
    @Dependency private var siri: SiriManager

    func perform() async throws -> some ReturnsValue<ListenifyMusicRoutine> & ProvidesDialog {
        let updated = try await siri.run(Self.catalog.id) { try $0.renameRoutine(routine, to: newName) }
        return .result(value: updated, dialog: "Renamed the routine to \(updated.name).")
    }

    static let catalog = SiriActionDescriptor(
        RenameListenifyMusicRoutineIntent.self, .musicRoutines, "pencil",
        examples: ["Rename my morning routine to Sunrise in Listenify"],
        parameters: [.required("Routine", "A saved routine."), .required("New Name", "The new unique name.")],
        content: ["Music routines"], features: [.playlists], keywords: ["routine", "rename"]
    )
}

@available(iOS 27.0, *)
struct ModifyListenifyMusicRoutineIntent: SiriCataloguedIntent {
    static let title: LocalizedStringResource = "Modify Listenify Music Routine"
    static let description: IntentDescription? = IntentDescription(
        "Updates only the supplied fields in a saved music routine. Unsupplied fields stay unchanged.",
        categoryName: "Music Routines"
    )
    static let supportedModes: IntentModes = .background

    @Parameter(title: "Routine") var routine: ListenifyMusicRoutine
    @Parameter(title: "Name") var name: String?
    @Parameter(title: "Source") var source: ListenifyPlaylistSource?
    @Parameter(title: "Playlist") var playlist: ListenifyPlaylist?
    @Parameter(title: "Artist") var artist: String?
    @Parameter(title: "Album") var album: String?
    @Parameter(title: "Genre") var genre: String?
    @Parameter(title: "Mood") var mood: ListenifyMood?
    @Parameter(title: "Shuffle") var shuffle: ListenifyShuffleSetting?
    @Parameter(title: "DJ Mode") var djMode: ListenifyDJMode?
    @Parameter(title: "Audio Setting") var audioSetting: ListenifyAudioSetting?
    @Parameter(title: "Automatic Transitions") var automaticTransitions: Bool?
    @Parameter(title: "Download Offline") var downloadOffline: Bool?
    @Parameter(title: "Duration Minutes") var durationMinutes: Int?
    @Parameter(title: "Recommendation Kind") var recommendationKind: ListenifyRecommendationKind?
    @Parameter(title: "Excluded Artists") var excludedArtists: [String]?
    @Parameter(title: "Require Offline Music") var requiresOffline: Bool?

    static var parameterSummary: some ParameterSummary {
        Summary("Modify \(\.$routine) in Listenify") {
            \.$source
            \.$playlist
            \.$mood
            \.$shuffle
            \.$downloadOffline
        }
    }

    @Dependency private var siri: SiriManager

    func perform() async throws -> some ReturnsValue<ListenifyMusicRoutine> & ProvidesDialog {
        let updated = try await siri.run(Self.catalog.id) { manager in
            try manager.modifyRoutine(
                routine, name: name, source: source, playlist: playlist, artist: artist, album: album, genre: genre,
                mood: mood, shuffle: shuffle, djMode: djMode, audioSetting: audioSetting,
                automaticTransitions: automaticTransitions, downloadOffline: downloadOffline,
                durationMinutes: durationMinutes, recommendationKind: recommendationKind,
                excludedArtists: excludedArtists, requiresOffline: requiresOffline
            )
        }
        return .result(value: updated, dialog: "Updated the \(updated.name) music routine.")
    }

    static let catalog = SiriActionDescriptor(
        ModifyListenifyMusicRoutineIntent.self, .musicRoutines, "slider.horizontal.3",
        examples: ["Change my morning routine to use recommendations in Listenify"],
        parameters: [.required("Routine", "A saved routine."), .optional("Source", "A replacement music source."), .optional("Playlist", "A replacement playlist.")],
        content: ["Music routines"], features: [.playlists], keywords: ["routine", "modify", "update"]
    )
}

@available(iOS 27.0, *)
struct DuplicateListenifyMusicRoutineIntent: SiriCataloguedIntent {
    static let title: LocalizedStringResource = "Duplicate Listenify Music Routine"
    static let description: IntentDescription? = IntentDescription("Copies a music routine and its structured configuration under a unique name.", categoryName: "Music Routines")
    static let supportedModes: IntentModes = .background

    @Parameter(title: "Routine") var routine: ListenifyMusicRoutine
    @Parameter(title: "Name") var name: String?

    static var parameterSummary: some ParameterSummary {
        Summary("Duplicate \(\.$routine)") { \.$name }
    }
    @Dependency private var siri: SiriManager

    func perform() async throws -> some ReturnsValue<ListenifyMusicRoutine> & ProvidesDialog {
        let copy = try await siri.run(Self.catalog.id) { try $0.duplicateRoutine(routine, name: name) }
        return .result(value: copy, dialog: "Created a copy named \(copy.name).")
    }

    static let catalog = SiriActionDescriptor(
        DuplicateListenifyMusicRoutineIntent.self, .musicRoutines, "plus.square.on.square",
        examples: ["Duplicate my workout routine in Listenify"],
        parameters: [.required("Routine", "A saved routine."), .optional("Name", "Name for the copy.")],
        content: ["Music routines"], features: [.playlists], keywords: ["routine", "duplicate", "copy"]
    )
}

@available(iOS 27.0, *)
struct DeleteListenifyMusicRoutineIntent: SiriCataloguedIntent {
    static let title: LocalizedStringResource = "Delete Listenify Music Routine"
    static let description: IntentDescription? = IntentDescription("Deletes a saved music routine. Music, playlists and listening history are not changed.", categoryName: "Music Routines")
    static let supportedModes: IntentModes = .foreground

    @Parameter(title: "Routine") var routine: ListenifyMusicRoutine

    static var parameterSummary: some ParameterSummary { Summary("Delete \(\.$routine) from Listenify") }
    @Dependency private var siri: SiriManager

    func perform() async throws -> some ProvidesDialog {
        try await requestConfirmation(actionName: .continue, dialog: "Delete the \(routine.name) music routine?")
        try await siri.run(Self.catalog.id) { try $0.deleteRoutine(routine) }
        return .result(dialog: "Deleted the \(routine.name) music routine.")
    }

    static let catalog = SiriActionDescriptor(
        DeleteListenifyMusicRoutineIntent.self, .musicRoutines, "trash",
        examples: ["Delete my old workout routine in Listenify"],
        parameters: [.required("Routine", "A saved routine.")],
        content: ["Music routines"], features: [.playlists], confirmation: true, keywords: ["routine", "delete", "remove"]
    )
}

@available(iOS 27.0, *)
struct GetListenifyMusicRoutinesIntent: SiriCataloguedIntent {
    static let title: LocalizedStringResource = "Get Listenify Music Routines"
    static let description: IntentDescription? = IntentDescription("Returns every music routine saved on this device, with its name, configuration summary and last-run date.", categoryName: "Music Routines")
    static let supportedModes: IntentModes = .background

    static var parameterSummary: some ParameterSummary { Summary("Get my Listenify music routines") }
    @Dependency private var siri: SiriManager

    func perform() async throws -> some ReturnsValue<[ListenifyMusicRoutine]> & ProvidesDialog {
        let routines = try await siri.run(Self.catalog.id) { $0.routines() }
        return .result(value: routines, dialog: routines.isEmpty ? "You have no saved music routines." : "You have \(routines.count) saved music routines.")
    }

    static let catalog = SiriActionDescriptor(
        GetListenifyMusicRoutinesIntent.self, .musicRoutines, "list.bullet.rectangle",
        examples: ["What music routines do I have in Listenify"],
        content: ["Music routines"], features: [.playlists], keywords: ["routine", "list", "get"]
    )
}

@available(iOS 27.0, *)
extension SiriActionRegistry {
    static let routineIntents: [any SiriCataloguedIntent.Type] = [
    CreateListenifyMusicRoutineIntent.self,
    RunListenifyMusicRoutineIntent.self,
    RenameListenifyMusicRoutineIntent.self,
    ModifyListenifyMusicRoutineIntent.self,
    DuplicateListenifyMusicRoutineIntent.self,
    DeleteListenifyMusicRoutineIntent.self,
    GetListenifyMusicRoutinesIntent.self,
    ]
}

