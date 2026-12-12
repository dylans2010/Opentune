import Foundation
import SwiftUI

// MARK: - Design tokens
//
// The compiler turns one resolved style into a flat, typed token set. Tokens
// are cheap to compare and cheap to read, so no view or engine has to walk the
// profile graph again during layout or rendering. Both previews and production
// surfaces read the compiled values, which is what keeps the two in step.

struct SKColorTokens: Hashable, Sendable {
    var accentHex: String?
    var backgroundHex: String?
    var surfaceHex: String?
    var primaryTextHex: String?
    var lyricActiveHex: String
    var lyricInactiveHex: String
    var lyricInactiveOpacity: Double
    var wordHighlightHex: String
    var artworkAdaptive: Bool
}

struct SKTypographyTokens: Hashable, Sendable {
    var globalSizeScale: Double
    var baseWeight: SKFontWeight
    var lyricSizeScale: Double
    var lyricInactiveScale: Double
    var lyricWeight: SKFontWeight
    var lyricLineSpacing: Double
    var lyricTracking: Double
    var lyricAlignment: SKHorizontalAlignment
}

struct SKSpacingTokens: Hashable, Sendable {
    var densityScale: Double
    var rowHeightScale: Double
    var controlSpacingScale: Double
    /// Base card gap in points after the density scale.
    var cardGap: Double
}

struct SKSizeTokens: Hashable, Sendable {
    var playerArtworkScale: Double
    var playerArtworkCornerRadius: Double
    var componentCardCornerRadius: Double
    var libraryArtworkScale: Double
}

struct SKMaterialTokens: Hashable, Sendable {
    var materialIntensity: Double
    var transparency: Double
    var cardStyle: String
    var searchFieldStyle: String
}

struct SKBorderTokens: Hashable, Sendable {
    var artworkBorder: SKBorderSpec
    var borderOpacity: Double
}

struct SKShadowTokens: Hashable, Sendable {
    var artworkShadow: SKShadowSpec
    var shadowIntensity: Double
}

struct SKAnimationTokens: Hashable, Sendable {
    var preset: SKMotionPreset
    var durationMultiplier: Double
    var speedMultiplier: Double
    var springResponse: Double
    var springDamping: Double
    var animatesDecorations: Bool
}

struct SKHapticTokens: Hashable, Sendable {
    var isEnabled: Bool
    var intensity: Double
    var sharpness: Double
    var disabledActions: [SKHapticAction]
}

struct SKArtworkTokens: Hashable, Sendable {
    var presentation: SKArtworkPresentation
    var blurRadius: Double
    var dimming: Double
    var saturation: Double
    var hasCustomBackground: Bool
}

struct SKLayoutTokens: Hashable, Sendable {
    var homeSectionOrder: [SKHomeSection]
    var hiddenHomeSections: [SKHomeSection]
    var gridColumns: Int
    var showsMetadata: Bool
    var showsTabLabels: Bool
    var libraryPresentation: SKLibraryPresentation
}

struct SKAudioTokens: Hashable, Sendable {
    var bass: Double?
    var treble: Double?
    var preamp: Double?
    var balance: Double?
    var stereoWidth: Double?
    var loudnessNormalization: Bool?
    var effectsBypassed: Bool?
}

struct SKEffectTokens: Hashable, Sendable {
    var renderedLayerIDs: [SKEffectID]
    var unsupportedLayerIDs: [SKEffectID]
    var qualityCap: Double
}

