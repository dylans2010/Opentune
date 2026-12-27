import AppIntents
import Foundation
import OpenTuneCore

@available(iOS 27.3, *)
@AppIntent(.tool)
struct SetListenifyAudioSettingIntent: SiriCataloguedIntent {
    static let title: LocalizedStringResource = "Turn Listenify Audio Setting On or Off"
    static let description: IntentDescription? = IntentDescription(
        "Turns one of Listenify's audio settings on or off: Equalizer, Volume Normalization, AutoMix (automatic transitions between songs), Gapless Playback, Mono Audio, Bypass Effects, Lossless Audio, Spatial Audio, Autoplay, or Keep Pitch. The change applies to the audio engine and the Settings screens immediately.",
        categoryName: "Audio",
        searchKeywords: ["equalizer", "EQ", "normalization", "crossfade", "AutoMix", "gapless", "mono", "lossless", "spatial audio", "autoplay"]
    )
    static let supportedModes: IntentModes = .background

    @Parameter(title: "Setting", description: "Which audio setting to change.")
    var setting: ListenifyAudioSetting

    @Parameter(title: "Enabled", description: "On to turn the setting on, off to turn it off.")
    var enabled: Bool

    static var parameterSummary: some ParameterSummary {
        Summary("Turn Listenify \(\.$setting) \(\.$enabled)")
    }

    @Dependency private var siri: SiriManager

    func perform() async throws -> some ReturnsValue<Bool> & ProvidesDialog {
        let state = try await siri.run(Self.catalog.id) { manager in
            try manager.setAudioSetting(setting, enabled: enabled)
            return manager.isEnabled(setting)
        }
        let name = String(localized: ListenifyAudioSetting.caseDisplayRepresentations[setting]?.title ?? "That setting")
        return .result(value: state, dialog: state ? "\(name) is on." : "\(name) is off.")
    }

    static let catalog = SiriActionDescriptor(
        SetListenifyAudioSettingIntent.self, .audioExperience, "slider.horizontal.3",
        examples: [
            "Turn on the equalizer in Listenify",
            "Turn off volume normalization in Listenify",
            "Turn on AutoMix in Listenify",
            "Turn off autoplay in Listenify",
        ],
        parameters: [
            .required("Setting", "Equalizer, Volume Normalization, AutoMix, Gapless Playback, Mono Audio, Bypass Effects, Lossless Audio, Spatial Audio, Autoplay or Keep Pitch."),
            .required("Enabled", "On or off."),
        ],
        features: [.audioEffects, .transitions],
        keywords: ["equalizer", "eq", "normalization", "crossfade", "automix", "gapless", "mono", "lossless", "spatial", "autoplay", "effects"]
    )
}

@available(iOS 27.3, *)
struct SetListenifyAudioExperienceIntent: SiriCataloguedIntent {
    static let title: LocalizedStringResource = "Turn Listenify Audio Experience On or Off"
    static let description: IntentDescription? = IntentDescription(
        "Turns Audio Experience, Listenify's per-track sound optimisation, on or off.",
        categoryName: "Audio"
    )
    static let supportedModes: IntentModes = .background

    @Parameter(title: "Audio Experience")
    var enabled: Bool

    static var parameterSummary: some ParameterSummary {
        Summary("Turn Listenify Audio Experience \(\.$enabled)")
    }

    @Dependency private var siri: SiriManager

    func perform() async throws -> some IntentResult & ProvidesDialog {
        try await siri.run(Self.catalog.id) { try $0.setAudioExperience(enabled) }
        return .result(dialog: enabled ? "Audio Experience is on." : "Audio Experience is off.")
    }

    static let catalog = SiriActionDescriptor(
        SetListenifyAudioExperienceIntent.self, .audioExperience, "waveform.badge.magnifyingglass",
        examples: ["Turn on Audio Experience in Listenify", "Disable Audio Experience in Listenify"],
        parameters: [.required("Audio Experience", "On or off.")],
        features: [.audioExperience],
        keywords: ["audio experience", "optimized", "sound"]
    )
}

@available(iOS 27.3, *)
@AppIntent(.tool)
struct SetListenifyEqualizerPresetIntent: SiriCataloguedIntent {
    static let title: LocalizedStringResource = "Apply Listenify Equalizer Preset"
    static let description: IntentDescription? = IntentDescription(
        "Applies one of Listenify's equalizer presets, built-in or created by the person, and turns the equalizer on.",
        categoryName: "Audio",
        searchKeywords: ["bass boost", "EQ preset", "equalizer preset", "more bass", "treble"]
    )
    static let supportedModes: IntentModes = .background

    @Parameter(title: "Preset", description: "The equalizer preset to apply.")
    var preset: ListenifyEqualizerPreset

    static var parameterSummary: some ParameterSummary {
        Summary("Apply the \(\.$preset) equalizer preset in Listenify")
    }

    @Dependency private var siri: SiriManager

    func perform() async throws -> some ReturnsValue<String> & ProvidesDialog {
        let name = try await siri.run(Self.catalog.id) { try $0.applyEqualizerPreset(preset) }
        return .result(value: name, dialog: "The equalizer is set to \(name).")
    }

