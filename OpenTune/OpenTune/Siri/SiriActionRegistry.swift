import AppIntents
import Foundation

/// The canonical catalogue of Listenify's exposed actions.
///
/// This is application-level metadata for the Settings directory and diagnostics. It does not
/// register anything with the system: App Intents are discovered by Apple's compile-time metadata
/// extraction. Every entry is produced by an implemented intent type (`SiriCataloguedIntent`), so an
/// entry cannot exist without its App Intent. `validate()` and `tools/validate_siri_registry.py`
/// check the opposite direction against the built metadata.
enum SiriActionRegistry {
    /// Intents that have shipped since iOS 26.
    static let legacyIntents: [any SiriCataloguedIntent.Type] = [
        PlayPauseIntent.self, PausePlaybackIntent.self, ResumePlaybackIntent.self, NextTrackIntent.self,
        PreviousTrackIntent.self, PlayFavoritesIntent.self, StartShuffleIntent.self, PlayPlaylistIntent.self,
        PlaySongIntent.self, StartRadioIntent.self, SearchLibraryIntent.self, SetSleepTimerIntent.self,
        OpenNowPlayingIntent.self, OpenLyricsIntent.self,
    ]

    @available(iOS 26.0, *)
    private static let songToNoteIntents: [any SiriCataloguedIntent.Type] = [STNIntent.self]

    @available(iOS 27.3, *)
    static var modernIntents: [any SiriCataloguedIntent.Type] {
        var intents = playbackIntents + queueIntents + playlistIntents + libraryIntents + shuffleIntents + djIntents
            + recommendationIntents + audioIntents + downloadIntents + lyricsIntents + rewindIntents
            + radioIntents + socialIntents + navigationIntents + workflowIntents + routineIntents + cleanMusicIntents
        if #available(iOS 27.3, *) {
            intents += musicBrainzIntents
        }
        return intents
    }

    private static let registered: [SiriActionDescriptor] = {
        var types = legacyIntents
        if #available(iOS 26.0, *) { types += songToNoteIntents }
        if #available(iOS 27.3, *) { types += modernIntents }
        return types.map { $0.catalog }
    }()

    static var all: [SiriActionDescriptor] {
        if FeatureFlags.isEnabled(FeatureFlags.songToNote) { return registered }
        let id = songToNoteIdentifier
        return registered.filter { $0.id != id }
    }

    private static var songToNoteIdentifier: String {
        if #available(iOS 26.0, *) { return STNIntent.catalog.id }
        return ""
    }

    static let byID: [String: SiriActionDescriptor] = Dictionary(registered.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })

    static func actions(in category: SiriActionCategory) -> [SiriActionDescriptor] {
        all.filter { $0.category == category }
    }

    /// Categories that have at least one action on this OS, in directory order.
    static var categories: [SiriActionCategory] {
        SiriActionCategory.allCases.filter { category in all.contains { $0.category == category } }
    }

    static func experiences(for action: SiriActionDescriptor) -> [SiriSystemExperience] {
        var result: [SiriSystemExperience] = []
        if action.isTool { result.append(.siriTool) }
        if action.schema != nil { result.append(.appleSchema) }
        if ListenifyAppShortcuts.intentIdentifiers.contains(action.id) { result.append(.appShortcut) }
        result.append(.shortcuts)
        if action.schema != nil || ListenifyAppShortcuts.intentIdentifiers.contains(action.id) { result.append(.spotlight) }
        return result
    }

    // MARK: Validation

    struct Issue: Identifiable, Sendable {
        enum Kind: String, Sendable { case duplicate, missingExamples, missingSummary, tooManyTools, unknownShortcut, unknownPreview }
        var id: String { "\(kind.rawValue):\(action)" }
        let kind: Kind
        let action: String
        let detail: String
    }

    /// The system limit on tool intents per app. Exceeding it fails the build.
    static let toolLimit = 40
    /// The system limit on App Shortcuts per app. Exceeding it fails the build.
    static let appShortcutLimit = 10

    static func validate() -> [Issue] {
        var issues: [Issue] = []
        var seen = Set<String>()
        for action in all {
            if !seen.insert(action.id).inserted {
                issues.append(Issue(kind: .duplicate, action: action.id, detail: "Listed more than once."))
            }
            if action.examples.isEmpty {
                issues.append(Issue(kind: .missingExamples, action: action.id, detail: "No example phrases."))
            }
            if action.schema == nil, action.summary.key == action.title.key {
                issues.append(Issue(kind: .missingSummary, action: action.id, detail: "The intent has no description."))
            }
        }
        let tools = all.count { $0.isTool }
        if tools > toolLimit {
            issues.append(Issue(kind: .tooManyTools, action: "app", detail: "\(tools) tool intents; the system allows \(toolLimit)."))
        }
        for id in ListenifyAppShortcuts.intentIdentifiers where byID[id] == nil {
            if #available(iOS 27.3, *) {
                issues.append(Issue(kind: .unknownShortcut, action: id, detail: "An App Shortcut uses an intent that is not in the registry."))
            }
        }
        return issues
    }
}
