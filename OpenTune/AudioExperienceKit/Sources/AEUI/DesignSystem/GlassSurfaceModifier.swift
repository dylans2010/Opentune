#if canImport(SwiftUI)
import SwiftUI

public struct AEGlassSurfaceModifier: ViewModifier {
    public var cornerRadius: CGFloat
    public var tint: Color?

    public init(cornerRadius: CGFloat = 22, tint: Color? = nil) {
        self.cornerRadius = cornerRadius
        self.tint = tint
    }

    public func body(content: Content) -> some View {
        content
            .background {
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .fill(.ultraThinMaterial)
                    .overlay {
                        RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                            .strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.5)
                    }
                    .overlay {
                        if let tint {
                            RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                                .fill(tint.opacity(0.10))
                        }
                    }
            }
    }
}

public extension View {
    func aeGlassSurface(cornerRadius: CGFloat = 22, tint: Color? = nil) -> some View {
        modifier(AEGlassSurfaceModifier(cornerRadius: cornerRadius, tint: tint))
    }
}

public enum AELayout {
    public static let cardCornerRadius: CGFloat = 22
    public static let sectionSpacing: CGFloat = 18
    public static let minimumTapTarget: CGFloat = 44
}
#endif