    static let catalog = SiriActionDescriptor(
        SetListenifyEqualizerPresetIntent.self, .audioExperience, "slider.vertical.3",
        examples: ["Set the Listenify equalizer to Bass Boost", "Change the equalizer preset in Listenify"],
        parameters: [.required("Preset", "A built-in or custom equalizer preset.")],
        content: ["Equalizer presets"], features: [.audioEffects],
        keywords: ["equalizer", "preset", "bass", "treble", "eq"]
    )
}

@available(iOS 27.3, *)
struct SetListenifyCrossfadeIntent: SiriCataloguedIntent {
    static let title: LocalizedStringResource = "Set Listenify Crossfade Duration"
    static let description: IntentDescription? = IntentDescription(
        "Sets how many seconds Listenify overlaps the end of one song with the start of the next. Zero turns crossfading off.",
        categoryName: "Audio"
    )
    static let supportedModes: IntentModes = .background

    @Parameter(title: "Seconds", description: "Crossfade length in seconds, from 0 to 12.", inclusiveRange: (0, 12))
    var seconds: Double

    static var parameterSummary: some ParameterSummary {
        Summary("Set Listenify crossfade to \(\.$seconds) seconds")
    }

    @Dependency private var siri: SiriManager

    func perform() async throws -> some ReturnsValue<Double> & ProvidesDialog {
        let applied = try await siri.run(Self.catalog.id) { try $0.setCrossfade(seconds: seconds) }
        return .result(value: applied, dialog: applied == 0 ? "Crossfade is off." : "Crossfade is \(Int(applied)) seconds.")
    }

    static let catalog = SiriActionDescriptor(
        SetListenifyCrossfadeIntent.self, .audioExperience, "arrow.left.arrow.right",
        examples: ["Set crossfade to 6 seconds in Listenify", "Turn off crossfade in Listenify"],
        parameters: [.required("Seconds", "0 to 12 seconds.")],
        features: [.transitions],
        keywords: ["crossfade", "transition", "overlap"]
    )
}

@available(iOS 27.3, *)
struct ResetListenifyAudioSettingsIntent: SiriCataloguedIntent {
    static let title: LocalizedStringResource = "Reset Listenify Sound Settings"
    static let description: IntentDescription? = IntentDescription(
        "Restores every Listenify playback and sound setting to its default after asking for confirmation: equalizer, effects, normalization, transitions, speed, repeat and Audio Experience.",
        categoryName: "Audio"
    )
    static let supportedModes: IntentModes = .background
    static let authenticationPolicy: IntentAuthenticationPolicy = .requiresAuthentication

    @Dependency private var siri: SiriManager

    func perform() async throws -> some IntentResult & ProvidesDialog {
        try await requestConfirmation(
            actionName: .continue,
            dialog: "Reset all Listenify sound and playback settings to their defaults? Custom equalizer presets are kept."
        )
        try await siri.run(Self.catalog.id) { $0.resetAudioSettings() }
        return .result(dialog: "Sound settings are back to their defaults.")
    }

    static let catalog = SiriActionDescriptor(
        ResetListenifyAudioSettingsIntent.self, .audioExperience, "arrow.counterclockwise",
        examples: ["Reset the sound settings in Listenify"],
        confirmation: true,
        keywords: ["reset", "defaults", "restore", "audio"]
    )
}

@available(iOS 27.3, *)
@AppIntent(.tool)
struct GetListenifyAudioStatusIntent: SiriCataloguedIntent {
    static let title: LocalizedStringResource = "Read Listenify Audio Configuration"
    static let description: IntentDescription? = IntentDescription(
        "Returns Listenify's current sound configuration: the equalizer and its preset, volume normalization, AutoMix, crossfade length and Audio Experience, and whether effects are actually processing the current song. Read-only.",
        categoryName: "Audio",
        searchKeywords: ["is the equalizer on", "audio settings", "is Audio Experience on", "sound settings"]
    )
    static let supportedModes: IntentModes = .background

    @Dependency private var siri: SiriManager

    func perform() async throws -> some ReturnsValue<String> & ProvidesDialog {
        let text = try await siri.run(Self.catalog.id) { $0.audioStatus() }
        return .result(value: text, dialog: "\(text)")
    }

    static let catalog = SiriActionDescriptor(
        GetListenifyAudioStatusIntent.self, .audioExperience, "waveform.path.ecg",
        examples: ["Is the equalizer on in Listenify?", "What are my audio settings in Listenify?", "Is Audio Experience on in Listenify?"],
        keywords: ["audio", "status", "equalizer", "configuration"],
        preview: .audioStatus
    )
}

@available(iOS 27.3, *)
extension SiriActionRegistry {
    static let audioIntents: [any SiriCataloguedIntent.Type] = [
        SetListenifyAudioSettingIntent.self, SetListenifyAudioExperienceIntent.self, SetListenifyEqualizerPresetIntent.self,
        SetListenifyCrossfadeIntent.self, ResetListenifyAudioSettingsIntent.self, GetListenifyAudioStatusIntent.self,
    ]
}
