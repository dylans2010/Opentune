import MetalKit
import OpenTuneCore
import SwiftUI
import UIKit

/// Full-screen Metal backdrop for the launch splash: a deep-space aurora
/// field with a growing energy orb, an expanding shockwave ring and rising
/// particles. Self-contained timeline — `intro` is derived from elapsed time.
struct MetalLaunchBackdropView: UIViewRepresentable {
    var accent: Color
    var reduceMotion: Bool

    func makeUIView(context: Context) -> MTKView {
        let view = MTKView()
        view.device = MTLCreateSystemDefaultDevice()
        view.delegate = context.coordinator
        view.colorPixelFormat = .bgra8Unorm
        view.framebufferOnly = true
        view.preferredFramesPerSecond = 120
        view.isOpaque = true
        view.backgroundColor = .black
        if reduceMotion {
            view.isPaused = true
            view.enableSetNeedsDisplay = true
        }
        return view
    }

    func updateUIView(_ view: MTKView, context: Context) {
        context.coordinator.accent = UIColor(accent).resolvedLaunchRGB()
        context.coordinator.reduceMotion = reduceMotion
        if reduceMotion { view.setNeedsDisplay() }
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    final class Coordinator: NSObject, MTKViewDelegate {
        var accent: SIMD3<Float> = SIMD3(0.98, 0.18, 0.33)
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
                  let library = try? device.makeLibrary(source: MetalLaunchBackdropView.shaderSource, options: nil) else { return }
            let descriptor = MTLRenderPipelineDescriptor()
            descriptor.vertexFunction = library.makeFunction(name: "launchVertex")
            descriptor.fragmentFunction = library.makeFunction(name: "launchFragment")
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

            var uniforms = LaunchUniforms(
                resolution: SIMD2<Float>(Float(view.drawableSize.width), Float(view.drawableSize.height)),
                time: Float(CACurrentMediaTime() - startTime),
                accent: accent
            )
            encoder.setRenderPipelineState(pipeline)
            encoder.setFragmentBytes(&uniforms, length: MemoryLayout<LaunchUniforms>.stride, index: 0)
            encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
            encoder.endEncoding()
            buffer.present(drawable)
            buffer.commit()
        }
    }

    private struct LaunchUniforms {
        var resolution: SIMD2<Float>
        var time: Float
        var accent: SIMD3<Float>
    }

    private nonisolated static let shaderSource = """
    #include <metal_stdlib>
    using namespace metal;

    struct Uniforms {
        float2 resolution;
        float time;
        float3 accent;
    };

    vertex float4 launchVertex(uint vid [[vertex_id]]) {
        float2 pos = float2((vid << 1) & 2, vid & 2) * 2.0 - 1.0;
        return float4(pos, 0.0, 1.0);
    }

    static float lhash(float2 p) {
        return fract(sin(dot(p, float2(127.1, 311.7))) * 43758.5453123);
    }

    static float lnoise(float2 p) {
        float2 i = floor(p);
        float2 f = fract(p);
        f = f * f * (3.0 - 2.0 * f);
        float a = lhash(i);
        float b = lhash(i + float2(1.0, 0.0));
        float c = lhash(i + float2(0.0, 1.0));
        float d = lhash(i + float2(1.0, 1.0));
        return mix(mix(a, b, f.x), mix(c, d, f.x), f.y);
    }

    static float lfbm(float2 p) {
        float v = 0.0;
        float amp = 0.5;
        for (int i = 0; i < 5; i++) {
            v += amp * lnoise(p);
            p = p * 2.04 + float2(9.2, 5.1);
            amp *= 0.5;
        }
        return v;
    }

    fragment float4 launchFragment(float4 position [[position]], constant Uniforms &u [[buffer(0)]]) {
        float2 uv = (position.xy * 2.0 - u.resolution) / min(u.resolution.x, u.resolution.y);
        float t = u.time;
        float intro = clamp(t / 1.45, 0.0, 1.0);
        float fadeIn = smoothstep(0.0, 0.3, intro);

        // Deep blue-black base with a faint vertical gradient.
        float3 col = mix(float3(0.006, 0.008, 0.022), float3(0.022, 0.016, 0.048), smoothstep(-0.9, 0.9, uv.y));

        float d = length(uv);

        // One whisper-soft nebula wash — broad, slow, barely there.
        float neb = lfbm(uv * 1.15 + float2(t * 0.025, -t * 0.018));
        col += u.accent * neb * 0.05 * fadeIn;

        // Breathing accent glow centred behind the icon.
        float breathe = 0.82 + 0.18 * sin(t * 1.15);
        float glowR = 0.55 * breathe;
        float glow = exp(-d * d / max(glowR * glowR * 0.5, 0.001));
        col += u.accent * glow * 0.30 * fadeIn;
        col += float3(1.0) * exp(-d * d / 0.05) * 0.10 * fadeIn;

        // Sparse dust: a few dozen pinpoints twinkling slowly.
        float2 cell = floor(uv * 30.0 + 17.0);
        float h = lhash(cell);
        float2 sp = (cell + float2(lhash(cell + 7.7), lhash(cell + 3.1))) / 30.0 - 0.5;
        float sd = length(sp - uv * 0.42);
        float tw = 0.5 + 0.5 * sin(t * (0.9 + h * 1.6) + h * 43.0);
        float dust = step(0.982, h) * tw * smoothstep(0.06, 0.0, sd) * smoothstep(1.35, 0.4, d);
        col += mix(float3(1.0), u.accent, 0.35) * dust * 0.45 * fadeIn;

        // A single hairline ring expanding once as the intro completes.
        float rr = intro * 1.1;
        float ring = smoothstep(0.006, 0.0, abs(d - rr)) * (1.0 - intro) * step(0.02, intro);
        col += u.accent * ring * 0.55;

        col *= smoothstep(1.6, 0.2, d);
        return float4(col, 1.0);
    }
    """
}

