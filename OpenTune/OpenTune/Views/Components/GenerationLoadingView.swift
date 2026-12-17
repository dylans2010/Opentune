import MetalKit
import OpenTuneCore
import SwiftUI
import UIKit

/// Full-bleed Metal backdrop for playlist generation: a swirled fbm aurora
/// orb with orbit rings, progress shockwaves and a twinkling starfield. Its
/// energy follows the real pipeline progress.
struct MetalGenerationOrbView: UIViewRepresentable {
    var progress: Double
    var accent: Color
    var reduceMotion: Bool

    func makeUIView(context: Context) -> MTKView {
        let view = MTKView()
        view.device = MTLCreateSystemDefaultDevice()
        view.delegate = context.coordinator
        view.colorPixelFormat = .bgra8Unorm
        view.framebufferOnly = true
        view.preferredFramesPerSecond = 60
        view.isOpaque = false
        view.backgroundColor = .clear
        view.layer.isOpaque = false
        if reduceMotion {
            view.isPaused = true
            view.enableSetNeedsDisplay = true
        }
        return view
    }

    func updateUIView(_ view: MTKView, context: Context) {
        context.coordinator.progress = progress
        context.coordinator.accent = UIColor(accent).resolvedRGB()
        context.coordinator.reduceMotion = reduceMotion
        if reduceMotion { view.setNeedsDisplay() }
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    final class Coordinator: NSObject, MTKViewDelegate {
        var progress: Double = 0
        var accent: SIMD3<Float> = SIMD3(0.9, 0.3, 0.4)
        var reduceMotion = false
        private var pipeline: MTLRenderPipelineState?
        private var startTime: CFTimeInterval = 0

        override init() {
            super.init()
            startTime = CACurrentMediaTime()
            buildPipeline()
        }

        private func buildPipeline() {
            guard let device = MTLCreateSystemDefaultDevice(),
                  let library = try? device.makeLibrary(source: MetalGenerationOrbView.shaderSource, options: nil) else { return }
            let descriptor = MTLRenderPipelineDescriptor()
            descriptor.vertexFunction = library.makeFunction(name: "generationVertex")
            descriptor.fragmentFunction = library.makeFunction(name: "generationFragment")
            descriptor.colorAttachments[0].pixelFormat = .bgra8Unorm
            pipeline = try? device.makeRenderPipelineState(descriptor: descriptor)
        }

        func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {}

        func draw(in view: MTKView) {
            guard let pipeline,
                  let drawable = view.currentDrawable,
                  let pass = view.currentRenderPassDescriptor,
                  let queue = view.device?.makeCommandQueue(),
                  let buffer = queue.makeCommandBuffer(),
                  let encoder = buffer.makeRenderCommandEncoder(descriptor: pass) else { return }

            var uniforms = GenerationUniforms(
                resolution: SIMD2<Float>(Float(view.drawableSize.width), Float(view.drawableSize.height)),
                time: Float(CACurrentMediaTime() - startTime),
                progress: Float(min(1, max(0, progress))),
                accent: accent
            )
            encoder.setRenderPipelineState(pipeline)
            encoder.setFragmentBytes(&uniforms, length: MemoryLayout<GenerationUniforms>.stride, index: 0)
            encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
            encoder.endEncoding()
            buffer.present(drawable)
            buffer.commit()
        }
    }

    private struct GenerationUniforms {
        var resolution: SIMD2<Float>
        var time: Float
        var progress: Float
        var accent: SIMD3<Float>
    }

    private nonisolated static let shaderSource = """
    #include <metal_stdlib>
    using namespace metal;

    struct Uniforms {
        float2 resolution;
        float time;
        float progress;
        float3 accent;
    };

    vertex float4 generationVertex(uint vid [[vertex_id]]) {
        float2 pos = float2((vid << 1) & 2, vid & 2) * 2.0 - 1.0;
        return float4(pos, 0.0, 1.0);
    }

    static float hash(float2 p) {
        return fract(sin(dot(p, float2(127.1, 311.7))) * 43758.5453123);
    }

    static float noise(float2 p) {
        float2 i = floor(p);
        float2 f = fract(p);
        f = f * f * (3.0 - 2.0 * f);
        float a = hash(i);
        float b = hash(i + float2(1.0, 0.0));
        float c = hash(i + float2(0.0, 1.0));
        float d = hash(i + float2(1.0, 1.0));
        return mix(mix(a, b, f.x), mix(c, d, f.x), f.y);
    }

    static float fbm(float2 p) {
        float v = 0.0;
        float amp = 0.5;
        for (int i = 0; i < 6; i++) {
            v += amp * noise(p);
            p = p * 2.03 + float2(11.3, 7.7);
            amp *= 0.5;
        }
        return v;
    }

    fragment float4 generationFragment(float4 position [[position]], constant Uniforms &u [[buffer(0)]]) {
        float2 uv = (position.xy * 2.0 - u.resolution) / min(u.resolution.x, u.resolution.y);
        float t = u.time * (0.3 + u.progress * 0.65);

        // Slow domain swirl so the whole field rotates gently.
        float ang = t * 0.10;
        float2x2 rot = float2x2(cos(ang), -sin(ang), sin(ang), cos(ang));
        float2 suv = rot * uv;

        float energy = 0.6 + u.progress * 0.9;
        float2 p = suv * 2.15;
        float2 warp = float2(fbm(p + float2(t * 0.35, 0.0)), fbm(p * 1.25 - float2(0.0, t * 0.3) + 4.7));
        float n = fbm(p + warp * (1.15 + u.progress * 0.9) + float2(t * 0.2, -t * 0.14));

        float d = length(suv);
        float radius = 0.56 + 0.12 * sin(t * 1.15) + (n - 0.5) * 0.28;
        float orb = smoothstep(radius, radius - 0.36, d);
        float core = smoothstep(radius * 0.42, 0.0, d);

        float3 deep = float3(0.028, 0.032, 0.065);
        float3 hot = u.accent;
        float3 warm = float3(1.0, 0.58, 0.30);
        float3 cool = float3(0.22, 0.42, 0.95);

        float body = orb * (0.5 + 0.6 * n) * energy;
        float3 col = deep;
        col = mix(col, hot * (0.4 + 1.0 * n), body * 0.9);
        col = mix(col, warm * core * 0.55, core * 0.42);
        col = mix(col, cool * smoothstep(0.95, 0.15, d) * 0.28, 0.55);

        // Two thin orbit rings with noise-broken edges.
        float ringR = 0.80 + 0.05 * sin(t * 0.8);
        float ringNoise = fbm(float2(d * 9.0 - t * 0.6, t * 0.4));
        float ring = smoothstep(0.030, 0.0, abs(d - ringR)) * (0.30 + 0.45 * ringNoise);
        col += hot * ring * 0.55;
        float ring2 = smoothstep(0.020, 0.0, abs(d - (ringR + 0.09))) * 0.18 * (0.5 + 0.5 * sin(t * 1.7));
        col += mix(hot, warm, 0.4) * ring2;

        // Progress shockwaves: three rings expanding outward as the pipeline advances.
        for (int i = 0; i < 3; i++) {
            float ph = fract(u.progress * 1.7 + float(i) / 3.0);
            float wr = ph * 1.45;
            float w = smoothstep(0.05, 0.0, abs(d - wr)) * (1.0 - ph);
            col += mix(hot, warm, ph) * w * 0.38;
        }

        // Twinkling starfield.
        float2 cell = floor(suv * 22.0);
        float h = hash(cell);
        float tw = 0.5 + 0.5 * sin(u.time * (1.5 + h * 3.0) + h * 40.0);
        float star = step(0.994, h) * tw * smoothstep(1.35, 0.3, d);
        col += float3(1.0) * star * 0.8;

        // Drifting dust.
        float dust = fbm(suv * 3.4 + float2(t * 0.45, -t * 0.35)) * smoothstep(1.15, 0.12, d);
        col += u.accent * dust * 0.13 * energy;

        // A soft counter-glow beneath the orb.
        float under = smoothstep(0.9, 0.0, abs(suv.y + 0.85)) * smoothstep(0.7, 0.1, abs(suv.x)) * (0.4 + 0.3 * n);
        col += warm * under * 0.10 * energy;

        float vig = smoothstep(1.5, 0.18, d);
        col *= vig;
        col += (hash(position.xy + u.time) - 0.5) * 0.015;
        return float4(col, 1.0);
    }
    """
}

private extension UIColor {
    func resolvedRGB() -> SIMD3<Float> {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        getRed(&r, green: &g, blue: &b, alpha: &a)
        return SIMD3(Float(r), Float(g), Float(b))
    }
}

/// The generation loading experience: a Metal aurora backdrop, the real
/// candidate covers orbiting in an arc as the engine reports them, a live
/// stage readout with animated dots, and a determinate progress bar.
struct GenerationLoadingView: View {
    let songs: [Song]
    let stage: String
    let progress: Double
    var accent: Color = AppTheme.accent
    var onCancel: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var visibleSongs: [Song] { Array(songs.suffix(8)) }

