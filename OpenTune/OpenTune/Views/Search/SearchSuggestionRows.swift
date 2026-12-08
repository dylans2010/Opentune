import OpenTuneCore
import SwiftUI

struct SearchSuggestionRow: View, Equatable {
    let suggestion: SearchSuggestion
    let typed: String
    let session: SearchSession
    let runSearch: (String) -> Void

    nonisolated static func == (lhs: SearchSuggestionRow, rhs: SearchSuggestionRow) -> Bool {
        lhs.suggestion == rhs.suggestion && lhs.typed == rhs.typed
    }

    var body: some View {
        if let entity = suggestion.entity {
            SearchCompactEntityRow(entity: entity, artworkSize: 36, session: session)
                .equatable()
        } else {
            Button {
                Haptics.selection()
                runSearch(suggestion.text)
            } label: {
                HStack(spacing: AppSpacing.sm) {
                    Image(systemName: suggestion.origin == .history ? "clock" : "magnifyingglass")
                        .foregroundStyle(AppTheme.subtle)
                        .frame(width: 36)
                        .accessibilityHidden(true)
                    Text(Self.highlighted(suggestion.text, typed: typed))
                        .foregroundStyle(AppTheme.primaryText)
                        .lineLimit(1)
                    Spacer(minLength: 0)
                    Image(systemName: "arrow.up.left")
                        .font(.caption)
                        .foregroundStyle(AppTheme.tertiaryText)
                        .accessibilityHidden(true)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(suggestion.origin == .history ? "Recent search: \(suggestion.text)" : "Search for \(suggestion.text)")
        }
    }

    private static func highlighted(_ text: String, typed: String) -> AttributedString {
        var attributed = AttributedString(text)
        guard !typed.isEmpty,
              let match = text.range(of: typed, options: [.caseInsensitive, .diacriticInsensitive]),
              let range = Range(match, in: attributed) else {
            return attributed
        }
        attributed.font = .body.weight(.semibold)
        attributed[range].font = .body
        return attributed
    }
}
