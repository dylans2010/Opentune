import SwiftUI
@preconcurrency import WhatsNewKit

enum WhatsNewSymbol {
    case system(String)
    case `internal`(InternalSymbol)

    @MainActor
    var image: Image {
        switch self {
        case let .system(name): return Image(systemName: name)
        case let .internal(symbol): return Image(internalSymbol: symbol)
        }
    }
}

enum WhatsNewPalette {
    static let colors: [Color] = [
        Color(red: 1.00, green: 0.42, blue: 0.21),
        Color(red: 0.98, green: 0.24, blue: 0.47),
        Color(red: 0.66, green: 0.35, blue: 0.97),
        Color(red: 0.23, green: 0.51, blue: 0.98),
        Color(red: 0.07, green: 0.72, blue: 0.83),
        Color(red: 0.13, green: 0.78, blue: 0.45),
        Color(red: 0.98, green: 0.72, blue: 0.10),
        Color(red: 0.94, green: 0.33, blue: 0.87)
    ]

    static func index(for identifier: String) -> Int {
        var hash: UInt64 = 0xcbf2_9ce4_8422_2325
        for byte in identifier.utf8 {
            hash = (hash ^ UInt64(byte)) &* 0x0000_0100_0000_01b3
        }
        return Int(hash % UInt64(colors.count))
    }

    static func featureColor(at position: Int, highlightIndex: Int) -> Color {
        let others = colors.indices.filter { $0 != highlightIndex }
        return colors[others[(highlightIndex + position) % others.count]]
    }
}

struct WhatsNewAnnouncement: Identifiable {
    struct Feature {
        var symbol: WhatsNewSymbol
        var title: String
        var detail: String
        var color: Color?

        init(_ symbol: WhatsNewSymbol, title: String, detail: String, color: Color? = nil) {
            self.symbol = symbol
            self.title = title
            self.detail = detail
            self.color = color
        }

        init(systemImage: String, title: String, detail: String, color: Color? = nil) {
            self.init(.system(systemImage), title: title, detail: detail, color: color)
        }
    }

    let id: String
    var lead: String
    var highlight: String
    var highlightColor: Color?
    var features: [Feature]
    var buttonTitle: String
    var onContinue: (@MainActor () -> Void)?

    init(
        id: String,
        lead: String = String(localized: "What's New in"),
        highlight: String,
        highlightColor: Color? = nil,
        features: [Feature],
        buttonTitle: String = String(localized: "Continue"),
        onContinue: (@MainActor () -> Void)? = nil
    ) {
        self.id = id
        self.lead = lead
        self.highlight = highlight
        self.highlightColor = highlightColor
        self.features = features
        self.buttonTitle = buttonTitle
        self.onContinue = onContinue
    }

    private var paletteIndex: Int { WhatsNewPalette.index(for: id) }

    var resolvedHighlightColor: Color {
        highlightColor ?? WhatsNewPalette.colors[paletteIndex]
    }

    func color(forFeatureAt position: Int) -> Color {
        features[position].color ?? WhatsNewPalette.featureColor(at: position, highlightIndex: paletteIndex)
    }

    var featureColors: [Color] {
        features.indices.map(color(forFeatureAt:))
    }

    @MainActor
    var whatsNew: WhatsNew {
        var title = AttributedString(lead + " ")
        var emphasized = AttributedString(highlight)
        emphasized.foregroundColor = resolvedHighlightColor
        title.append(emphasized)
        let continuation = onContinue
        return WhatsNew(
            title: WhatsNew.Title(text: WhatsNew.Text(title)),
            features: features.indices.map { position in
                let feature = features[position]
                let tint = color(forFeatureAt: position)
                let image = feature.symbol.image
                return WhatsNew.Feature(
                    image: .init { WhatsNewSymbolTile(image: image, tint: tint) },
                    title: WhatsNew.Text(feature.title),
                    subtitle: WhatsNew.Text(feature.detail)
                )
            },
            primaryAction: WhatsNew.PrimaryAction(
                title: WhatsNew.Text(buttonTitle),
                backgroundColor: resolvedHighlightColor,
                foregroundColor: .white,
                hapticFeedback: .notification(.success),
                onDismiss: continuation.map { action in { MainActor.assumeIsolated { action() } } }
            )
        )
    }
}

struct WhatsNewSymbolTile: View {
    let image: Image
    let tint: Color

    var body: some View {
        image
            .symbolRenderingMode(.hierarchical)
            .font(.system(size: 20, weight: .semibold))
            .foregroundStyle(tint)
            .frame(width: 44, height: 44)
            .liquidGlass(in: RoundedRectangle(cornerRadius: 13, style: .continuous), tint: tint.opacity(0.22))
            .accessibilityHidden(true)
    }
}
