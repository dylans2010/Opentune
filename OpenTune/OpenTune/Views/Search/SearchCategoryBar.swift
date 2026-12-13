import SwiftUI

extension SearchCategory {
    var title: String {
        switch self {
        case .all: return "All"
        case .songs: return "Songs"
        case .artists: return "Artists"
        case .albums: return "Albums"
        case .playlists: return "Playlists"
        case .radio: return "Radio"
        case .lyrics: return "Lyrics"
        }
    }
}

extension SearchSectionKind {
    var title: String {
        switch self {
        case .metadata: return String(localized: "Music Metadata")
        default: return category?.title ?? String(localized: "Music Metadata")
        }
    }

    var category: SearchCategory? {
        switch self {
        case .songs: return .songs
        case .artists: return .artists
        case .albums: return .albums
        case .playlists: return .playlists
        case .radio: return .radio
        case .lyrics: return .lyrics
        case .metadata: return nil
        }
    }
}

struct SearchCategoryBar: View, Equatable {
    let categories: [SearchCategory]
    let selected: SearchCategory
    let onSelect: (SearchCategory) -> Void

    nonisolated static func == (lhs: SearchCategoryBar, rhs: SearchCategoryBar) -> Bool {
        lhs.categories == rhs.categories && lhs.selected == rhs.selected
    }

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: AppSpacing.xs) {
                ForEach(categories) { category in
                    FilterChip(title: category.title, isSelected: selected == category) {
                        onSelect(category)
                    }
                    .frame(minHeight: 44)
                    .accessibilityIdentifier("search-scope-\(category.title.lowercased())")
                }
            }
            .padding(.horizontal)
            .padding(.vertical, AppSpacing.xs)
        }
    }
}

struct SearchListChrome: ViewModifier {
    @Binding var isScrolledAway: Bool

    func body(content: Content) -> some View {
        content
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
            .scrollDismissesKeyboard(.immediately)
            .bottomScrollClearance()
            .onScrollGeometryChange(for: Int.self) { geometry in
                let distance = geometry.contentOffset.y + geometry.contentInsets.top
                return distance <= 8 ? 0 : (distance >= 36 ? 2 : 1)
            } action: { _, zone in
                guard zone != 1, isScrolledAway != (zone == 2) else { return }
                withAnimation(.easeOut(duration: 0.2)) { isScrolledAway = zone == 2 }
            }
    }
}

extension View {
    func searchListChrome(isScrolledAway: Binding<Bool>) -> some View {
        modifier(SearchListChrome(isScrolledAway: isScrolledAway))
    }
}
