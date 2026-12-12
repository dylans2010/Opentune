import SwiftUI

// MARK: - Core Customization navigation

/// All Core Customization sub-destinations. Registered once at the root of
/// `RoutedStack` — pushed with `NavigationLink(value:)`.
enum SKDestination: Hashable {
    case hub
    case lyricsCustomization
    case lyricsGallery
    case lyricsEditor(profileID: String)
    case playerCustomization
    case playerLayoutEditor
    case themeCustomization
    case artworkCustomization
    case layoutCustomization
    case typographyCustomization
    case motionCustomization
    case shaderCustomization
    case hapticsCustomization
    case audioExperienceCustomization
    case componentCustomization
    case myStyles
    case styleEditor(profileID: String)
    case adaptiveStyles
    case styleAutomation
    case importExport
    case accessibilityCustomization
    case styleDiagnostics
    case styleInspector(category: String)
}

struct SKDestinationView: View {
    let destination: SKDestination

    var body: some View {
        switch destination {
        case .hub:
            SKCoreCustomizationView()
        case .lyricsCustomization:
            SKLyricsCustomizationView()
        case .lyricsGallery:
            SKLyricsStyleGalleryView()
        case let .lyricsEditor(profileID):
            SKLyricsStyleEditorView(profileID: profileID)
        case .playerCustomization:
            SKPlayerCustomizationView()
        case .playerLayoutEditor:
            SKPlayerLayoutEditorView()
        case .themeCustomization:
            SKThemeCustomizationView()
        case .artworkCustomization:
            SKArtworkCustomizationView()
        case .layoutCustomization:
            SKLayoutCustomizationView()
        case .typographyCustomization:
            SKTypographyCustomizationView()
        case .motionCustomization:
            SKMotionCustomizationView()
        case .shaderCustomization:
            SKShaderCustomizationView()
        case .hapticsCustomization:
            SKHapticsCustomizationView()
        case .audioExperienceCustomization:
            SKAudioExperienceCustomizationView()
        case .componentCustomization:
            SKComponentCustomizationView()
        case .myStyles:
            SKMyStylesView()
        case let .styleEditor(profileID):
            SKStyleEditorView(profileID: profileID)
        case .adaptiveStyles:
            SKAdaptiveStylesView()
        case .styleAutomation:
            SKStyleAutomationView()
        case .importExport:
            SKImportExportView()
        case .accessibilityCustomization:
            SKAccessibilityCustomizationView()
        case .styleDiagnostics:
            SKStyleDiagnosticsView()
        case let .styleInspector(category):
            SKStyleInspectorView(category: SKStyleCategory(rawValue: category) ?? .lyrics)
        }
    }
}
