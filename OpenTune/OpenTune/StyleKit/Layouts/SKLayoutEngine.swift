import Foundation

// MARK: - Layout engine
//
// Bridges layout preferences to the stores the interface already reads
// (AppearanceStore density, tab-label key, library grid key) and keeps
// Home-section ordering/visibility for HomeView to consult.

@MainActor
@Observable
final class SKLayoutEngine {
    static let shared = SKLayoutEngine()

    private(set) var current = SKLayoutStyle()
    private var lastApplied: SKLayoutStyle?

    private init() {}

    func apply(_ style: SKLayoutStyle) {
        guard style != lastApplied else { return }
        lastApplied = style
        current = style

        let appearance = AppearanceStore.shared
        let d = UserDefaults.standard

        // Tab labels + mini player → existing keys.
        d.set(style.showTabLabels, forKey: AppearanceStore.showTabLabelsKey)
        if style.compactMiniPlayer != appearance.compactMiniPlayer {
            appearance.setCompactMiniPlayer(style.compactMiniPlayer)
        }

        // Density → closest AppearanceStore UIDensity.
        let density: AppearanceStore.UIDensity =
            style.densityScale < 0.95 ? .compact : style.densityScale > 1.05 ? .spacious : .standard
        if density != appearance.uiDensity {
            appearance.setUIDensity(density)
        }

        // Library list/grid → existing key.
        d.set(style.libraryPresentation == .grid, forKey: "library.layoutGrid")
    }

    func isHomeSectionVisible(_ section: SKHomeSection) -> Bool {
        !current.hiddenHomeSections.contains(section)
    }

    /// Ordered visible sections — HomeView renders in this order.
    var orderedHomeSections: [SKHomeSection] {
        let order = current.homeSectionOrder
        let missing = SKHomeSection.allCases.filter { !order.contains($0) }
        return (order + missing).filter { !current.hiddenHomeSections.contains($0) }
    }

    var rowHeightScale: Double { current.libraryRowHeight }
    var artworkSizeScale: Double { current.libraryArtworkSize }
    var showLibraryArtwork: Bool { current.libraryArtworkVisible }
    var showMetadata: Bool { current.showMetadata }
    var gridColumnCount: Int { max(1, current.gridColumns) }
}
