import CoreText
import SwiftUI

// MARK: - Typography engine
//
// Global and per-category typography. Global design/weight bridge into the
// existing `appearance.font` / `appearance.weight` keys consumed by
// `AppReadability`; per-category styles are exposed via `font(for:size:)` and
// the `SKTextStyle` configs used by StyleKit surfaces and the lyrics renderer.

enum SKTypeRole: String, Codable, Sendable, CaseIterable, Identifiable {
    case base, headings, body, captions, songTitle, artistName,
         playlistTitle, navigationTitle, numeric

    var id: String { rawValue }
    var displayName: String {
        switch self {
        case .base: return String(localized: "Base")
        case .headings: return String(localized: "Headings")
        case .body: return String(localized: "Body")
        case .captions: return String(localized: "Captions")
        case .songTitle: return String(localized: "Song Titles")
        case .artistName: return String(localized: "Artist Names")
        case .playlistTitle: return String(localized: "Playlist Titles")
        case .navigationTitle: return String(localized: "Navigation Titles")
        case .numeric: return String(localized: "Numbers")
        }
    }
}

@MainActor
@Observable
final class SKTypographyEngine {
    static let shared = SKTypographyEngine()

    private(set) var current = SKTypographyStyle()
    /// Names of fonts successfully registered this session (for UI display).
    private(set) var registeredFonts: [SKImportedFont] = []
    private var lastApplied: SKTypographyStyle?

    private init() {}

    func apply(_ style: SKTypographyStyle) {
        guard style != lastApplied else { return }
        lastApplied = style
        current = style

        // Bridge global design/weight into the existing readability pipeline.
        let d = UserDefaults.standard
        let designKey: String
        switch style.base.design {
        case .rounded: designKey = "rounded"
        case .serif: designKey = "serif"
        case .monospaced: designKey = "monospaced"
        case .system, .custom: designKey = "system"
        }
        d.set(designKey, forKey: "appearance.font")
        switch style.base.weight {
        case .medium, .semibold: d.set("medium", forKey: "appearance.weight")
        case .bold, .heavy, .black: d.set("bold", forKey: "appearance.weight")
        default: d.set("regular", forKey: "appearance.weight")
        }
    }

    func style(for role: SKTypeRole) -> SKTextStyle {
        switch role {
        case .base: return current.base
        case .headings: return current.headings
        case .body: return current.body
        case .captions: return current.captions
        case .songTitle: return current.songTitle
        case .artistName: return current.artistName
        case .playlistTitle: return current.playlistTitle
        case .navigationTitle: return current.navigationTitle
        case .numeric: return current.numeric
        }
    }

    func font(for role: SKTypeRole, size: CGFloat) -> Font {
        style(for: role).font(size: size * current.sizeScale)
    }

    // MARK: Font import & registration

    enum FontImportError: Error, LocalizedError {
        case unreadable
        case notAFont
        case registrationFailed

        var errorDescription: String? {
            switch self {
            case .unreadable: return String(localized: "The selected file could not be read.")
            case .notAFont: return String(localized: "The selected file is not a supported font.")
            case .registrationFailed: return String(localized: "The font could not be registered on this device.")
            }
        }
    }

    /// Validates and installs a font file into StyleKit's Fonts directory.
    /// Returns nil when the file is not a usable font.
    func importFont(from sourceURL: URL) throws -> SKImportedFont {
        let accessing = sourceURL.startAccessingSecurityScopedResource()
        defer { if accessing { sourceURL.stopAccessingSecurityScopedResource() } }

        guard let data = try? Data(contentsOf: sourceURL) else { throw FontImportError.unreadable }
        guard let provider = CGDataProvider(data: data as CFData),
              let font = CGFont(provider) else { throw FontImportError.notAFont }
        guard let postScript = font.postScriptName as String? else { throw FontImportError.notAFont }

        let store = SKConfigurationStore.shared
        store.ensureDirectories()
        let fileName = "\(postScript).\(sourceURL.pathExtension.isEmpty ? "ttf" : sourceURL.pathExtension)"
        let destination = SKConfigurationStore.fontsURL.appendingPathComponent(fileName)
        if FileManager.default.fileExists(atPath: destination.path) {
            try? FileManager.default.removeItem(at: destination)
        }
        try data.write(to: destination, options: .atomic)

        var error: Unmanaged<CFError>?
        if !CTFontManagerRegisterFontsForURL(destination as CFURL, .process, &error) {
            // kCTFontManagerErrorAlreadyRegistered is acceptable.
            let code = (error?.takeRetainedValue() as Error? as NSError?)?.code ?? -1
            if code != 105 { throw FontImportError.registrationFailed }
        }
        let imported = SKImportedFont(
            postScriptName: postScript,
            displayName: font.fullName as String? ?? postScript,
            fileName: fileName
        )
        if !registeredFonts.contains(imported) { registeredFonts.append(imported) }
        return imported
    }

    /// Re-registers fonts persisted in StyleKit storage after launch.
    func registerPersistedFonts(_ fonts: [SKImportedFont]) {
        for font in fonts {
            let url = SKConfigurationStore.fontsURL.appendingPathComponent(font.fileName)
            guard FileManager.default.fileExists(atPath: url.path) else { continue }
            CTFontManagerRegisterFontsForURL(url as CFURL, .process, nil)
        }
        registeredFonts = fonts
    }

    func removeFont(_ font: SKImportedFont) {
        let url = SKConfigurationStore.fontsURL.appendingPathComponent(font.fileName)
        CTFontManagerUnregisterFontsForURL(url as CFURL, .process, nil)
        try? FileManager.default.removeItem(at: url)
        registeredFonts.removeAll { $0.id == font.id }
    }
}
