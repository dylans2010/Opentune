import Foundation
import SwiftUI

struct ListenifySupportedLanguage: Identifiable, Hashable, Sendable {
    let id: String
    let nativeName: String
    let englishName: String
    let isRightToLeft: Bool
}

@MainActor
final class ListenifyLocalizationManager: ObservableObject {
    static let shared = ListenifyLocalizationManager()
    static let preferenceKey = "general.appLanguage"

    @Published private(set) var selectedLanguageID: String
    @Published private(set) var overrideIsActive: Bool

    let supportedLanguages: [ListenifySupportedLanguage] = [
        .init(id: "en", nativeName: "English", englishName: "English", isRightToLeft: false),
        .init(id: "es-419", nativeName: "Español (Latinoamérica)", englishName: "Spanish (Latin America)", isRightToLeft: false),
        .init(id: "es", nativeName: "Español (España)", englishName: "Spanish (Spain)", isRightToLeft: false),
        .init(id: "fr", nativeName: "Français", englishName: "French", isRightToLeft: false),
        .init(id: "fr-CA", nativeName: "Français canadien", englishName: "French (Canada)", isRightToLeft: false),
        .init(id: "de", nativeName: "Deutsch", englishName: "German", isRightToLeft: false),
        .init(id: "it", nativeName: "Italiano", englishName: "Italian", isRightToLeft: false),
        .init(id: "pt-BR", nativeName: "Português (Brasil)", englishName: "Portuguese (Brazil)", isRightToLeft: false),
        .init(id: "pt-PT", nativeName: "Português (Portugal)", englishName: "Portuguese (Portugal)", isRightToLeft: false),
        .init(id: "ja", nativeName: "日本語", englishName: "Japanese", isRightToLeft: false),
        .init(id: "ko", nativeName: "한국어", englishName: "Korean", isRightToLeft: false),
        .init(id: "zh-Hans", nativeName: "简体中文", englishName: "Simplified Chinese", isRightToLeft: false),
        .init(id: "zh-Hant", nativeName: "繁體中文", englishName: "Traditional Chinese", isRightToLeft: false),
        .init(id: "ar", nativeName: "العربية", englishName: "Arabic", isRightToLeft: true),
        .init(id: "hi", nativeName: "हिन्दी", englishName: "Hindi", isRightToLeft: false),
        .init(id: "ru", nativeName: "Русский", englishName: "Russian", isRightToLeft: false),
        .init(id: "uk", nativeName: "Українська", englishName: "Ukrainian", isRightToLeft: false),
        .init(id: "tr", nativeName: "Türkçe", englishName: "Turkish", isRightToLeft: false),
        .init(id: "nl", nativeName: "Nederlands", englishName: "Dutch", isRightToLeft: false),
        .init(id: "pl", nativeName: "Polski", englishName: "Polish", isRightToLeft: false),
        .init(id: "sv", nativeName: "Svenska", englishName: "Swedish", isRightToLeft: false),
        .init(id: "da", nativeName: "Dansk", englishName: "Danish", isRightToLeft: false),
        .init(id: "nb", nativeName: "Norsk bokmål", englishName: "Norwegian Bokmål", isRightToLeft: false),
        .init(id: "fi", nativeName: "Suomi", englishName: "Finnish", isRightToLeft: false),
        .init(id: "el", nativeName: "Ελληνικά", englishName: "Greek", isRightToLeft: false),
        .init(id: "cs", nativeName: "Čeština", englishName: "Czech", isRightToLeft: false),
        .init(id: "ro", nativeName: "Română", englishName: "Romanian", isRightToLeft: false),
        .init(id: "id", nativeName: "Bahasa Indonesia", englishName: "Indonesian", isRightToLeft: false),
        .init(id: "vi", nativeName: "Tiếng Việt", englishName: "Vietnamese", isRightToLeft: false),
        .init(id: "th", nativeName: "ไทย", englishName: "Thai", isRightToLeft: false),
        .init(id: "he", nativeName: "עברית", englishName: "Hebrew", isRightToLeft: true),
        .init(id: "ms", nativeName: "Bahasa Melayu", englishName: "Malay", isRightToLeft: false),
        .init(id: "hu", nativeName: "Magyar", englishName: "Hungarian", isRightToLeft: false),
        .init(id: "hr", nativeName: "Hrvatski", englishName: "Croatian", isRightToLeft: false),
        .init(id: "sk", nativeName: "Slovenčina", englishName: "Slovak", isRightToLeft: false),
        .init(id: "fil", nativeName: "Filipino", englishName: "Filipino", isRightToLeft: false),
    ]

    private init() {
        let stored = UserDefaults.standard.string(forKey: Self.preferenceKey) ?? ""
        selectedLanguageID = stored
        overrideIsActive = !stored.isEmpty
    }

    var locale: Locale {
        overrideIsActive ? Locale(identifier: selectedLanguageID) : .current
    }

    var layoutDirection: LayoutDirection {
        guard overrideIsActive,
              let language = supportedLanguages.first(where: { $0.id == selectedLanguageID }) else {
            return .leftToRight
        }
        return language.isRightToLeft ? .rightToLeft : .leftToRight
    }

    var selectedLanguage: ListenifySupportedLanguage? {
        supportedLanguages.first { $0.id == selectedLanguageID }
    }

    func selectLanguage(_ identifier: String) {
        let validIdentifier = supportedLanguages.contains { $0.id == identifier } ? identifier : ""
        selectedLanguageID = validIdentifier
        overrideIsActive = !validIdentifier.isEmpty
        let defaults = UserDefaults.standard
        defaults.set(validIdentifier, forKey: Self.preferenceKey)
        if validIdentifier.isEmpty {
            defaults.removeObject(forKey: "AppleLanguages")
        } else {
            defaults.set([validIdentifier], forKey: "AppleLanguages")
        }
        defaults.synchronize()
    }

    func applyStoredPreference() {
        guard overrideIsActive, !selectedLanguageID.isEmpty else { return }
        UserDefaults.standard.set([selectedLanguageID], forKey: "AppleLanguages")
    }
}
