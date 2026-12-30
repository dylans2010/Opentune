import OpenTuneCore
import SwiftUI

/// The one authoritative store for the lightweight lyrics customization
/// system. Renderers consume `value` (the *effective* configuration, after
/// adaptive resolution); editors write through `update`. Persisted as a
/// `LyricStyleDocument` with a rotating last-known-good copy so a corrupted
/// payload can never leave the lyrics pane blank.
@MainActor
final class LyricCustomizationStore: ObservableObject {
    static let shared = LyricCustomizationStore()

    /// Legacy flat payload (v1) — read once for migration.
    static let storageKey = "lyrics.customization.v1"
    static let documentKey = "lyrics.customization.document.v1"
    static let lastKnownGoodKey = "lyrics.customization.document.lkg"
    /// Read by CleanMusicLyricsMasker (off-actor) — keep UserDefaults only.
    nonisolated static let censorAppearanceKey = "lyrics.customization.censor.appearance"
    nonisolated static let censorMarkerKey = "lyrics.customization.censor.marker"

    /// The effective customization the lyrics renderer consumes.
    @Published private(set) var value: LyricCustomization
    /// The user's hand-picked configuration (what editors edit and persist).
    @Published private(set) var base: LyricCustomization
    @Published private(set) var customStyles: [CustomLyricStyle]
    @Published private(set) var favorites: [String]
    @Published private(set) var recents: [String]
    @Published var adaptive: LyricAdaptiveRules {
        didSet { persist() }
    }

    /// Non-nil while an adaptive rule is supplying the effective style.
    @Published private(set) var adaptiveSourceLabel: String?

    private var undoStack: [LyricCustomization] = []
    private var redoStack: [LyricCustomization] = []
    private var lastUndoPush: Date = .distantPast
    private var adaptiveContext = AdaptiveContext()

    var canUndo: Bool { !undoStack.isEmpty }
    var canRedo: Bool { !redoStack.isEmpty }

    struct AdaptiveContext: Equatable {
        var songId: String?
        var artist: String?
        var album: String?
        var playlist: String?
        var genre: String?
        var dark: Bool = true
    }

    // MARK: - Load / migrate

    private init() {
        let document = Self.loadDocument()
        let sanitized = document.customization.sanitized()
        value = sanitized
        base = sanitized
        customStyles = document.customStyles
        favorites = document.favorites
        recents = document.recents
        adaptive = document.adaptive
        adaptiveSourceLabel = nil
        persistCensorKeys()
    }

    private static func loadDocument() -> LyricStyleDocument {
        let defaults = UserDefaults.standard
        if let data = defaults.data(forKey: documentKey),
           let document = try? JSONDecoder().decode(LyricStyleDocument.self, from: data) {
            return document
        }
        // Corrupted or partial document → last-known-good.
        if let data = defaults.data(forKey: lastKnownGoodKey),
           let document = try? JSONDecoder().decode(LyricStyleDocument.self, from: data) {
            return document
        }
        // v1 migration: the flat LyricCustomization payload. Apply the same
        // untouched-legacy-default migration the v4 document decoder runs —
        // the memberwise init bypasses it.
        if let data = defaults.data(forKey: storageKey),
           var legacy = try? JSONDecoder().decode(LyricCustomization.self, from: data) {
            if legacy.isUntouchedLegacyDefault || legacy.isUntouchedFactoryDefault {
                legacy.applyStyle(id: LyricStyleDocument.factoryStyleId)
            }
            return LyricStyleDocument(customization: legacy)
        }
        return LyricStyleDocument()
    }

    static func load() -> LyricCustomization {
        shared.value
    }

    private func persist() {
        var document = LyricStyleDocument(
            customization: base,
            customStyles: customStyles,
            favorites: favorites,
            recents: recents,
            adaptive: adaptive
        )
        document.version = LyricStyleDocument.currentVersion
        guard let data = try? JSONEncoder().encode(document) else { return }
        let defaults = UserDefaults.standard
        defaults.set(data, forKey: Self.documentKey)
        // Last-known-good only advances on a payload that itself decodes.
        if (try? JSONDecoder().decode(LyricStyleDocument.self, from: data)) != nil {
            defaults.set(data, forKey: Self.lastKnownGoodKey)
        }
        persistCensorKeys()
    }

    private func persistCensorKeys() {
        let d = UserDefaults.standard
        d.set(value.censorship.appearance.rawValue, forKey: Self.censorAppearanceKey)
        d.set(value.censorship.customMarker, forKey: Self.censorMarkerKey)
    }

    // MARK: - Live editing (undoable)

    /// Every edit flows through here: sanitize → publish → persist → undo.
    func update(_ mutate: (inout LyricCustomization) -> Void, undoable: Bool = true) {
        var next = base
        mutate(&next)
        next.sanitize()
        guard next != base else { return }
        if undoable { pushUndo(previous: base) }
        base = next
        if adaptiveSourceLabel == nil { value = next }
        persist()
    }

