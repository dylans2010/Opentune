import Foundation

/// Per-section quotas so one result kind cannot starve the others.
///
/// The assembled sections are engine-ordered; without caps a strong song
/// section would push albums/artists off the first screen. Overflow
/// entries are returned rank-ordered as spillover for pagination.
enum SearchSectionBalancer {
    /// Default cap per section kind inside the first result window.
    static func defaultQuota(for kind: SearchSectionKind) -> Int {
        switch kind {
        case .songs: return 8
        case .artists: return 4
        case .albums: return 4
        case .playlists: return 4
        case .radio: return 2
        case .lyrics: return 4
        case .metadata: return 2
        }
    }

    /// Trims each section to its quota; excess entries are returned
    /// (still rank-ordered) in `spillover`.
    static func balance(_ sections: [SearchSection]) -> (sections: [SearchSection], spillover: [SearchRankedResult]) {
        var balanced: [SearchSection] = []
        balanced.reserveCapacity(sections.count)
        var spill: [SearchRankedResult] = []
        for section in sections {
            let quota = defaultQuota(for: section.kind)
            if section.results.count <= quota {
                balanced.append(section)
                continue
            }
            var trimmed = section
            trimmed.results = Array(section.results.prefix(quota))
            balanced.append(trimmed)
            spill.append(contentsOf: section.results.dropFirst(quota))
        }
        return (balanced, spill)
    }
}
