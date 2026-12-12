import Foundation

enum LiveActivityAppGroup {
    static let identifier = "group.com.opentune.ios"

    static var defaults: UserDefaults? { UserDefaults(suiteName: identifier) }

    static var containerURL: URL? {
        FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: identifier)
    }

    static var filesURL: URL? {
        guard let base = containerURL else { return nil }
        let dir = base.appendingPathComponent("Widget", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    static func fileURL(named name: String?) -> URL? {
        guard let name, !name.isEmpty, let dir = filesURL else { return nil }
        let url = dir.appendingPathComponent(name)
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }
}

struct LiveActivityRGB: Codable, Equatable, Hashable, Sendable {
    var red: Double
    var green: Double
    var blue: Double

    static let fallback = LiveActivityRGB(red: 1.0, green: 0.353, blue: 0.396)
}

enum LyricsLiveActivityTransition: String, Codable, CaseIterable, Identifiable, Sendable {
    case fade
    case slide
    case none

    var id: String { rawValue }
}

enum LyricsLiveActivityAlignment: String, Codable, CaseIterable, Identifiable, Sendable {
    case leading
    case center
    case trailing

    var id: String { rawValue }
}

struct LyricsLiveActivitySettings: Codable, Equatable, Hashable, Sendable {
    var enabled: Bool
    var showArtwork: Bool
    var showTitle: Bool
    var showArtist: Bool
    var showLyrics: Bool
    var showProgressBar: Bool
    var transition: LyricsLiveActivityTransition
    var alignment: LyricsLiveActivityAlignment
    var textSize: Double
    var useArtworkColor: Bool
    var customColor: LiveActivityRGB?

    init(
        enabled: Bool = true,
        showArtwork: Bool = true,
        showTitle: Bool = true,
        showArtist: Bool = true,
        showLyrics: Bool = true,
        showProgressBar: Bool = true,
        transition: LyricsLiveActivityTransition = .fade,
        alignment: LyricsLiveActivityAlignment = .leading,
        textSize: Double = 1.0,
        useArtworkColor: Bool = true,
        customColor: LiveActivityRGB? = nil
    ) {
        self.enabled = enabled
        self.showArtwork = showArtwork
        self.showTitle = showTitle
        self.showArtist = showArtist
        self.showLyrics = showLyrics
        self.showProgressBar = showProgressBar
        self.transition = transition
        self.alignment = alignment
        self.textSize = textSize
        self.useArtworkColor = useArtworkColor
        self.customColor = customColor
    }

    static let standard = LyricsLiveActivitySettings()

    private enum CodingKeys: String, CodingKey {
        case enabled, showArtwork, showTitle, showArtist, showLyrics, showProgressBar
        case transition, alignment, textSize, useArtworkColor, customColor
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let base = Self.standard
        enabled = try c.decodeIfPresent(Bool.self, forKey: .enabled) ?? base.enabled
        showArtwork = try c.decodeIfPresent(Bool.self, forKey: .showArtwork) ?? base.showArtwork
        showTitle = try c.decodeIfPresent(Bool.self, forKey: .showTitle) ?? base.showTitle
        showArtist = try c.decodeIfPresent(Bool.self, forKey: .showArtist) ?? base.showArtist
        showLyrics = try c.decodeIfPresent(Bool.self, forKey: .showLyrics) ?? base.showLyrics
        showProgressBar = try c.decodeIfPresent(Bool.self, forKey: .showProgressBar) ?? base.showProgressBar
        transition = try c.decodeIfPresent(LyricsLiveActivityTransition.self, forKey: .transition) ?? base.transition
        alignment = try c.decodeIfPresent(LyricsLiveActivityAlignment.self, forKey: .alignment) ?? base.alignment
        textSize = try c.decodeIfPresent(Double.self, forKey: .textSize) ?? base.textSize
        useArtworkColor = try c.decodeIfPresent(Bool.self, forKey: .useArtworkColor) ?? base.useArtworkColor
        customColor = try c.decodeIfPresent(LiveActivityRGB.self, forKey: .customColor)
    }

    static let storageKey = "opentune.lyricsLiveActivity.settings.v1"

    static func load() -> LyricsLiveActivitySettings {
        let decoder = JSONDecoder()
        for store in [LiveActivityAppGroup.defaults, UserDefaults.standard].compactMap({ $0 }) {
            if let data = store.data(forKey: storageKey),
               let settings = try? decoder.decode(LyricsLiveActivitySettings.self, from: data) {
                return settings
            }
        }
        return .standard
    }

    func save() {
        guard let data = try? JSONEncoder().encode(self) else { return }
        LiveActivityAppGroup.defaults?.set(data, forKey: Self.storageKey)
        UserDefaults.standard.set(data, forKey: Self.storageKey)
    }
}

enum LiveActivityArtworkCache {
    static func fileName(for videoId: String) -> String {
        let safe = videoId.replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: ":", with: "_")
        return "live-activity-\(safe).png"
    }
}