    /// Edits apply to the currently shown style, including while an adaptive
    /// style is in effect — the user is always editing what they see.
    func updateEffective(_ mutate: (inout LyricCustomization) -> Void) {
        var next = value
        mutate(&next)
        next.sanitize()
        guard next != value else { return }
        pushUndo(previous: value)
        value = next
        if adaptiveSourceLabel == nil {
            base = next
        }
        persist()
    }

    private func pushUndo(previous: LyricCustomization) {
        // Coalesce a slider drag into one undo step.
        if Date().timeIntervalSince(lastUndoPush) > 0.8 {
            undoStack.append(previous)
            if undoStack.count > 60 { undoStack.removeFirst() }
        }
        lastUndoPush = Date()
        redoStack.removeAll()
    }

    func undo() {
        guard let previous = undoStack.popLast() else { return }
        redoStack.append(base)
        base = previous
        if adaptiveSourceLabel == nil { value = previous }
        persist()
    }

    func redo() {
        guard let next = redoStack.popLast() else { return }
        undoStack.append(base)
        base = next
        if adaptiveSourceLabel == nil { value = next }
        persist()
    }

    // MARK: - Built-in styles

    func apply(_ preset: LyricStylePreset) {
        applyStyle(id: preset.styleId)
    }

    func applyStyle(id: String) {
        var resolved = base
        resolved.applyStyle(id: id)
        guard resolved.activeStyleId == id else { return }
        resolved.sanitize()
        pushUndo(previous: base)
        base = resolved
        value = resolved
        adaptiveSourceLabel = nil
        noteRecent(id)
        persist()
    }

    private func noteRecent(_ id: String) {
        recents.removeAll { $0 == id }
        recents.insert(id, at: 0)
        if recents.count > 8 { recents.removeLast() }
    }

    func reset() {
        update({ $0.reset() }, undoable: true)
        adaptiveSourceLabel = nil
    }

    enum Section: String, CaseIterable, Identifiable {
        case wordEffects, typography, textStates, colors, layout, sync, animation,
             background, effects, translation, vocals, interactions, censorship
        var id: String { rawValue }
    }

    func resetSection(_ section: Section) {
        update { config in
            let fresh = LyricStyleDocument.factoryCustomization
            switch section {
            case .wordEffects:
                config.textSize = fresh.textSize
                config.glow = fresh.glow
                config.letterWave = fresh.letterWave
                config.blur = fresh.blur
                config.smoothness = fresh.smoothness
                config.glowSpread = fresh.glowSpread
                config.fillSoftness = fresh.fillSoftness
                config.wordLift = fresh.wordLift
                config.unsungBrightness = fresh.unsungBrightness
                config.otherLineSizes = fresh.otherLineSizes
                config.fadeWithDistance = fresh.fadeWithDistance
                config.cascade = fresh.cascade
                config.lineSpacing = fresh.lineSpacing
                config.backgroundSize = fresh.backgroundSize
                config.backgroundBrightness = fresh.backgroundBrightness
            case .typography: config.typography = fresh.typography
            case .textStates: config.textStates = fresh.textStates
            case .colors: config.colors = fresh.colors
            case .layout: config.layout = fresh.layout
            case .sync: config.sync = fresh.sync
            case .animation: config.animation = fresh.animation
            case .background: config.background = fresh.background
            case .effects: config.effects = fresh.effects
            case .translation: config.translation = fresh.translation
            case .vocals: config.vocals = fresh.vocals
            case .interactions: config.interactions = fresh.interactions
            case .censorship: config.censorship = fresh.censorship
            }
        }
    }

    // MARK: - Custom styles

    var activeStyleName: String {
        styleName(for: base.activeStyleId)
    }

    func styleName(for id: String) -> String {
        if id.hasPrefix("custom-"),
           let custom = customStyles.first(where: { "custom-\($0.id)" == id }) {
            return custom.name
        }
        return LyricStyleLibrary.name(for: id)
    }

    @discardableResult
    func saveAsCustomStyle(name: String, detail: String = "") -> CustomLyricStyle {
        var style = base
        style.activeStyleId = "custom"
        let custom = CustomLyricStyle(
            name: name.trimmingCharacters(in: .whitespaces).isEmpty ? "My Style" : name,
            detail: detail,
            base: base.activeStyleId,
            style: style
        )
        customStyles.append(custom)
        persist()
        return custom
    }

    func applyCustomStyle(_ style: CustomLyricStyle) {
        pushUndo(previous: value)
        var next = style.style
        next.activeStyleId = "custom-\(style.id)"
        next.sanitize()
        base = next
        value = next
        adaptiveSourceLabel = nil
        noteRecent(next.activeStyleId)
        persist()
    }

    func updateCustomStyle(id: String, style: LyricCustomization) {
        guard let index = customStyles.firstIndex(where: { $0.id == id }) else { return }
        var next = style
        next.activeStyleId = "custom-\(id)"
        next.sanitize()
        customStyles[index].style = next
        customStyles[index].modified = Date()
        if base.activeStyleId == "custom-\(id)" {
            base = next
            value = next
        }
        persist()
    }

    @discardableResult
    func duplicateStyle(id: String) -> CustomLyricStyle? {
        guard let source = customization(for: id) else { return nil }
        let copy = CustomLyricStyle(
            name: "\(styleName(for: id)) Copy",
            base: id,
            style: source
        )
        customStyles.append(copy)
        persist()
        return copy
    }

