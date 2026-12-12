import Foundation
import OpenTuneCore
import SwiftUI

// MARK: - Undo / redo

/// Snapshot-based undo over the whole persisted document. Deterministic and
/// cheap enough because documents are small.
@MainActor
final class SKUndoRedoManager {
    private(set) var undoStack: [SKStoreDocument] = []
    private(set) var redoStack: [SKStoreDocument] = []
    private let limit = 60

    var canUndo: Bool { !undoStack.isEmpty }
    var canRedo: Bool { !redoStack.isEmpty }

    func record(_ document: SKStoreDocument) {
        undoStack.append(document)
        if undoStack.count > limit { undoStack.removeFirst() }
        redoStack.removeAll()
    }

    func undo(current: SKStoreDocument) -> SKStoreDocument? {
        guard let previous = undoStack.popLast() else { return nil }
        redoStack.append(current)
        return previous
    }

    func redo(current: SKStoreDocument) -> SKStoreDocument? {
        guard let next = redoStack.popLast() else { return nil }
        undoStack.append(current)
        return next
    }
}

// MARK: - Apply hooks (provided by the app host)

/// Dependencies StyleKit can't own: the live `Player`, the artwork color
/// extractor, and font registration. Injected once by `SKStyleKitHost`.
struct SKApplyHooks {
    var applyAudioProfile: @MainActor (SKAudioExperienceStyle) -> Void = { _ in }
    var artworkColor: @MainActor () async -> Color? = { nil }
    var registerFonts: @MainActor ([SKImportedFont]) -> Void = { _ in }
}

// MARK: - Style manager

@MainActor
@Observable
final class SKStyleManager {
    static let shared = SKStyleManager()

    private(set) var document = SKStoreDocument()
    private(set) var resolved = SKResolvedStyle()
    private(set) var context = SKStyleContext.current()

    /// While set, automation rules don't re-resolve the style (user pin).
    private(set) var manualOverrideUntil: Date?

    let undoManager = SKUndoRedoManager()
    private let store = SKConfigurationStore.shared
    var hooks = SKApplyHooks()

    /// Artwork-derived color available to adaptive color specs.
    private(set) var artworkColor: Color?

    private var saveTask: Task<Void, Never>?
    private var lastAppliedAudio: SKAudioExperienceStyle?

    private init() {}

    // MARK: Boot

    func start() {
        if var doc = store.load() {
            mergeBuiltIns(into: &doc)
            document = doc
        } else {
            var doc = SKStoreDocument()
            doc.profiles = SKStyleRegistry.builtInProfiles()
            doc.activeProfileID = SKStyleRegistry.defaultProfile.id
            doc.profiles[0].lastUsedAt = Date()
            document = doc
            store.save(doc)
        }
        SKMigrationManager.shared.migrateIfNeeded(into: self)
        resolve()
        applyResolved()
    }

    private func mergeBuiltIns(into doc: inout SKStoreDocument) {
        for builtIn in SKStyleRegistry.builtInProfiles() {
            if let index = doc.profiles.firstIndex(where: { $0.id == builtIn.id }) {
                // Keep user-modified copies; built-ins only fill missing fields.
                if !doc.profiles[index].isBuiltIn { continue }
                doc.profiles[index] = builtIn
            } else {
                doc.profiles.append(builtIn)
            }
        }
    }

    // MARK: Accessors

    var profiles: [SKStyleProfile] { document.profiles }
    var activeProfile: SKStyleProfile? {
        document.profiles.first { $0.id == document.activeProfileID }
    }
    var settings: SKGlobalSettings { document.settings }
    var automationRules: [SKAutomationRule] { document.automationRules }
    var favoriteProfiles: [SKStyleProfile] { document.profiles.filter { $0.isFavorite && !$0.isArchived } }
    var recentProfiles: [SKStyleProfile] {
        document.recentProfileIDs.compactMap { id in document.profiles.first { $0.id == id } }
    }
    var draftProfile: SKStyleProfile? { document.editorDraft }

    func profile(id: String) -> SKStyleProfile? {
        document.profiles.first { $0.id == id }
    }

    // MARK: Context

    func updateContext(_ update: (inout SKStyleContext) -> Void) {
        var next = context
        update(&next)
        guard next != context else { return }
        context = next
        resolve()
        applyResolved()
    }

    func refreshArtworkColor() {
        Task { @MainActor in
            let color = await hooks.artworkColor()
            guard color != artworkColor else { return }
            artworkColor = color
            // Artwork-adaptive specs resolve against this color — reapply.
            SKLyricsEngine.shared.apply(resolved.lyrics, artworkColor: color)
        }
    }

    // MARK: Resolution + application

    private func resolve() {
        let manual = (manualOverrideUntil ?? .distantPast) > Date()
        resolved = SKStyleResolver.resolve(document: document, context: context, manualOverride: manual)
    }