    var body: some View {
        VStack(spacing: 0) {
            ZStack {
                MetalGenerationOrbView(progress: progress, accent: accent, reduceMotion: reduceMotion)

                orbitGuides
                    .allowsHitTesting(false)

                coverOrbit
                    .allowsHitTesting(false)

                VStack {
                    Spacer()
                    footer
                }
            }
            .frame(height: 300)
            .clipShape(RoundedRectangle(cornerRadius: AppRadius.lg, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: AppRadius.lg, style: .continuous)
                    .strokeBorder(
                        LinearGradient(
                            colors: [Color.white.opacity(0.22), Color.white.opacity(0.05)],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        ),
                        lineWidth: 0.75
                    )
                    .allowsHitTesting(false)
            )
            .shadow(color: .black.opacity(0.35), radius: 18, y: 8)
        }
        .padding(AppSpacing.md)
        .background(Color.white.opacity(0.05), in: RoundedRectangle(cornerRadius: AppRadius.lg, style: .continuous))
    }

    // MARK: - Orbit layer

    /// Covers ride an elliptical arc; centre covers sit forward and larger.
    private var coverOrbit: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30.0, paused: reduceMotion)) { timeline in
            let t = timeline.date.timeIntervalSinceReferenceDate
            let count = max(visibleSongs.count, 1)
            ZStack {
                ForEach(Array(visibleSongs.enumerated()), id: \.element.videoId) { index, song in
                    let frac = count == 1 ? 0.5 : CGFloat(index) / CGFloat(count - 1)
                    let spread = 1.85
                    let a = (Double(frac) * 2 - 1) * (spread / 2)
                    let bob = reduceMotion ? 0 : sin(t * 1.4 + Double(index) * 0.9) * 4
                    let tilt = a * 34
                    let depth = abs(a) / (spread / 2)
                    let scale = 1.0 - depth * 0.28
                    let x = sin(a) * 148
                    let y = 96 - cos(a) * 62 + bob

                    Artwork(url: song.thumbnailUrl, size: 72)
                        .frame(width: 58, height: 58)
                        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .strokeBorder(Color.white.opacity(0.55 - depth * 0.25), lineWidth: 1)
                        )
                        .shadow(color: .black.opacity(0.45 - depth * 0.15), radius: 10 - depth * 4, y: 5)
                        .scaleEffect(scale)
                        .blur(radius: depth * 1.2)
                        .opacity(1.0 - depth * 0.25)
                        .rotation3DEffect(.degrees(tilt), axis: (x: 0, y: 1, z: 0), perspective: 0.5)
                        .offset(x: x, y: y)
                        .zIndex(10 - Double(depth))
                        .transition(.asymmetric(
                            insertion: .scale(scale: 0.3).combined(with: .offset(y: 40)).combined(with: .opacity),
                            removal: .scale(scale: 0.6).combined(with: .opacity)
                        ))
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .animation(.spring(duration: 0.55, bounce: 0.4), value: visibleSongs.map(\.videoId))
        }
    }

    /// A slowly rotating dashed ring plus two counter-rotating hairlines.
    private var orbitGuides: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30.0, paused: reduceMotion)) { timeline in
            let t = timeline.date.timeIntervalSinceReferenceDate
            ZStack {
                Circle()
                    .stroke(
                        AngularGradient(
                            colors: [
                                accent.opacity(0.0),
                                accent.opacity(0.55),
                                Color.white.opacity(0.25),
                                accent.opacity(0.0),
                            ],
                            center: .center
                        ),
                        style: StrokeStyle(lineWidth: 1.5, lineCap: .round)
                    )
                    .frame(width: 210, height: 210)
                    .rotationEffect(.degrees(reduceMotion ? 0 : t * 24))
                    .mask {
                        Circle()
                            .trim(from: 0.08, to: 0.42)
                            .stroke(style: StrokeStyle(lineWidth: 1.5, lineCap: .round))
                            .frame(width: 210, height: 210)
                    }

                Circle()
                    .strokeBorder(style: StrokeStyle(lineWidth: 0.75, dash: [3, 9]))
                    .foregroundStyle(Color.white.opacity(0.14))
                    .frame(width: 268, height: 268)
                    .rotationEffect(.degrees(reduceMotion ? 0 : -t * 12))
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .offset(y: 52)
        }
    }

    // MARK: - Footer

    private var footer: some View {
        VStack(spacing: 10) {
            HStack(spacing: 8) {
                stageDots
                Text(stage.isEmpty ? String(localized: "Composing your playlist…") : stage)
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(Color.white.opacity(0.9))
                    .contentTransition(.opacity)
                    .animation(.easeInOut(duration: 0.25), value: stage)
            }

            progressBar

            HStack {
                Text(visibleSongs.isEmpty
                     ? String(localized: "Finding the best tracks…")
                     : String(localized: "\(visibleSongs.count) track(s) lined up"))
                    .font(.caption)
                    .foregroundStyle(Color.white.opacity(0.6))
                Spacer()
                Text("\(Int((min(1, max(0, progress))) * 100))%")
                    .font(.caption.weight(.semibold).monospacedDigit())
                    .foregroundStyle(accent)
                Button("Cancel", action: onCancel)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.white)
                    .buttonStyle(.plain)
                    .accessibilityLabel("Cancel generation")
            }
        }
        .padding(.horizontal, AppSpacing.md)
        .padding(.vertical, AppSpacing.sm + 2)
        .frame(maxWidth: .infinity)
        .background(
            LinearGradient(
                colors: [Color.black.opacity(0), Color.black.opacity(0.55)],
                startPoint: .top,
                endPoint: .bottom
            )
        )
    }

    private var progressBar: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule()
                    .fill(Color.white.opacity(0.12))
                Capsule()
                    .fill(
                        LinearGradient(
                            colors: [accent.opacity(0.65), accent],
                            startPoint: .leading,
                            endPoint: .trailing
                        )
                    )
                    .frame(width: max(6, geo.size.width * min(1, max(0, progress))))
                    .shadow(color: accent.opacity(0.6), radius: 6)
            }
        }
        .frame(height: 6)
        .accessibilityElement()
        .accessibilityLabel("Generation progress")
        .accessibilityValue("\(Int(min(1, max(0, progress)) * 100)) percent")
    }

    private var stageDots: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 20.0, paused: reduceMotion)) { timeline in
            let t = timeline.date.timeIntervalSinceReferenceDate
            HStack(spacing: 4) {
                ForEach(0..<3, id: \.self) { i in
                    Circle()
                        .fill(accent)
                        .frame(width: 5, height: 5)
                        .scaleEffect(reduceMotion ? 1 : 0.6 + 0.4 * sin(t * 6 + Double(i) * 1.1))
                        .opacity(reduceMotion ? 0.8 : 0.45 + 0.55 * (0.5 + 0.5 * sin(t * 6 + Double(i) * 1.1)))
                }
            }
            .frame(width: 34)
        }
    }
}
