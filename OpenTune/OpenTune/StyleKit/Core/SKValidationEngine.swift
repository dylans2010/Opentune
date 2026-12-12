import Foundation

// MARK: - Validation engine
//
// Strict, deterministic validation for profiles and imported `.listenifystyle`
// documents. Returns a list of issues and a sanitized copy — never throws for
// recoverable problems; rejects hard-failures (executable content, oversized
// assets, unsupported schema) outright.

struct SKValidationIssue: Hashable, Sendable {
    enum Severity: String, Sendable { case warning, error }
    var severity: Severity
    var path: String
    var message: String
}

enum SKValidationError: Error, LocalizedError, Sendable {
    case malformedFile
    case unsupportedSchema(found: Int, supported: Int)
    case assetTooLarge(path: String, limit: Int)
    case executableContent(path: String)
    case unsafePath(path: String)

    var errorDescription: String? {
        switch self {
        case .malformedFile:
            return String(localized: "The style file could not be read.")
        case let .unsupportedSchema(found, supported):
            return String(localized: "This style requires a newer format (v\(found)). This version of Listenify supports up to v\(supported).")
        case let .assetTooLarge(path, limit):
            return String(localized: "The embedded asset \"\(path)\" exceeds the \(limit / 1024) KB limit.")
        case let .executableContent(path):
            return String(localized: "The style contains executable content (\(path)), which is not allowed.")
        case let .unsafePath(path):
            return String(localized: "The style references an unsafe path (\(path)).")
        }
    }
}

enum SKValidationEngine {
    /// Hard limits.
    static let maxFontBytes = 4 * 1024 * 1024
    static let maxAssetBytes = 8 * 1024 * 1024
    static let maxFileBytes = 16 * 1024 * 1024
    static let maxEffectLayers = SKEffectsStyle.maxLayers
    static let bannedExtensions: Set<String> = ["dylib", "so", "exe", "bin", "metal", "metallib", "sh", "js"]

