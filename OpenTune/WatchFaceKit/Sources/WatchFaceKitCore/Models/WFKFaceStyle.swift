import Foundation

public enum WFKTypographyPreset: String, Codable, CaseIterable, Hashable, Sendable {
    case rounded
    case system
    case serif
    case condensed
    case monospaced
    case light
    case bold

    public var title: String {
        switch self {
        case .rounded: return "Rounded"
        case .system: return "System"
        case .serif: return "Serif"
        case .condensed: return "Condensed"
        case .monospaced: return "Monospaced"
        case .light: return "Light"
        case .bold: return "Bold"
        }
    }
}

public enum WFKClockStyle: String, Codable, CaseIterable, Hashable, Sendable {
    case digital
    case analog
    case minimalDigital
    case numeric

    public var title: String {
        switch self {
        case .digital: return "Digital"
        case .analog: return "Analog"
        case .minimalDigital: return "Minimal Digital"
        case .numeric: return "Wordless Numeric"
        }
    }

    public var isAnalog: Bool { self == .analog }
}

public enum WFKClockPosition: String, Codable, CaseIterable, Hashable, Sendable {
    case top
    case center
    case bottom
    case topLeading
    case topTrailing
    case bottomLeading
    case bottomTrailing

    public var title: String {
        switch self {
        case .top: return "Top"
        case .center: return "Center"
        case .bottom: return "Bottom"
        case .topLeading: return "Top Left"
        case .topTrailing: return "Top Right"
        case .bottomLeading: return "Bottom Left"
        case .bottomTrailing: return "Bottom Right"
        }
    }

    public var normalizedPoint: WFKNormalizedPoint {
        switch self {
        case .top: return WFKNormalizedPoint(x: 0.5, y: 0.2)
        case .center: return WFKNormalizedPoint(x: 0.5, y: 0.5)
        case .bottom: return WFKNormalizedPoint(x: 0.5, y: 0.8)
        case .topLeading: return WFKNormalizedPoint(x: 0.28, y: 0.2)
        case .topTrailing: return WFKNormalizedPoint(x: 0.72, y: 0.2)
        case .bottomLeading: return WFKNormalizedPoint(x: 0.28, y: 0.8)
        case .bottomTrailing: return WFKNormalizedPoint(x: 0.72, y: 0.8)
        }
    }
}

/// The complete visual style of a face design. Everything here is drawn by
/// Listenify (editor, preview, Watch Face Mode) and is never written into a
/// `.watchface` package.
public struct WFKFaceStyle: Codable, Hashable, Sendable {
    public var palette: WFKColorPalette
    public var typography: WFKTypographyPreset
    public var clockStyle: WFKClockStyle
    public var clockPosition: WFKClockPosition
    public var showsClock: Bool
    public var artwork: WFKArtworkConfiguration
    public var showsComplications: Bool

    public init(
        palette: WFKColorPalette = .listenifyDefault,
        typography: WFKTypographyPreset = .rounded,
        clockStyle: WFKClockStyle = .digital,
        clockPosition: WFKClockPosition = .top,
        showsClock: Bool = true,
        artwork: WFKArtworkConfiguration = .none,
        showsComplications: Bool = true
    ) {
        self.palette = palette
        self.typography = typography
        self.clockStyle = clockStyle
        self.clockPosition = clockPosition
        self.showsClock = showsClock
        self.artwork = artwork
        self.showsComplications = showsComplications
    }

    private enum CodingKeys: String, CodingKey {
        case palette, typography, clockStyle, clockPosition, showsClock, artwork, showsComplications
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        palette = try c.decodeIfPresent(WFKColorPalette.self, forKey: .palette) ?? .listenifyDefault
        typography = try c.decodeIfPresent(WFKTypographyPreset.self, forKey: .typography) ?? .rounded
        clockStyle = try c.decodeIfPresent(WFKClockStyle.self, forKey: .clockStyle) ?? .digital
        clockPosition = try c.decodeIfPresent(WFKClockPosition.self, forKey: .clockPosition) ?? .top
        showsClock = try c.decodeIfPresent(Bool.self, forKey: .showsClock) ?? true
        artwork = try c.decodeIfPresent(WFKArtworkConfiguration.self, forKey: .artwork) ?? .none
        showsComplications = try c.decodeIfPresent(Bool.self, forKey: .showsComplications) ?? true
    }
}
