import Foundation

/// WidgetKit complication families used on Apple Watch faces. The raw values
/// match Apple's family names so diagnostics stay readable.
public enum WFKComplicationFamily: String, Codable, CaseIterable, Hashable, Sendable {
    case circular = "accessoryCircular"
    case rectangular = "accessoryRectangular"
    case inline = "accessoryInline"
    case corner = "accessoryCorner"

    public var title: String {
        switch self {
        case .circular: return "Circular"
        case .rectangular: return "Rectangular"
        case .inline: return "Inline"
        case .corner: return "Corner"
        }
    }

    public var symbol: String {
        switch self {
        case .circular: return "circle"
        case .rectangular: return "rectangle"
        case .inline: return "text.alignleft"
        case .corner: return "square.toprighthalf.filled"
        }
    }
}

/// A complication position on a Listenify face design. These positions belong
/// to the in-app design and the editor; Apple's Watch app decides the real
/// positions when a user places a Listenify complication on a system face.
public enum WFKComplicationSlot: String, Codable, CaseIterable, Hashable, Sendable, Identifiable {
    case topLeft
    case topRight
    case center
    case bottom
    case bottomLeft
    case bottomRight
    case inline
    case corner

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .topLeft: return "Top Left"
        case .topRight: return "Top Right"
        case .center: return "Center"
        case .bottom: return "Bottom"
        case .bottomLeft: return "Bottom Left"
        case .bottomRight: return "Bottom Right"
        case .inline: return "Inline"
        case .corner: return "Corner"
        }
    }

    /// Each slot accepts exactly one WidgetKit family. The editor validates
    /// this before an assignment is allowed.
    public var family: WFKComplicationFamily {
        switch self {
        case .topLeft, .topRight, .bottomLeft, .bottomRight:
            return .circular
        case .center, .bottom:
            return .rectangular
        case .inline:
            return .inline
        case .corner:
            return .corner
        }
    }

    public var supportedFamilies: [WFKComplicationFamily] { [family] }

    /// Order used when a template lists its slots.
    public var displayOrder: Int {
        switch self {
        case .topLeft: return 0
        case .topRight: return 1
        case .center: return 2
        case .bottomLeft: return 3
        case .bottom: return 4
        case .bottomRight: return 5
        case .inline: return 6
        case .corner: return 7
        }
    }
}

/// A complication assigned to one slot.
public struct WFKComplicationAssignment: Codable, Hashable, Sendable, Identifiable {
    public var slot: WFKComplicationSlot
    public var kind: WFKComplicationKind

    public init(slot: WFKComplicationSlot, kind: WFKComplicationKind) {
        self.slot = slot
        self.kind = kind
    }

    public var id: String { slot.rawValue }
}

extension Array where Element == WFKComplicationAssignment {
    public func assignment(for slot: WFKComplicationSlot) -> WFKComplicationAssignment? {
        first { $0.slot == slot }
    }

    /// Replaces the assignment for the slot, or removes it when `kind` is nil.
    public func setting(_ kind: WFKComplicationKind?, for slot: WFKComplicationSlot) -> [WFKComplicationAssignment] {
        var copy = filter { $0.slot != slot }
        if let kind {
            copy.append(WFKComplicationAssignment(slot: slot, kind: kind))
        }
        return copy.sorted { $0.slot.displayOrder < $1.slot.displayOrder }
    }
}