/// One compiled style. `contentHash` is stable for the same values, so the
/// runtime engine can tell "nothing changed" without diffing every field.
struct SKCompiledStyle: Hashable, Sendable {
    var colors = SKColorTokens(
        accentHex: nil, backgroundHex: nil, surfaceHex: nil, primaryTextHex: nil,
        lyricActiveHex: "#FFFFFF", lyricInactiveHex: "#FFFFFF",
        lyricInactiveOpacity: 0.5, wordHighlightHex: "#FFFFFF", artworkAdaptive: false
    )
    var typography = SKTypographyTokens(
        globalSizeScale: 1, baseWeight: .regular, lyricSizeScale: 1,
        lyricInactiveScale: 1, lyricWeight: .semibold, lyricLineSpacing: 1,
        lyricTracking: 0, lyricAlignment: .center
    )
    var spacing = SKSpacingTokens(densityScale: 1, rowHeightScale: 1, controlSpacingScale: 1, cardGap: 12)
    var sizes = SKSizeTokens(
        playerArtworkScale: 1, playerArtworkCornerRadius: 10,
        componentCardCornerRadius: 16, libraryArtworkScale: 1
    )
    var materials = SKMaterialTokens(materialIntensity: 1, transparency: 1, cardStyle: "glass", searchFieldStyle: "system")
    var borders = SKBorderTokens(artworkBorder: SKBorderSpec(), borderOpacity: 0.15)
    var shadows = SKShadowTokens(artworkShadow: SKShadowSpec(), shadowIntensity: 1)
    var animation = SKAnimationTokens(
        preset: .system, durationMultiplier: 1, speedMultiplier: 1,
        springResponse: 0.5, springDamping: 0.85, animatesDecorations: true
    )
    var haptics = SKHapticTokens(isEnabled: true, intensity: 1, sharpness: 0.5, disabledActions: [])
    var artwork = SKArtworkTokens(presentation: .blurred, blurRadius: 30, dimming: 0.5, saturation: 1, hasCustomBackground: false)
    var layout = SKLayoutTokens(
        homeSectionOrder: SKHomeSection.allCases, hiddenHomeSections: [], gridColumns: 2,
        showsMetadata: true, showsTabLabels: true, libraryPresentation: .list
    )
    var audio = SKAudioTokens()
    var effects = SKEffectTokens(renderedLayerIDs: [], unsupportedLayerIDs: [], qualityCap: 1)
    var contentHash: UInt64 = 0
    var categoryHashes: [SKStyleCategory: UInt64] = [:]

    static let initial = SKStyleCompiler.compile(SKResolvedStyle(), context: SKStyleContext.current())
}

// MARK: - Compiler