    /// Pushes the resolved configuration into every live consumer. Called on
    /// main actor; each applier is cheap or already debounced downstream.
    private func applyResolved() {
        let style = resolved

        SKLyricsEngine.shared.apply(style.lyrics, artworkColor: artworkColor)
        SKThemeEngine.shared.apply(style.theme)
        SKArtworkEngine.shared.apply(style.artwork)
        SKLayoutEngine.shared.apply(style.layout)
        SKTypographyEngine.shared.apply(style.typography)
        SKMotionEngine.shared.apply(style.motion)
        SKHapticsEngine.shared.apply(style.haptics)
        SKComponentEngine.shared.apply(style.components)
        SKVisualEffectsEngine.shared.apply(style.effects)

        // Audio profile goes through the host's bridge to the live Player.
        if style.audioExperience != lastAppliedAudio {
            lastAppliedAudio = style.audioExperience
            hooks.applyAudioProfile(style.audioExperience)
        }
        hooks.registerFonts(style.typography.customFonts)
    }

    // MARK: Mutations

    private func mutate(_ undoable: Bool = true, _ change: (inout SKStoreDocument) -> Void) {
        if undoable { undoManager.record(document) }
        change(&document)
        resolve()
        applyResolved()
        persist()
    }

    private func persist() {
        let doc = document
        saveTask?.cancel()
        saveTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(350))
            guard !Task.isCancelled else { return }
            self?.store.save(doc)
            self?.store.markLastKnownGood(doc)
        }
    }

    func applyProfile(id: String, categories: [SKStyleCategory]? = nil) {
        mutate { doc in
            guard let profile = doc.profiles.first(where: { $0.id == id }) else { return }
            if let categories {
                // Apply selected categories onto the active profile.
                guard let activeID = doc.activeProfileID,
                      let index = doc.profiles.firstIndex(where: { $0.id == activeID }) else { return }
                for category in categories {
                    doc.profiles[index].setCategory(category, from: profile)
                }
                doc.profiles[index].modifiedAt = Date()
            } else {
                doc.activeProfileID = id
                if let index = doc.profiles.firstIndex(where: { $0.id == id }) {
                    doc.profiles[index].lastUsedAt = Date()
                }
                doc.recentProfileIDs.removeAll { $0 == id }
                doc.recentProfileIDs.insert(id, at: 0)
                doc.recentProfileIDs = Array(doc.recentProfileIDs.prefix(10))
            }
        }
    }

    /// Mix-and-match: route a category to a different profile (nil = follow
    /// the active profile).
    func setCategorySource(_ category: SKStyleCategory, profileID: String?) {
        mutate { doc in
            doc.categoryOverrides.sources[category] = profileID
        }
    }

    /// Edit a category on the *active* profile and immediately re-apply.
    func editActiveCategory(_ category: SKStyleCategory, _ edit: (inout SKStyleProfile) -> Void) {
        mutate { doc in
            guard let activeID = doc.activeProfileID,
                  let index = doc.profiles.firstIndex(where: { $0.id == activeID }) else { return }
            edit(&doc.profiles[index])
            doc.profiles[index].modifiedAt = Date()
        }
    }

    /// Edit a specific profile by id (editor screens). Re-resolves so edits to
    /// the active profile or a category source apply immediately.
    func editProfile(id: String, _ edit: (inout SKStyleProfile) -> Void) {
        mutate { doc in
            guard let index = doc.profiles.firstIndex(where: { $0.id == id }) else { return }
            edit(&doc.profiles[index])
            doc.profiles[index].modifiedAt = Date()
        }
    }

    /// Edit the resolved value for one category directly: writes through to
    /// whichever profile supplies that category (override source or active).
    func editCategory(_ category: SKStyleCategory, _ edit: (inout SKStyleProfile) -> Void) {
        mutate { doc in
            let targetID = doc.categoryOverrides.sources[category] ?? doc.activeProfileID
            guard let targetID,
                  let index = doc.profiles.firstIndex(where: { $0.id == targetID }) else { return }
            edit(&doc.profiles[index])
            doc.profiles[index].modifiedAt = Date()
        }
    }

    func resetCategory(_ category: SKStyleCategory) {
        editCategory(category) { profile in
            let fresh = SKStyleProfile(name: profile.name)
            profile.setCategory(category, from: fresh)
        }
    }

    func resetAll() {
        mutate { doc in
            guard let activeID = doc.activeProfileID,
                  let index = doc.profiles.firstIndex(where: { $0.id == activeID }) else { return }
            let name = doc.profiles[index].name
            var fresh = SKStyleProfile(name: name)
            fresh.id = doc.profiles[index].id
            fresh.isFavorite = doc.profiles[index].isFavorite
            doc.profiles[index] = fresh
            doc.categoryOverrides = SKCategoryOverrides()
        }
    }

    // MARK: Profile CRUD (delegated semantics; ProfileManager wraps for UI)

    func saveProfile(_ profile: SKStyleProfile) {
        mutate { doc in
            var copy = profile
            copy.modifiedAt = Date()
            if let index = doc.profiles.firstIndex(where: { $0.id == copy.id }) {
                doc.profiles[index] = copy
            } else {
                doc.profiles.append(copy)
            }
        }
    }

    func deleteProfile(id: String) {
        mutate { doc in
            guard let index = doc.profiles.firstIndex(where: { $0.id == id }) else { return }
            // Built-ins are never destroyed — they return to pristine state.
            if doc.profiles[index].isBuiltIn {
                doc.profiles[index] = SKStyleRegistry.builtInProfiles().first { $0.id == id } ?? doc.profiles[index]
                return
            }
            doc.profiles.remove(at: index)
            doc.recentProfileIDs.removeAll { $0 == id }
            for (key, value) in doc.categoryOverrides.sources where value == id {
                doc.categoryOverrides.sources[key] = nil
            }
            for (key, value) in doc.bindings.map where value == id {
                doc.bindings.map[key] = nil
            }
            doc.automationRules = doc.automationRules.map { rule in
                var r = rule
                if r.targetProfileID == id { r.targetProfileID = nil }
                if r.fallbackProfileID == id { r.fallbackProfileID = nil }
                return r
            }
            if doc.activeProfileID == id {
                doc.activeProfileID = SKStyleRegistry.defaultProfile.id
            }
        }
    }

    func duplicateProfile(id: String, name: String? = nil) -> SKStyleProfile? {
        guard let source = profile(id: id) else { return nil }
        var copy = source
        copy.id = UUID().uuidString
        copy.name = name ?? "\(source.name) Copy"
        copy.isBuiltIn = false
        copy.createdAt = Date()
        copy.modifiedAt = Date()
        saveProfile(copy)
        return copy
    }

    func renameProfile(id: String, to name: String) {
        mutate { doc in
            guard let index = doc.profiles.firstIndex(where: { $0.id == id }) else { return }
            doc.profiles[index].name = name
            doc.profiles[index].modifiedAt = Date()
        }
    }

    func setFavorite(_ favorite: Bool, profileID: String) {
        mutate { doc in
            guard let index = doc.profiles.firstIndex(where: { $0.id == profileID }) else { return }
            doc.profiles[index].isFavorite = favorite
        }
    }

    func setArchived(_ archived: Bool, profileID: String) {
        mutate { doc in
            guard let index = doc.profiles.firstIndex(where: { $0.id == profileID }) else { return }
            doc.profiles[index].isArchived = archived
        }
    }

    func saveDraft(_ draft: SKStyleProfile?) {
        mutate(false) { doc in
            doc.editorDraft = draft
        }
    }

    func updateSettings(_ edit: (inout SKGlobalSettings) -> Void) {
        mutate { doc in edit(&doc.settings) }
    }

    // MARK: Bindings

    func bind(scope: SKBindingScope, category: SKStyleCategory, contentID: String, profileID: String?) {
        mutate { doc in
            doc.bindings.bind(scope: scope, category: category, contentID: contentID, profileID: profileID)
        }
    }

    // MARK: Automation

    func saveRule(_ rule: SKAutomationRule) {
        mutate { doc in
            if let index = doc.automationRules.firstIndex(where: { $0.id == rule.id }) {
                doc.automationRules[index] = rule
            } else {
                doc.automationRules.append(rule)
            }
        }
    }

    func deleteRule(id: String) {
        mutate { doc in
            doc.automationRules.removeAll { $0.id == id }
        }
    }

    /// Temporary manual override — automation is suppressed until the date.
    func pinManualOverride(until date: Date?) {
        manualOverrideUntil = date
        resolve()
        applyResolved()
    }

    // MARK: Undo / redo

    var canUndo: Bool { undoManager.canUndo }
    var canRedo: Bool { undoManager.canRedo }

    func undo() {
        guard let previous = undoManager.undo(current: document) else { return }
        document = previous
        resolve()
        applyResolved()
        persist()
    }

    func redo() {
        guard let next = undoManager.redo(current: document) else { return }
        document = next
        resolve()
        applyResolved()
        persist()
    }

    // MARK: Import

    @discardableResult
    func importProfile(_ profile: SKStyleProfile) -> SKStyleProfile {
        var copy = profile
        if self.profile(id: copy.id) != nil {
            copy.id = UUID().uuidString
        }
        copy.isBuiltIn = false
        saveProfile(copy)
        return copy
    }
}

// MARK: - Category setter helper

extension SKStyleProfile {
    mutating func setCategory(_ category: SKStyleCategory, from source: SKStyleProfile) {
        switch category {
        case .lyrics: lyrics = source.lyrics
        case .player: player = source.player
        case .theme: theme = source.theme
        case .artwork: artwork = source.artwork
        case .layout: layout = source.layout
        case .typography: typography = source.typography
        case .motion: motion = source.motion
        case .effects: effects = source.effects
        case .haptics: haptics = source.haptics
        case .components: components = source.components
        case .audioExperience: audioExperience = source.audioExperience
        }
    }

    func categoryValue(_ category: SKStyleCategory) -> Any {
        switch category {
        case .lyrics: return lyrics
        case .player: return player
        case .theme: return theme
        case .artwork: return artwork
        case .layout: return layout
        case .typography: return typography
        case .motion: return motion
        case .effects: return effects
        case .haptics: return haptics
        case .components: return components
        case .audioExperience: return audioExperience
        }
    }
}
