import AppIntents
import Foundation
import OpenTuneCore

@available(iOS 27.0, *)
struct SetListenifyCleanMusicEnabledIntent: SiriCataloguedIntent {
    static let title: LocalizedStringResource = "Set Clean Music"
    static let description: IntentDescription? = IntentDescription(
        "Turns Listenify Clean Music on or off. When on, supported songs are analyzed on-device and prepared with audible censorship where possible; turning it off restores normal playback and unmasked lyrics.",
        categoryName: "Settings",
        searchKeywords: ["clean music", "clean mode", "censorship", "explicit filter"]
    )
    static let supportedModes: IntentModes = .background

    @Parameter(title: "Enabled", description: "Whether Clean Music should be active.")
    var enabled: Bool

    static var parameterSummary: some ParameterSummary {
        Summary("Set Clean Music enabled to \(\.$enabled)")
    }

    @Dependency private var siri: SiriManager

    func perform() async throws -> some ReturnsValue<Bool> & ProvidesDialog {
        let active = try await siri.run(Self.catalog.id) { try $0.setCleanMusicEnabled(enabled) }
        return .result(value: active, dialog: active ? "Clean Music is on." : "Clean Music is off.")
    }

    static let catalog = SiriActionDescriptor(
        SetListenifyCleanMusicEnabledIntent.self, .settings, "waveform.badge.checkmark",
        examples: ["Enable Clean Music in Listenify", "Turn off Clean Music in Listenify"],
        parameters: [.required("Enabled", "On or off.")],
        features: [.init(flag: FeatureFlags.musicCleanMode, name: "Clean Music")],
        keywords: ["clean music", "clean mode", "explicit filter", "censorship"]
    )
}

@available(iOS 27.0, *)
struct ToggleListenifyCleanMusicIntent: SiriCataloguedIntent {
    static let title: LocalizedStringResource = "Toggle Clean Music"
    static let description: IntentDescription? = IntentDescription(
        "Switches Listenify Clean Music between on and off and reports the resulting state.",
        categoryName: "Settings",
        searchKeywords: ["toggle clean music", "clean mode"]
    )
    static let supportedModes: IntentModes = .background

    static var parameterSummary: some ParameterSummary {
        Summary("Toggle Clean Music in Listenify")
    }

    @Dependency private var siri: SiriManager

    func perform() async throws -> some ReturnsValue<Bool> & ProvidesDialog {
        let active = try await siri.run(Self.catalog.id) { try $0.toggleCleanMusic() }
        return .result(value: active, dialog: active ? "Clean Music is now on." : "Clean Music is now off.")
    }

    static let catalog = SiriActionDescriptor(
        ToggleListenifyCleanMusicIntent.self, .settings, "switch.2",
        examples: ["Toggle Clean Music in Listenify"],
        features: [.init(flag: FeatureFlags.musicCleanMode, name: "Clean Music")],
        keywords: ["clean music", "toggle", "clean mode"]
    )
}

@available(iOS 27.0, *)
struct SetListenifyCleanMusicSensitivityIntent: SiriCataloguedIntent {
    static let title: LocalizedStringResource = "Set Clean Music Sensitivity"
    static let description: IntentDescription? = IntentDescription(
        "Sets the Clean Music sensitivity to Minimal, Balanced, Strict, Maximum, or Custom. The new sensitivity changes future analysis and invalidates incompatible prepared audio.",
        categoryName: "Settings",
        searchKeywords: ["strict clean music", "clean music sensitivity"]
    )
    static let supportedModes: IntentModes = .background

    @Parameter(title: "Sensitivity")
    var sensitivity: ListenifyCleanMusicSensitivity

    static var parameterSummary: some ParameterSummary {
        Summary("Set Clean Music to \(\.$sensitivity)")
    }

    @Dependency private var siri: SiriManager

    func perform() async throws -> some ReturnsValue<ListenifyCleanMusicSensitivity> & ProvidesDialog {
        let value = try await siri.run(Self.catalog.id) { try $0.setCleanMusicSensitivity(sensitivity) }
        return .result(value: value, dialog: "Clean Music sensitivity is \(value.rawValue).")
    }

    static let catalog = SiriActionDescriptor(
        SetListenifyCleanMusicSensitivityIntent.self, .settings, "slider.horizontal.3",
        examples: ["Set Clean Music to strict", "Set Clean Music sensitivity to minimal in Listenify"],
        parameters: [.required("Sensitivity", "Minimal, Balanced, Strict, Maximum or Custom.")],
        features: [.init(flag: FeatureFlags.musicCleanMode, name: "Clean Music")],
        keywords: ["clean music", "sensitivity", "strict", "minimal", "maximum"]
    )
}

