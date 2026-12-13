import Foundation

/// Compilation vs studio-album identity.
///
/// Compilations ("Various Artists", "VA", OSTs, DJ mixes) share titles
/// with studio albums; this detects the compilation pattern from the
/// entity's credit fields so dedup and ranking keep them distinct.
enum SearchCompilationFlag {
    static let compilationOwners: Set<String> = [
        "various artists", "various", "va", "original soundtrack", "soundtrack", "ost",
    ]

    /// Whether the entity looks like a compilation/VA release.
    static func isCompilation(_ entity: SearchEntity) -> Bool {
        guard entity.kind == .album || entity.kind == .playlist else { return false }
        let owner = SearchText.normalizedKey(entity.artistName)
        if compilationOwners.contains(owner) { return true }
        let subtitle = SearchText.normalizedKey(entity.subtitle)
        return !subtitle.isEmpty && compilationOwners.contains { subtitle.contains($0) }
    }

    /// Whether two album entities may represent the same release — a
    /// compilation never collapses into a studio album of the same name.
    static func sameRelease(_ a: SearchEntity, _ b: SearchEntity) -> Bool {
        isCompilation(a) == isCompilation(b)
    }
}
