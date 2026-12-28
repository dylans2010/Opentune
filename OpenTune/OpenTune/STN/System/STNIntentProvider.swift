import AppIntents
import Foundation
import OpenTuneCore

enum STNAction: String, AppEnum {
    case open, find, daily, feeling, romantic, nostalgic, energetic, mysterious, another, preview, save
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Song to Note"
    static let caseDisplayRepresentations: [Self: DisplayRepresentation] = [
        .open: "Open Song to Note", .find: "Find a Note", .daily: "Daily Note", .feeling: "Express Yourself",
        .romantic: "Romantic", .nostalgic: "Nostalgic", .energetic: "Energetic", .mysterious: "Mysterious",
        .another: "Next Recommendation", .preview: "Play preview", .save: "Save for Later"
    ]
}

@available(iOS 26.0, *)
struct STNIntent: SiriCataloguedIntent {
    static let title: LocalizedStringResource = "Song to Note"
    static let description = IntentDescription("Find, preview or save a Note in Listenify.", categoryName: "Recommendations")
    static let supportedModes: IntentModes = .foreground
    @Dependency private var siri: SiriManager
    @Parameter(title: "Action", default: .find) var action: STNAction
    @Parameter(title: "Feeling") var feeling: String?

    func perform() async throws -> some IntentResult & ProvidesDialog {
        let action = action
        let feeling = feeling
        let message = try await siri.run(Self.catalog.id, exclusive: true) {
            try await $0.handleSTN(action, feeling: feeling)
        }
        return .result(dialog: "\(message)")
    }

    static let catalog = SiriActionDescriptor(
        STNIntent.self, .recommendations, "text.bubble",
        examples: ["Find a Note for me in Listenify", "Show today’s Note in Listenify"],
        parameters: [.optional("Action", "Find, preview or save a Note in Listenify."), .optional("Feeling", "What do you want to say?")],
        foreground: true, minimumOS: "26.0", keywords: ["note", "feeling", "preview"]
    )
}

extension SiriManager {
    func handleSTN(_ action: STNAction, feeling: String?) async throws -> String {
        guard FeatureFlags.isEnabled(FeatureFlags.songToNote) else {
            throw SiriError.featureUnavailable(String(localized: "Song to Note"))
        }
        let coordinator = STNCoordinator.shared
        if action == .open {
            navigator.present(.stn)
            return String(localized: "Song to Note")
        }
        if action == .preview && player.isPlaying { throw SiriError.playbackUnavailable }
        let store = library.intelligenceStore
        let pick = try await coordinator.systemSelection(action, feeling: feeling, store: store)
        guard FeatureFlags.isEnabled(FeatureFlags.songToNote) else { throw CancellationError() }
        navigator.present(.stn)
        return pick.song.title + " · " + pick.song.artist + " · " + pick.segment.range
    }
}
