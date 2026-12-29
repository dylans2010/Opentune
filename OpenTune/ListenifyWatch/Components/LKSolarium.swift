import SwiftUI

/// LKSolarium is the watch app's Liquid Glass layer. Apply `.lkSolarium(tint:)`
/// once at the root and `.lkLiquidGlass(_:tint:interactive:)` on surfaces to
/// give the whole watchOS app one continuous glass appearance.
enum LKSolarium {
    static let deepGlass = Color(red: 0.025, green: 0.028, blue: 0.050)
    static let defaultTint = Color(red: 0.44, green: 0.32, blue: 0.86)
    static let coolAccent = Color(red: 0.18, green: 0.72, blue: 0.88)
    static let warmAccent = Color(red: 0.92, green: 0.40, blue: 0.62)

    static func resolvedTint(_ tint: Color?) -> Color {
        tint ?? defaultTint
    }
}

/// Full-screen Liquid Glass backdrop: deep base colour with slow, soft colour
/// fields that show through every glass surface in the app.
struct LKSolariumBackdrop: View {
    var tint: Color = LKSolarium.defaultTint
    var intensity: Double = 1.0

    var body: some View {
        ZStack {
            LKSolarium.deepGlass
            LinearGradient(
                colors: [
                    Color(red: 0.08, green: 0.09, blue: 0.19),
                    LKSolarium.deepGlass,
                    Color(red: 0.03, green: 0.05, blue: 0.11),
                ],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
            Circle()
                .fill(tint.opacity(0.58 * intensity))
                .frame(width: 300, height: 300)
                .blur(radius: 74)
                .offset(x: -96, y: -128)
            Circle()
                .fill(LKSolarium.coolAccent.opacity(0.30 * intensity))
                .frame(width: 250, height: 250)
                .blur(radius: 68)
                .offset(x: 112, y: -24)
            Circle()
                .fill(LKSolarium.warmAccent.opacity(0.26 * intensity))
                .frame(width: 280, height: 280)
                .blur(radius: 78)
                .offset(x: -44, y: 152)
            RadialGradient(
                colors: [Color.white.opacity(0.10), .clear],
                center: .topLeading,
                startRadius: 2,
                endRadius: 250
            )
            LinearGradient(
                colors: [.clear, .black.opacity(0.34)],
                startPoint: .center,
                endPoint: .bottom
            )
        }
        .ignoresSafeArea()
        .compositingGroup()
    }
}

/// Thin specular sheen over the whole app. It never receives touches.
struct LKSolariumSheen: View {
    var body: some View {
        ZStack {
            LinearGradient(
                colors: [
                    Color.white.opacity(0.10),
                    Color.white.opacity(0.015),
                    .clear,
                    Color.white.opacity(0.04),
                ],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
            RadialGradient(
                colors: [Color.white.opacity(0.12), .clear],
                center: .topTrailing,
                startRadius: 4,
                endRadius: 230
            )
        }
        .blendMode(.screen)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// Applies the Liquid Glass backdrop and sheen to the full watch app.
struct LKSolariumRootModifier: ViewModifier {
    var tint: Color = LKSolarium.defaultTint

    func body(content: Content) -> some View {
        content
            .background {
                LKSolariumBackdrop(tint: tint)
            }
            .overlay {
                LKSolariumSheen()
                    .ignoresSafeArea()
            }
            .environment(\.colorScheme, .dark)
            .preferredColorScheme(.dark)
    }
}

/// A reusable Liquid Glass surface for cards, capsules, panels and controls.
struct LKSolariumGlassModifier<S: Shape>: ViewModifier {
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var contrast
    let shape: S
    var tint: Color?
    var interactive: Bool

    func body(content: Content) -> some View {
        if reduceTransparency {
            content
                .background(Color(red: 0.08, green: 0.085, blue: 0.13), in: shape)
                .background(tint?.opacity(0.4) ?? .clear, in: shape)
                .overlay(shape.stroke(Color.white.opacity(contrast == .increased ? 0.55 : 0.18), lineWidth: 0.8))
        } else if #available(watchOS 26.0, *) {
            content
                .glassEffect(resolvedGlass, in: shape)
                .overlay {
                    shape.stroke(
                        LinearGradient(
                            colors: [.white.opacity(0.42), .white.opacity(0.08), .clear],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        ),
                        lineWidth: 0.7
                    )
                }
        } else {
            content
                .background(Color(red: 0.07, green: 0.075, blue: 0.12).opacity(0.86), in: shape)
                .background(tint?.opacity(0.38) ?? .clear, in: shape)
                .overlay {
                    shape.stroke(
                        LinearGradient(
                            colors: [.white.opacity(0.40), .white.opacity(0.06), .clear],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        ),
                        lineWidth: 0.7
                    )
                }
        }
    }

    @available(watchOS 26.0, *)
    private var resolvedGlass: Glass {
        var glass = Glass.regular
        if let tint {
            glass = glass.tint(tint)
        }
        if interactive {
            glass = glass.interactive()
        }
        return glass
    }
}

extension View {
    /// Applies the full-app Liquid Glass backdrop and sheen.
    func lkSolarium(tint: Color = LKSolarium.defaultTint) -> some View {
        modifier(LKSolariumRootModifier(tint: tint))
    }

    /// Wraps this view in a Liquid Glass surface.
    func lkLiquidGlass<S: Shape>(
        _ shape: S,
        tint: Color? = nil,
        interactive: Bool = false
    ) -> some View {
        modifier(LKSolariumGlassModifier(shape: shape, tint: tint, interactive: interactive))
    }

    /// Liquid Glass capsule shortcut for pills, titles and controls.
    func lkLiquidGlassCapsule(tint: Color? = nil, interactive: Bool = false) -> some View {
        lkLiquidGlass(Capsule(), tint: tint, interactive: interactive)
    }
}
