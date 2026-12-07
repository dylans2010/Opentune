import AEFoundation
import AEDSP
import AEFormat
import AEIntelligence
import Foundation

/// Deterministic invalidation key and settings digest.
///
/// `invalidationKey = SHA256(contentFingerprint || analysisEngineVersion || profileSchemaVersion
/// || formatSpecVersion || settingsDigest)`, joined with a separator that cannot appear in any of
/// the components, then hex encoded.
public enum ProfileInvalidationHash {
    private static let separator = "\u{1F}"

    public static func key(
        contentFingerprint: String,
        analysisVersion: String,
        profileSchemaVersion: Int,
        formatSpecVersion: String,
        settingsDigest: String
    ) -> String {
        let canonical = [
            contentFingerprint.lowercased(),
            analysisVersion,
            String(profileSchemaVersion),
            formatSpecVersion,
            settingsDigest,
        ].joined(separator: separator)
        return AESHA256.hexDigest(canonical)
    }

    public static func settingsDigest(_ configuration: AEConfiguration) -> String {
        // Only settings that actually change the compiled plan participate. A cosmetic change
        // (e.g. a UI preference) must not invalidate thousands of profiles.
        let relevant = RelevantSettings(configuration: configuration)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        guard let data = try? encoder.encode(relevant) else { return "" }
        return AESHA256.hexDigest(data)
    }

    public static func settingsDigest(_ dsp: AEDSPConfiguration) -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        guard let data = try? encoder.encode(dsp.sanitized()) else { return "" }
        return AESHA256.hexDigest(data)
    }

    /// True when a stored profile must be rebuilt for the current inputs.
    public static func isOutdated(
        profile: AEOptimizationProfile,
        currentContentFingerprint: String,
        analysisVersion: String,
        formatSpecVersion: String,
        settingsDigest: String
    ) -> Bool {
        let expected = key(
            contentFingerprint: currentContentFingerprint,
            analysisVersion: analysisVersion,
            profileSchemaVersion: AEOptimizationProfile.currentSchemaVersion,
            formatSpecVersion: formatSpecVersion,
            settingsDigest: settingsDigest
        )
        return profile.invalidationKey != expected || profile.schemaVersion != AEOptimizationProfile.currentSchemaVersion
    }

    /// Stable per-profile key derivation used by the tests and the scheduler.
    public static func key(for profile: AEOptimizationProfile, settingsDigest: String) -> String {
        key(
            contentFingerprint: profile.contentDigest,
            analysisVersion: profile.metrics.analysisVersion,
            profileSchemaVersion: profile.schemaVersion,
            formatSpecVersion: AEVersionInfo.containerSpecVersion,
            settingsDigest: settingsDigest
        )
    }
}

/// The settings subset that changes a compiled plan.
private struct RelevantSettings: Codable {
    var isEnabled: Bool
    var profile: AEProcessingProfile
    var mode: AEProcessingMode
    var immersiveEnabled: Bool
    var stereoImmersive: Bool
    var hoaOrder: Int
    var eqBands: [AEEQBand]
    var iso226: Bool
    var crossfeed: Bool
    var crossfeedAmount: Double
    var dynamicRangeManagement: Bool
    var lowVolumeEnhancement: Bool
    var acousticsEnabled: Bool
    var acousticsPreset: AEConfiguration.Acoustics.Preset
    var acousticsWetLevel: Double
    var precision: AEDSPConfiguration.Precision
    var dither: AEDSPConfiguration.DitherMode
    var loudnessMode: AEDSPConfiguration.LoudnessMode
    var targetLUFS: Double
    var headphoneProfileID: String?
    var audiogram: [Double]
    var codecProfile: AEConfiguration.Quality.CodecProfile

    init(configuration: AEConfiguration) {
        isEnabled = configuration.isEnabled
        profile = configuration.profile
        mode = configuration.mode
        immersiveEnabled = configuration.immersive.isEnabled
        stereoImmersive = configuration.immersive.stereoImmersive
        hoaOrder = configuration.immersive.hoaOrder
        eqBands = configuration.adaptive.eqBands + configuration.customEQ
        iso226 = configuration.adaptive.iso226Compensation
        crossfeed = configuration.adaptive.crossfeed
        crossfeedAmount = configuration.adaptive.crossfeedAmount
        dynamicRangeManagement = configuration.adaptive.dynamicRangeManagement
        lowVolumeEnhancement = configuration.adaptive.lowVolumeEnhancement
        acousticsEnabled = configuration.acoustics.isEnabled
        acousticsPreset = configuration.acoustics.preset
        acousticsWetLevel = configuration.acoustics.wetLevel
        precision = configuration.quality.precision
        dither = configuration.quality.dither
        loudnessMode = configuration.quality.loudnessMode
        targetLUFS = configuration.quality.targetLUFS
        headphoneProfileID = configuration.headphoneTargetProfileID
        audiogram = configuration.adaptive.audiogramCompensationDB
        codecProfile = configuration.quality.codecProfile
    }
}

extension AEConfiguration {
    var headphoneTargetProfileID: String? {
        adaptive.headphoneTargetProfileID ?? headphoneProfileID
    }
}
