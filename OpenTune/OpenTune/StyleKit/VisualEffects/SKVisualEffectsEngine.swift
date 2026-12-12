import SwiftUI

// MARK: - Visual effects engine
//
// Renders the validated effect pipeline using SwiftUI/CoreImage primitives.
// Imported styles may only reference `SKEffectID`s — there is no arbitrary
// Metal source execution. Layers that aren't SwiftUI-renderable degrade
// gracefully (skipped) and are reported via `unsupportedLayerIDs`.

@MainActor
@Observable
final class SKVisualEffectsEngine {
    static let shared = SKVisualEffectsEngine()

    private(set) var current = SKEffectsStyle()
    private var lastApplied: SKEffectsStyle?

    private init() {}

    func apply(_ style: SKEffectsStyle) {
        guard style != lastApplied else { return }
        lastApplied = style
        current = style
    }

    /// Effect ids the engine can actually render this session.
    var renderableIDs: Set<SKEffectID> { Set(SKEffectID.allCases.filter(\.isSwiftUIRenderable)) }

    /// Active, renderable layers in pipeline order.
    var activeLayers: [SKEffectLayer] {
        current.layers.filter { $0.enabled && $0.effect.isSwiftUIRenderable }
    }

    /// Layers referenced by the style that this engine cannot render.
    var unsupportedLayerIDs: [SKEffectID] {
        current.layers.filter { $0.enabled && !$0.effect.isSwiftUIRenderable }.map(\.effect)
    }

    /// Applies the pipeline to a view — used by previews and opt-in surfaces.
    /// Quality reduction drops expensive layers first.
    // ViewBuilder omitted: imperative pipeline
    func render<Content: View>(content: Content, quality: Double = 1.0) -> some View {
        let capped = min(quality, current.qualityCap)
        var result = AnyView(content)
        for layer in activeLayers {
            guard capped >= layer.quality * 0.7 else { continue }
            result = AnyView(apply(layer: layer, to: result))
        }
        return result
    }

    private func apply(layer: SKEffectLayer, to view: AnyView) -> AnyView {
        let tint = layer.colorHex.map { SKColorParser.color(from: $0) }
        switch layer.effect {
        case .bloom, .glow:
            return AnyView(view.shadow(color: (tint ?? .white).opacity(layer.intensity), radius: 8 + 14 * layer.intensity))
        case .gaussianBlur:
            return AnyView(view.blur(radius: 12 * layer.intensity))
        case .noise, .filmGrain:
            return AnyView(view.overlay(SKGrainOverlay(intensity: layer.intensity * layer.opacity)))
        case .vignette:
            return AnyView(view.overlay(SKVignetteOverlay(intensity: layer.intensity)))
        case .scanlines:
            return AnyView(view.overlay(SKScanlinesOverlay(intensity: layer.intensity)))
        case .gradientAnimation, .aurora:
            return AnyView(view.overlay(SKAuroraOverlay(intensity: layer.intensity, tint: tint)))
        case .lightRays, .spotlight:
            return AnyView(view.overlay(SKSpotlightOverlay(intensity: layer.intensity, tint: tint)))
        case .particles:
            return AnyView(view.overlay(SKParticlesOverlay(intensity: layer.intensity, tint: tint)))
        default:
            return view
        }
    }
}

// MARK: - SwiftUI effect overlays

struct SKGrainOverlay: View {
    let intensity: Double

    var body: some View {
        Canvas { context, size in
            var rng = SKSeededGenerator(seed: 42)
            let count = Int(600 * intensity)
            for _ in 0..<count {
                let x = Double(rng.next()) / Double(UInt64.max) * size.width
                let y = Double(rng.next()) / Double(UInt64.max) * size.height
                let alpha = (Double(rng.next()) / Double(UInt64.max)) * 0.5 * intensity
                context.fill(
                    Path(ellipseIn: CGRect(x: x, y: y, width: 1.2, height: 1.2)),
                    with: .color(.white.opacity(alpha))
                )
            }
        }
        .allowsHitTesting(false)
    }
}

struct SKVignetteOverlay: View {
    let intensity: Double

    var body: some View {
        RadialGradient(
            colors: [.clear, .black.opacity(0.55 * intensity)],
            center: .center, startRadius: 120, endRadius: 420
        )
        .allowsHitTesting(false)
    }
}

struct SKScanlinesOverlay: View {
    let intensity: Double

    var body: some View {
        Canvas { context, size in
            var y: CGFloat = 0
            while y < size.height {
                context.fill(
                    Path(CGRect(x: 0, y: y, width: size.width, height: 1)),
                    with: .color(.black.opacity(0.25 * intensity))
                )
                y += 3
            }
        }
        .allowsHitTesting(false)
    }
}

struct SKAuroraOverlay: View {
    let intensity: Double
    let tint: Color?

    var body: some View {
        TimelineView(.animation) { context in
            let t = context.date.timeIntervalSinceReferenceDate
            AngularGradient(
                colors: [
                    (tint ?? .teal).opacity(0.25 * intensity),
                    .purple.opacity(0.2 * intensity),
                    (tint ?? .teal).opacity(0.25 * intensity)
                ],
                center: .center,
                angle: .degrees((t * 12).truncatingRemainder(dividingBy: 360))
            )
            .blur(radius: 40)
        }
        .allowsHitTesting(false)
    }
}

struct SKSpotlightOverlay: View {
    let intensity: Double
    let tint: Color?

    var body: some View {
        RadialGradient(
            colors: [
                (tint ?? .white).opacity(0.28 * intensity),
                .clear
            ],
            center: .top, startRadius: 10, endRadius: 380
        )
        .blendMode(.screen)
        .allowsHitTesting(false)
    }
}

struct SKParticlesOverlay: View {
    let intensity: Double
    let tint: Color?

    var body: some View {
        TimelineView(.animation) { context in
            Canvas { ctx, size in
                let t = context.date.timeIntervalSinceReferenceDate
                let count = Int(40 * intensity)
                for i in 0..<count {
                    let seed = Double(i * 97 &+ 13)
                    let x = (seed.truncatingRemainder(dividingBy: 1.0) + Double(i) * 0.137)
                        .truncatingRemainder(dividingBy: 1.0) * size.width
                    let speed = 18 + Double(i % 7) * 8
                    let y = (size.height + 40 - (t * speed + seed * 100)
                        .truncatingRemainder(dividingBy: size.height + 40))
                    let radius = 1.2 + Double(i % 3)
                    ctx.fill(
                        Path(ellipseIn: CGRect(x: x, y: y, width: radius * 2, height: radius * 2)),
                        with: .color((tint ?? .white).opacity(0.5 * intensity))
                    )
                }
            }
        }
        .allowsHitTesting(false)
    }
}

/// Deterministic PRNG for stable grain across frames.
struct SKSeededGenerator: RandomNumberGenerator {
    private var state: UInt64
    init(seed: UInt64) { state = seed == 0 ? 0x9E3779B9 : seed }
    mutating func next() -> UInt64 {
        state &+= 0x9E3779B97F4A7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58476D1CE4E5B9
        z = (z ^ (z >> 27)) &* 0x94D049BB133111EB
        return z ^ (z >> 31)
    }
}