enum SKStyleCompiler {
    /// Compiles a resolved style into tokens plus per-category hashes.
    /// Pure and deterministic for a given style + appearance scheme.
    static func compile(_ style: SKResolvedStyle, context: SKStyleContext) -> SKCompiledStyle {
        var compiled = SKCompiledStyle()
        let theme = style.theme.tokens(for: context.isDarkAppearance ? .dark : .light)
        let lyrics = style.lyrics

        compiled.colors = SKColorTokens(
            accentHex: theme.accentHex,
            backgroundHex: theme.backgroundHex,
            surfaceHex: theme.surfaceHex,
            primaryTextHex: theme.primaryTextHex,
            lyricActiveHex: lyrics.colors.active.hex,
            lyricInactiveHex: lyrics.colors.inactive.hex,
            lyricInactiveOpacity: lyrics.colors.inactive.opacity,
            wordHighlightHex: lyrics.colors.wordHighlight.hex,
            artworkAdaptive: lyrics.colors.active.kind == .artworkAdaptive
                || theme.artworkDerived
        )

        compiled.typography = SKTypographyTokens(
            globalSizeScale: style.typography.sizeScale,
            baseWeight: style.typography.base.weight,
            lyricSizeScale: lyrics.typography.activeSizeScale,
            lyricInactiveScale: lyrics.typography.inactiveSizeScale,
            lyricWeight: lyrics.typography.primary.weight,
            lyricLineSpacing: lyrics.typography.primary.lineSpacing,
            lyricTracking: lyrics.typography.primary.tracking,
            lyricAlignment: lyrics.typography.alignment
        )

        compiled.spacing = SKSpacingTokens(
            densityScale: style.layout.densityScale,
            rowHeightScale: style.layout.libraryRowHeight,
            controlSpacingScale: style.player.controls.spacingScale,
            cardGap: 12 * style.layout.densityScale
        )

        compiled.sizes = SKSizeTokens(
            playerArtworkScale: style.player.artwork.sizeScale,
            playerArtworkCornerRadius: style.player.artwork.cornerRadius ?? 10,
            componentCardCornerRadius: 16 * style.components.cardCornerRadius,
            libraryArtworkScale: style.layout.libraryArtworkSize
        )

        compiled.materials = SKMaterialTokens(
            materialIntensity: theme.materialIntensity,
            transparency: theme.transparency,
            cardStyle: style.components.cardStyle,
            searchFieldStyle: style.components.searchFieldStyle
        )

        compiled.borders = SKBorderTokens(
            artworkBorder: style.player.artwork.border,
            borderOpacity: style.components.borderOpacity
        )

        compiled.shadows = SKShadowTokens(
            artworkShadow: style.player.artwork.shadow,
            shadowIntensity: theme.shadowIntensity
        )

        compiled.animation = SKAnimationTokens(
            preset: style.motion.preset,
            durationMultiplier: style.motion.transitionDuration,
            speedMultiplier: style.motion.speedMultiplier,
            springResponse: style.motion.springResponse,
            springDamping: style.motion.springDamping,
            animatesDecorations: !(context.reduceMotion
                || style.motion.reducedAnimationMode
                || style.motion.disableOptionalAnimations
                || style.motion.preset == .static)
        )

        compiled.haptics = SKHapticTokens(
            isEnabled: style.haptics.effectiveEnabled,
            intensity: style.haptics.effectiveIntensity,
            sharpness: style.haptics.sharpness,
            disabledActions: style.haptics.disabledActions
        )

        compiled.artwork = SKArtworkTokens(
            presentation: style.artwork.presentation,
            blurRadius: style.artwork.blurRadius,
            dimming: style.artwork.backgroundDimming,
            saturation: style.artwork.saturation,
            hasCustomBackground: style.artwork.customBackgroundHex != nil
        )

        compiled.layout = SKLayoutTokens(
            homeSectionOrder: style.layout.homeSectionOrder,
            hiddenHomeSections: style.layout.hiddenHomeSections,
            gridColumns: max(1, style.layout.gridColumns),
            showsMetadata: style.layout.showMetadata,
            showsTabLabels: style.layout.showTabLabels,
            libraryPresentation: style.layout.libraryPresentation
        )

        compiled.audio = SKAudioTokens(
            bass: style.audioExperience.bass,
            treble: style.audioExperience.treble,
            preamp: style.audioExperience.preampGain,
            balance: style.audioExperience.stereoBalance,
            stereoWidth: style.audioExperience.stereoWidth,
            loudnessNormalization: style.audioExperience.loudnessNormalization,
            effectsBypassed: style.audioExperience.effectsBypassed
        )

        let enabledLayers = style.effects.layers.filter(\.enabled)
        compiled.effects = SKEffectTokens(
            renderedLayerIDs: enabledLayers.filter { $0.effect.isSwiftUIRenderable }.map(\.effect),
            unsupportedLayerIDs: enabledLayers.filter { !$0.effect.isSwiftUIRenderable }.map(\.effect),
            qualityCap: style.effects.qualityCap
        )

        var hashes: [SKStyleCategory: UInt64] = [:]
        for category in SKStyleCategory.allCases {
            hashes[category] = hash(String(describing: style.categoryValue(category))
                + "|" + (context.isDarkAppearance ? "dark" : "light"))
        }
        compiled.categoryHashes = hashes
        let digest = SKStyleCategory.allCases
            .map { String(hashes[$0] ?? 0) }
            .joined(separator: ":")
        compiled.contentHash = hash(digest)
        return compiled
    }

    /// FNV-1a — deterministic across launches, unlike `hashValue`.
    static func hash(_ string: String) -> UInt64 {
        var value: UInt64 = 0xcbf2_9ce4_8422_2325
        for byte in string.utf8 {
            value ^= UInt64(byte)
            value = value &* 0x0000_0100_0000_01B3
        }
        return value
    }
}

// MARK: - Token engine

/// Holds the compiled style for the whole app. Views read `current`; the
/// runtime engine is the only writer.
@MainActor
@Observable
final class SKDesignTokenEngine {
    static let shared = SKDesignTokenEngine()

    private(set) var current = SKCompiledStyle.initial
    private(set) var compileCount = 0

    private init() {}

    func update(_ compiled: SKCompiledStyle) {
        guard compiled != current else { return }
        current = compiled
        compileCount += 1
    }
}