private extension UIColor {
    func resolvedLaunchRGB() -> SIMD3<Float> {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        getRed(&r, green: &g, blue: &b, alpha: &a)
        return SIMD3(Float(r), Float(g), Float(b))
    }
}

/// The launch experience shown once per cold start: a Metal aurora backdrop,
/// the real app icon springing into the centre inside an animated progress
/// ring, the wordmark below, then a coordinated fade into the app.
struct LaunchSplashView: View {
    var onFinish: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var startDate = Date()
    @State private var didFinish = false

    private let duration: TimeInterval = 1.7

    var body: some View {
        Group {
            if reduceMotion {
                reducedMotionBody
            } else {
                TimelineView(.animation(minimumInterval: 1.0 / 120.0)) { timeline in
                    animatedBody(phase: phase(at: timeline.date))
                }
            }
        }
        .ignoresSafeArea()
        .contentShape(Rectangle())
        .onTapGesture { finish() }
        .task {
            try? await Task.sleep(for: .milliseconds(reduceMotion ? 550 : UInt64(duration * 1000)))
            guard !Task.isCancelled else { return }
            finish()
        }
    }

    private func animatedBody(phase p: Double) -> some View {
        ZStack {
            MetalLaunchBackdropView(accent: AppTheme.accent, reduceMotion: reduceMotion)
            splashContent(phase: p)
        }
        // The last ~20% of the run fades the whole splash into the app.
        .opacity(p > 0.8 ? max(0, 1 - (p - 0.8) / 0.2) : 1)
    }

    private var reducedMotionBody: some View {
        ZStack {
            Color(red: 0.01, green: 0.012, blue: 0.03)
            splashContent(phase: 1)
        }
    }

    private func splashContent(phase p: Double) -> some View {
        VStack(spacing: 22) {
            ZStack {
                Circle()
                    .trim(from: 0, to: ringProgress(p))
                    .stroke(
                        AngularGradient(
                            colors: [
                                AppTheme.accent.opacity(0),
                                AppTheme.accent.opacity(0.9),
                                Color.white.opacity(0.5),
                                AppTheme.accent.opacity(0),
                            ],
                            center: .center
                        ),
                        style: StrokeStyle(lineWidth: 2.5, lineCap: .round)
                    )
                    .frame(width: 132, height: 132)
                    .rotationEffect(.degrees(-90))

                Image("LaunchIcon")
                    .resizable()
                    .scaledToFit()
                    .frame(width: 96, height: 96)
                    .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
                    .shadow(color: .black.opacity(0.5), radius: 24, y: 10)
                    .scaleEffect(iconScale(p))
                    .opacity(iconOpacity(p))
            }

            VStack(spacing: 6) {
                Text("Listenify")
                    .font(.title2.weight(.bold))
                    .foregroundStyle(.white)
                    .opacity(textOpacity(p))
                Text("Music. Without limits.")
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(Color.white.opacity(0.55))
                    .opacity(textOpacity(p))
            }
        }
        .offset(y: -30)
    }

    private func finish() {
        guard !didFinish else { return }
        didFinish = true
        onFinish()
    }

    private func phase(at date: Date) -> Double {
        let raw = date.timeIntervalSince(startDate) / duration
        return min(1, max(0, raw))
    }

    private func iconOpacity(_ p: Double) -> Double { min(1, p / 0.22) }

    private func textOpacity(_ p: Double) -> Double { min(1, max(0, (p - 0.18) / 0.3)) }

    private func iconScale(_ p: Double) -> CGFloat {
        let t = min(1, p / 0.45)
        // easeOutBack
        let c1: CGFloat = 1.70158
        let c3 = c1 + 1
        return 0.55 + 0.45 * (1 + c3 * pow(t - 1, 3) + c1 * pow(t - 1, 2))
    }

    private func ringProgress(_ p: Double) -> CGFloat {
        min(1, max(0, (p - 0.1) / 0.55))
    }
}