    /// Validates a decoded profile; clamps out-of-range values in place.
    static func validate(_ profile: inout SKStyleProfile) -> [SKValidationIssue] {
        var issues: [SKValidationIssue] = []

        profile.name = profile.name.trimmingCharacters(in: .whitespacesAndNewlines)
        if profile.name.isEmpty {
            profile.name = String(localized: "Style")
            issues.append(SKValidationIssue(severity: .warning, path: "name", message: "Empty style name replaced."))
        }
        if profile.name.count > 120 {
            profile.name = String(profile.name.prefix(120))
            issues.append(SKValidationIssue(severity: .warning, path: "name", message: "Style name truncated to 120 characters."))
        }

        clamp(&profile.lyrics.typography.activeSizeScale, to: 0.4...3.0, path: "lyrics.typography.activeSizeScale", issues: &issues)
        clamp(&profile.lyrics.typography.inactiveSizeScale, to: 0.4...2.0, path: "lyrics.typography.inactiveSizeScale", issues: &issues)
        clamp(&profile.lyrics.animation.speed, to: 0.2...4.0, path: "lyrics.animation.speed", issues: &issues)
        clamp(&profile.lyrics.animation.duration, to: 0.05...3.0, path: "lyrics.animation.duration", issues: &issues)
        clamp(&profile.lyrics.animation.damping, to: 0.1...1.0, path: "lyrics.animation.damping", issues: &issues)
        clamp(&profile.lyrics.layout.inactiveBlur, to: 0...1, path: "lyrics.layout.inactiveBlur", issues: &issues)
        clamp(&profile.lyrics.layout.focusPosition, to: 0...1, path: "lyrics.layout.focusPosition", issues: &issues)

        clamp(&profile.player.artwork.sizeScale, to: 0.5...1.4, path: "player.artwork.sizeScale", issues: &issues)
        clamp(&profile.player.artwork.pausedScale, to: 0.5...1.2, path: "player.artwork.pausedScale", issues: &issues)
        clamp(&profile.player.controls.sizeScale, to: 0.7...1.4, path: "player.controls.sizeScale", issues: &issues)

        clamp(&profile.artwork.saturation, to: 0...3, path: "artwork.saturation", issues: &issues)
        clamp(&profile.artwork.blurRadius, to: 0...80, path: "artwork.blurRadius", issues: &issues)
        clamp(&profile.artwork.backgroundDimming, to: 0...1, path: "artwork.backgroundDimming", issues: &issues)

        clamp(&profile.motion.speedMultiplier, to: 0.2...4, path: "motion.speedMultiplier", issues: &issues)
        clamp(&profile.motion.springDamping, to: 0.1...1.0, path: "motion.springDamping", issues: &issues)

        clamp(&profile.haptics.intensity, to: 0...1.5, path: "haptics.intensity", issues: &issues)
        clamp(&profile.haptics.sharpness, to: 0...1, path: "haptics.sharpness", issues: &issues)

        if profile.effects.layers.count > maxEffectLayers {
            profile.effects.layers = Array(profile.effects.layers.prefix(maxEffectLayers))
            issues.append(SKValidationIssue(severity: .warning, path: "effects.layers", message: "Effect pipeline trimmed to \(maxEffectLayers) layers."))
        }
        // Only known renderable/trusted effect ids may remain; decode already
        // rejects unknown ids, so this is a defensive re-check.
        profile.effects.layers = profile.effects.layers.filter { SKEffectID.allCases.contains($0.effect) }

        clamp(&profile.audioExperience.bass, to: -12...12, path: "audio.bass", issues: &issues)
        clamp(&profile.audioExperience.treble, to: -12...12, path: "audio.treble", issues: &issues)
        clamp(&profile.audioExperience.midrange, to: -12...12, path: "audio.midrange", issues: &issues)
        clamp(&profile.audioExperience.preampGain, to: -12...12, path: "audio.preampGain", issues: &issues)
        clamp(&profile.audioExperience.stereoBalance, to: -1...1, path: "audio.stereoBalance", issues: &issues)
        clamp(&profile.audioExperience.stereoWidth, to: 0...2, path: "audio.stereoWidth", issues: &issues)
        clamp(&profile.audioExperience.crossfadeSeconds, to: 0...12, path: "audio.crossfade", issues: &issues)

        // Validate referenced fonts exist in our fonts directory or are
        // standard system requests.
        for font in profile.typography.customFonts {
            if font.fileName.contains("..") || font.fileName.contains("/") {
                issues.append(SKValidationIssue(severity: .error, path: "typography.customFonts", message: "Font \"\(font.fileName)\" has an unsafe path and was dropped."))
            }
        }
        profile.typography.customFonts.removeAll {
            $0.fileName.contains("..") || $0.fileName.contains("/")
        }

        return issues
    }

    private static func clamp(_ value: inout Double, to range: ClosedRange<Double>, path: String, issues: inout [SKValidationIssue]) {
        if !value.isFinite || value < range.lowerBound || value > range.upperBound {
            let clamped = value.isFinite ? min(max(value, range.lowerBound), range.upperBound) : range.lowerBound
            value = clamped
            issues.append(SKValidationIssue(severity: .warning, path: path, message: "Clamped to \(range.lowerBound)…\(range.upperBound)."))
        }
    }

    private static func clamp(_ value: inout Double?, to range: ClosedRange<Double>, path: String, issues: inout [SKValidationIssue]) {
        guard var v = value else { return }
        clamp(&v, to: range, path: path, issues: &issues)
        value = v
    }

    /// Validates a raw embedded asset before it is written to disk.
    static func validateAsset(data: Data, named name: String) throws {
        if data.count > maxAssetBytes {
            throw SKValidationError.assetTooLarge(path: name, limit: maxAssetBytes)
        }
        let ext = (name as NSString).pathExtension.lowercased()
        if bannedExtensions.contains(ext) {
            throw SKValidationError.executableContent(path: name)
        }
        if name.contains("..") || name.contains("/") || name.contains("\\") {
            throw SKValidationError.unsafePath(path: name)
        }
    }
}
