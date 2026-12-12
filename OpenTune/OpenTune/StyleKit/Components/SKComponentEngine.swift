import SwiftUI

// MARK: - Component engine
//
// Semantic tokens for reusable surfaces. StyleKit views and opt-in app views
// read these via `current` / the `SKComponentTokens` environment; applying a
// style also writes the card style back to AppearanceStore so existing cards
// stay consistent.

@MainActor
@Observable
final class SKComponentEngine {
    static let shared = SKComponentEngine()

    private(set) var current = SKComponentStyle()
    private var lastApplied: SKComponentStyle?

    private init() {}

    func apply(_ style: SKComponentStyle) {
        guard style != lastApplied else { return }
        lastApplied = style
        current = style

        // Bridge card style + artwork corners into the shared appearance store.
        let appearance = AppearanceStore.shared
        if let card = AppearanceStore.CardStyle(rawValue: style.cardStyle), card != appearance.cardStyle {
            appearance.setCardStyle(card)
        }
        if let toggleHex = style.toggleTintHex,
           SKColorParser.rgbComponents(from: toggleHex) != nil {
            // Toggle tint maps onto the accent — keep it consistent app-wide.
            AccentStore.shared.selectCustomColor(SKColorParser.color(from: toggleHex))
        }
    }

    var cardCornerRadius: CGFloat { 16 * current.cardCornerRadius }
    var buttonCornerRadius: CGFloat { 10 * current.buttonCornerRadius }
    var artworkRadius: CGFloat { 10 * current.artworkCornerRadius }
    var sliderThickness: CGFloat { 4 * current.sliderThickness }
    var separatorsVisible: Bool { current.separatorVisible }

    var cardBackground: AnyShapeStyle {
        switch current.cardStyle {
        case "solid": return AnyShapeStyle(AppTheme.elevatedSurface)
        case "minimal": return AnyShapeStyle(Color.clear)
        default: return AnyShapeStyle(AppTheme.card)
        }
    }
}

// MARK: - Environment tokens

private struct SKComponentsKey: EnvironmentKey {
    static let defaultValue = SKComponentStyle()
}

extension EnvironmentValues {
    var skComponents: SKComponentStyle {
        get { self[SKComponentsKey.self] }
        set { self[SKComponentsKey.self] = newValue }
    }
}
