import MetalKit
import OpenTuneCore
import SwiftUI
import UIKit

/// Full-screen Metal backdrop for playlist generation: an fbm-noise aurora orb
/// tinted with the app accent whose energy follows the real pipeline progress.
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
        private var startDate = Date()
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
        for (int i = 0; i < 5; i++) {
            v += amp * noise(p);
            p = p * 2.03 + float2(11.3, 7.7);
            amp *= 0.5;
        }
        return v;
    }

    fragment float4 generationFragment(float4 position [[position]], constant Uniforms &u [[buffer(0)]]) {
        float2 uv = (position.xy * 2.0 - u.resolution) / min(u.resolution.x, u.resolution.y);
        float t = u.time * (0.35 + u.progress * 0.5);

        float energy = 0.55 + u.progress * 0.75;
        float2 p = uv * 1.9;
        float2 warp = float2(fbm(p + t), fbm(p - t * 0.8 + 4.7));
        float n = fbm(p + warp * (1.1 + u.progress) + t * 0.35);

        float d = length(uv);
        float radius = 0.62 + 0.10 * sin(t * 1.4) + (n - 0.5) * 0.22;
        float orb = smoothstep(radius, radius - 0.28, d);
        float core = smoothstep(radius * 0.45, 0.0, d);

        float3 deep = float3(0.045, 0.05, 0.09);
        float3 hot = u.accent;
        float3 warm = float3(1.0, 0.62, 0.35);

        float body = orb * (0.55 + 0.45 * n) * energy;
        float3 col = deep;
        col = mix(col, hot * (0.5 + 0.9 * n), body * 0.85);
        col = mix(col, warm * core * 0.5, core * 0.35);

        // Drifting dust outside the orb.
        float dust = fbm(uv * 3.5 + t * 0.6) * smoothstep(1.0, 0.2, d);
        col += u.accent * dust * 0.10 * energy;

        float vig = smoothstep(1.35, 0.25, d);
        col *= vig;
        col += (hash(position.xy + u.time) - 0.5) * 0.012;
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

/// The generation loading experience: Metal orb backdrop, a physics-animated
/// fan of the real candidate covers as the engine reports them, the live stage
/// label and a determinate progress bar.
struct GenerationLoadingView: View {
    let songs: [Song]
    let stage: String
    let progress: Double
    var accent: Color = AppTheme.accent
    var onCancel: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var visibleSongs: [Song] { Array(songs.suffix(10)) }

    var body: some View {
        VStack(spacing: AppSpacing.md) {
            ZStack {
                MetalGenerationOrbView(progress: progress, accent: accent, reduceMotion: reduceMotion)
                    .frame(height: 190)
                    .clipShape(RoundedRectangle(cornerRadius: AppRadius.lg, style: .continuous))

                coverFan
                    .offset(y: 26)
                    .allowsHitTesting(false)
            }
            .frame(height: 190)

            VStack(spacing: AppSpacing.xs) {
                Text(stage.isEmpty ? String(localized: "Composing your playlist…") : stage)
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(Color.white.opacity(0.85))
                    .contentTransition(.opacity)
                    .animation(.easeInOut(duration: 0.25), value: stage)

                ProgressView(value: progress)
                    .tint(accent)
                    .accessibilityLabel("Generation progress")

                HStack {
                    Text(visibleSongs.isEmpty
                         ? String(localized: "Finding the best tracks…")
                         : String(localized: "\(visibleSongs.count) track(s) lined up"))
                        .font(.caption)
                        .foregroundStyle(Color.white.opacity(0.6))
                    Spacer()
                    Button("Cancel", action: onCancel)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.white)
                        .buttonStyle(.plain)
                        .accessibilityLabel("Cancel generation")
                }
            }
        }
        .padding(AppSpacing.md)
        .background(Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: AppRadius.lg, style: .continuous))
    }

    private var coverFan: some View {
        HStack(spacing: -16) {
            ForEach(Array(visibleSongs.enumerated()), id: \.element.videoId) { index, song in
                Artwork(url: song.thumbnailUrl, size: 56)
                    .frame(width: 56, height: 56)
                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .strokeBorder(Color.white.opacity(0.5), lineWidth: 1)
                    )
                    .shadow(color: .black.opacity(0.4), radius: 6, y: 3)
                    .zIndex(Double(index))
                    .offset(y: CGFloat(visibleSongs.count - 1 - index) * -4)
                    .transition(.asymmetric(
                        insertion: .scale(scale: 0.4).combined(with: .offset(y: 26)).combined(with: .opacity),
                        removal: .opacity
                    ))
            }
        }
        .animation(.spring(duration: 0.5, bounce: 0.35), value: visibleSongs.map(\.videoId))
    }
}
