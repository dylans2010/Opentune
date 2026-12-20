import SwiftUI
import UIKit

enum InternalSymbol: String, CaseIterable, Sendable {
    case dj = "waveform.halfdashed.badge.sparkles"
    case rewind = "music.reverb"
    case sing = "apple.sing"
    case account = "person.crop.circle.badge.music.fill"
    case bluetooth = "bluetooth.circle.fill"
    case carPlay = "carplay"
    case hearingWarning = "ear.trianglebadge.exclamationmark.dots.fill"
    case lossless = "apple.music.lossless"
    case dolby = "dolby.logo"
    case spatial = "spatial"
    case musicSparkles = "music.badge.sparkles"
    case library = "music"
    case social = "music.on.person"
    case musicUnavailable = "music.slash"
    case privacy = "privacy.handshake"
    case explainLyrics = "text.page.badge.sparkles.fill"
    case appearance = "appearance.darkmode"
    case videoSing = "music.on.film"

    var name: String { rawValue }

    var fallbackSystemName: String {
        switch self {
        case .dj: return "waveform"
        case .rewind: return "chart.bar.fill"
        case .sing: return "music.mic"
        case .account: return "person.crop.circle.fill"
        case .bluetooth: return "dot.radiowaves.left.and.right"
        case .carPlay: return "car.fill"
        case .hearingWarning: return "ear.trianglebadge.exclamationmark"
        case .lossless: return "waveform"
        case .dolby: return "hifispeaker.2.fill"
        case .spatial: return "person.spatialaudio.fill"
        case .musicSparkles: return "apple.intelligence"
        case .library: return "books.vertical.fill"
        case .social: return "person.2.fill"
        case .musicUnavailable: return "wifi.slash"
        case .privacy: return "hand.raised"
        case .explainLyrics: return "text.quote"
        case .appearance: return "paintpalette"
        case .videoSing: return "video.fill"
        }
    }
}

@MainActor
enum InternalSymbols {
    private static let glyphBundle = Bundle(path: "/System/Library/CoreServices/CoreGlyphsPrivate.bundle")
    private static var availability: [String: Bool] = [:]
    private static let registered: [String: InternalSymbol] = Dictionary(
        uniqueKeysWithValues: InternalSymbol.allCases.map { ($0.rawValue, $0) }
    )

    static func isAvailable(_ name: String) -> Bool {
        if let known = availability[name] { return known }
        let found = glyphBundle.map { UIImage(named: name, in: $0, with: nil) != nil } ?? false
        availability[name] = found
        return found
    }

    static func symbol(named name: String) -> InternalSymbol? {
        registered[name]
    }
}

extension Label where Title == Text, Icon == Image {
    @MainActor
    init(_ title: LocalizedStringKey, internalSymbol symbol: InternalSymbol) {
        self.init {
            Text(title)
        } icon: {
            Image(internalSymbol: symbol).symbolRenderingMode(.multicolor)
        }
    }
}

struct MusicSparklesSymbol: View {
    var size: CGFloat = 20

    var body: some View {
        Image(internalSymbol: .musicSparkles)
            .symbolRenderingMode(.multicolor)
            .font(.system(size: size, weight: .semibold))
            .foregroundStyle(AppTheme.intelligenceGradient)
            .accessibilityHidden(true)
    }
}

extension Image {
    @MainActor
    init(internalSymbol symbol: InternalSymbol) {
        self = Image.internalSymbol(symbol.rawValue, fallback: symbol.fallbackSystemName)
    }

    @MainActor
    static func internalSymbol(_ name: String, fallback: String) -> Image {
        InternalSymbols.isAvailable(name) ? Image(_internalSystemName: name) : Image(systemName: fallback)
    }

    @MainActor
    static func symbol(_ name: String) -> Image {
        if let registered = InternalSymbols.symbol(named: name) { return Image(internalSymbol: registered) }
        return Image(systemName: name)
    }
}