@available(iOS 27.0, *)
struct SetListenifyCleanMusicMethodIntent: SiriCataloguedIntent {
    static let title: LocalizedStringResource = "Set Clean Music Method"
    static let description: IntentDescription? = IntentDescription(
        "Sets how Listenify censors supported audible segments: adaptive, vocal removal, silence, or beep. Adaptive chooses the safest supported method for each prepared song.",
        categoryName: "Settings",
        searchKeywords: ["vocal removal", "silence explicit words", "beep"]
    )
    static let supportedModes: IntentModes = .background

    @Parameter(title: "Method")
    var method: ListenifyCleanMusicMethod

    static var parameterSummary: some ParameterSummary {
        Summary("Set Clean Music method to \(\.$method)")
    }

    @Dependency private var siri: SiriManager

    func perform() async throws -> some ReturnsValue<ListenifyCleanMusicMethod> & ProvidesDialog {
        let value = try await siri.run(Self.catalog.id) { try $0.setCleanMusicMethod(method) }
        return .result(value: value, dialog: "Clean Music method is \(value.rawValue).")
    }

    static let catalog = SiriActionDescriptor(
        SetListenifyCleanMusicMethodIntent.self, .settings, "waveform",
        examples: ["Use vocal removal for Clean Music", "Set Clean Music method to silence in Listenify"],
        parameters: [.required("Method", "Adaptive, Vocal Removal, Silence or Beep.")],
        features: [.init(flag: FeatureFlags.musicCleanMode, name: "Clean Music")],
        keywords: ["clean music", "method", "vocal removal", "silence", "beep"]
    )
}

@available(iOS 27.0, *)
struct GetListenifyCleanMusicStatusIntent: SiriCataloguedIntent {
    static let title: LocalizedStringResource = "Get Clean Music Status"
    static let description: IntentDescription? = IntentDescription(
        "Reports whether Clean Music is enabled, its sensitivity and censorship method, and the current processing state without exposing filtered words.",
        categoryName: "Settings",
        searchKeywords: ["clean music status", "is clean music on"]
    )
    static let supportedModes: IntentModes = .background

    static var parameterSummary: some ParameterSummary {
        Summary("Get Clean Music status in Listenify")
    }

    @Dependency private var siri: SiriManager

    func perform() async throws -> some ProvidesDialog {
        let status = try await siri.run(Self.catalog.id) { try await $0.cleanMusicStatus() }
        let state = status.enabled ? "on" : "off"
        return .result(dialog: "Clean Music is \(state), using \(status.sensitivity.rawValue) sensitivity and \(status.method.rawValue) censorship. Current status: \(status.state).")
    }

    static let catalog = SiriActionDescriptor(
        GetListenifyCleanMusicStatusIntent.self, .settings, "checkmark.shield",
        examples: ["Is Clean Music on in Listenify?", "Get Clean Music status"],
        features: [.init(flag: FeatureFlags.musicCleanMode, name: "Clean Music")],
        keywords: ["clean music", "status"]
    )
}

@available(iOS 27.0, *)
struct PlayListenifyMusicWithCleanMusicIntent: SiriCataloguedIntent {
    static let title: LocalizedStringResource = "Play Music with Clean Music"
    static let description: IntentDescription? = IntentDescription(
        "Turns on Clean Music, then starts the person's liked songs in Listenify. Playback uses censored versions only when Listenify can prepare them; unsupported songs follow the configured unsupported-song behavior.",
        categoryName: "Playback",
        searchKeywords: ["play clean music", "play music with clean mode"]
    )
    static let supportedModes: IntentModes = .background

    static var parameterSummary: some ParameterSummary {
        Summary("Play music with Clean Music enabled")
    }

    @Dependency private var siri: SiriManager

    func perform() async throws -> some ReturnsValue<Int> & ProvidesDialog {
        let count = try await siri.run(Self.catalog.id) { manager in
            _ = try manager.setCleanMusicEnabled(true)
            return try await manager.playCollectionWithCleanMusic(.favorites, shuffle: nil)
        }
        return .result(value: count, dialog: "Playing \(count) liked songs with Clean Music on.")
    }

    static let catalog = SiriActionDescriptor(
        PlayListenifyMusicWithCleanMusicIntent.self, .playback, "play.shield",
        examples: ["Play music with Clean Music enabled", "Play my music clean in Listenify"],
        content: ["Liked Songs"],
        features: [.init(flag: FeatureFlags.musicCleanMode, name: "Clean Music")],
        keywords: ["clean music", "play", "liked songs"]
    )
}

@available(iOS 27.0, *)
extension SiriActionRegistry {
    static let cleanMusicIntents: [any SiriCataloguedIntent.Type] = [
        SetListenifyCleanMusicEnabledIntent.self, ToggleListenifyCleanMusicIntent.self,
        SetListenifyCleanMusicSensitivityIntent.self, SetListenifyCleanMusicMethodIntent.self,
        GetListenifyCleanMusicStatusIntent.self, PlayListenifyMusicWithCleanMusicIntent.self,
    ]
}