    func deleteCustomStyle(id: String) {
        customStyles.removeAll { $0.id == id }
        favorites.removeAll { $0 == "custom-\(id)" }
        recents.removeAll { $0 == "custom-\(id)" }
        adaptive.bySong = adaptive.bySong.filter { $0.value != "custom-\(id)" }
        adaptive.byArtist = adaptive.byArtist.filter { $0.value != "custom-\(id)" }
        adaptive.byAlbum = adaptive.byAlbum.filter { $0.value != "custom-\(id)" }
        adaptive.byPlaylist = adaptive.byPlaylist.filter { $0.value != "custom-\(id)" }
        adaptive.byGenre = adaptive.byGenre.filter { $0.value != "custom-\(id)" }
        if adaptive.darkStyle == "custom-\(id)" { adaptive.darkStyle = nil }
        if adaptive.lightStyle == "custom-\(id)" { adaptive.lightStyle = nil }
        if base.activeStyleId == "custom-\(id)" {
            base.applyStyle(id: LyricStyleLibrary.defaultStyleId)
            value = base
        }
        persist()
    }

    func customization(for id: String) -> LyricCustomization? {
        if id.hasPrefix("custom-") {
            let raw = String(id.dropFirst("custom-".count))
            return customStyles.first { $0.id == raw }?.style
        }
        return LyricStyleLibrary.definition(for: id)?.style
    }

    func styleExists(_ id: String) -> Bool {
        customization(for: id) != nil
    }

    // MARK: - Favorites

    func isFavorite(_ id: String) -> Bool { favorites.contains(id) }

    func toggleFavorite(_ id: String) {
        if favorites.contains(id) {
            favorites.removeAll { $0 == id }
        } else {
            favorites.append(id)
        }
        persist()
    }

    // MARK: - Import / export

    func exportStyle(id: String) -> Data? {
        let payload: CustomLyricStyle
        if id.hasPrefix("custom-"),
           let existing = customStyles.first(where: { "custom-\($0.id)" == id }) {
            payload = existing
        } else if let definition = LyricStyleLibrary.definition(for: id) {
            payload = CustomLyricStyle(name: definition.name, base: id, style: definition.style)
        } else {
            payload = CustomLyricStyle(name: activeStyleName, base: base.activeStyleId, style: base)
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try? encoder.encode(payload)
    }

    @discardableResult
    func importStyle(from url: URL) throws -> CustomLyricStyle {
        let accessed = url.startAccessingSecurityScopedResource()
        defer { if accessed { url.stopAccessingSecurityScopedResource() } }
        let data = try Data(contentsOf: url)
        var decoded = try JSONDecoder().decode(CustomLyricStyle.self, from: data)
        decoded.id = UUID().uuidString          // never collide with existing
        decoded.modified = Date()
        decoded.style.sanitize()
        customStyles.append(decoded)
        persist()
        return decoded
    }

    // MARK: - Adaptive resolution (Phase 15)
    //
    // Precedence: song → artist → album → playlist → genre → appearance →
    // time of day → the user's chosen style. Every rule is user-authored,
    // so manual overrides inherently win.

    func resolveAdaptive(songId: String?, artist: String?, album: String?,
                         playlist: String?, genre: String?, dark: Bool) {
        let context = AdaptiveContext(
            songId: songId,
            artist: artist?.lowercased(),
            album: album?.lowercased(),
            playlist: playlist?.lowercased(),
            genre: genre?.lowercased(),
            dark: dark
        )
        guard context != adaptiveContext else { return }
        adaptiveContext = context
        reapplyAdaptive()
    }

    private func reapplyAdaptive() {
        guard adaptive.enabled, let songId = adaptiveContext.songId else {
            if adaptiveSourceLabel != nil {
                adaptiveSourceLabel = nil
                value = base
            }
            return
        }
        let rules = adaptive
        var resolved: (id: String, label: String)?
        if let id = rules.bySong[songId] {
            resolved = (id, "This song")
        } else if let key = adaptiveContext.artist, let id = rules.byArtist[key] {
            resolved = (id, "Artist")
        } else if let key = adaptiveContext.album, let id = rules.byAlbum[key] {
            resolved = (id, "Album")
        } else if let key = adaptiveContext.playlist, let id = rules.byPlaylist[key] {
            resolved = (id, "Playlist")
        } else if let key = adaptiveContext.genre, let id = rules.byGenre[key] {
            resolved = (id, "Genre")
        } else if let id = adaptiveContext.dark ? rules.darkStyle : rules.lightStyle {
            resolved = (id, "Appearance")
        } else if let id = rules.byTimeOfDay[LyricAdaptiveRules.timeBucket()] {
            resolved = (id, "Time of day")
        }

        if let resolved, var config = customization(for: resolved.id) {
            config.activeStyleId = resolved.id
            config.sanitize()
            value = config
            adaptiveSourceLabel = resolved.label
        } else if adaptiveSourceLabel != nil {
            adaptiveSourceLabel = nil
            value = base
        }
    }
}
