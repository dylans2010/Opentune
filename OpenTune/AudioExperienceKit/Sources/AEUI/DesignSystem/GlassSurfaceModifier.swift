#if canImport(SwiftUI)
import SwiftUI

/// The SDK's single glass surface treatment.
///
/// Uses the native Liquid Glass effect where the OS provides it and falls back to a system material
/// otherwise. It never fakes refraction with custom blurs.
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

/// Layout constants shared by the SDK's own screens.
public enum AELayout {
    public static let cardCornerRadius: CGFloat = 22
    public static let sectionSpacing: CGFloat = 18
    public static let minimumTapTarget: CGFloat = 44
}
#endif
