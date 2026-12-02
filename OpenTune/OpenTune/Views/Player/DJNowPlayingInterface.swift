import OpenTuneCore
import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

/// A vibrant, artwork-aware animated ambient interface for DJ Now Playing.
///
/// Rendered in a single GPU-accelerated `Canvas` with zero `.blur()`, zero
/// offscreen `.compositingGroup()`, and zero per-frame color extraction so
/// scrolling, taps, and sheet transitions stay locked at 60/120fps.
/// All expensive animation is paused for Reduce Motion, Low Power Mode,
/// thermal pressure, memory pressure, or a background scene.
struct DJNowPlayingInterface: View {
    @ObservedObject var session: DJSession
    var tint: Color

    @EnvironmentObject private var status: NowPlayingStatus
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.colorScheme) private var colorScheme

    @State private var phase: Phase = .inactive
    @State private var visible = true
    @State private var lowPower = ProcessInfo.processInfo.isLowPowerModeEnabled
    @State private var thermal = ProcessInfo.processInfo.thermalState
    @State private var memoryPressure = false
    @State private var palette: Palette = .fallback

    private enum Phase: Equatable {
        case inactive, activating, active, updating, deactivating

        var isVisible: Bool { self != .inactive }
    }

    private struct Palette: Equatable {
        let baseHue: Double
        let baseSat: Double
        let baseBright: Double
        let accentHue: Double
        let accentSat: Double
        let accentBright: Double

        static let fallback = Palette(
            baseHue: 0.58, baseSat: 0.78, baseBright: 0.92,
            accentHue: 0.85, accentSat: 0.82, accentBright: 0.95
        )

        func colors(hueShift: Double, isDark: Bool, boost: Double) -> [Color] {
            let satFloor = isDark ? 0.58 : 0.48
            let brightFloor = isDark ? 0.72 : 0.65
            let s1 = min(1.0, max(satFloor, baseSat * (1.05 + boost * 0.15)))
            let b1 = min(1.0, max(brightFloor, baseBright * (1.02 + boost * 0.12)))
            let s2 = min(1.0, max(satFloor, accentSat * (1.05 + boost * 0.15)))
            let b2 = min(1.0, max(brightFloor, accentBright * (1.04 + boost * 0.10)))

            let h0 = wrapHue(baseHue + hueShift)
            let h1 = wrapHue(baseHue + 0.12 + hueShift * 1.15)
            let h2 = wrapHue(accentHue - hueShift * 0.8)
            let h3 = wrapHue(baseHue + 0.46 + hueShift * 0.9)
            let h4 = wrapHue(baseHue - 0.16 + hueShift * 1.1)

            return [
                Color(hue: h0, saturation: s1, brightness: b1),
                Color(hue: h1, saturation: min(1, s1 * 1.08), brightness: b1),
                Color(hue: h2, saturation: s2, brightness: b2),
                Color(hue: h3, saturation: min(1, s1 * 0.95), brightness: b2),
                Color(hue: h4, saturation: s2, brightness: b1)
            ]
        }

        private func wrapHue(_ value: Double) -> Double {
            let r = value.truncatingRemainder(dividingBy: 1.0)
            return r < 0 ? r + 1.0 : r
        }
    }

    private var target: Phase {
        if session.isGenerating && session.isActive { return .updating }
        if session.isGenerating { return .activating }
        if session.isActive { return .active }
        return .inactive
    }

    private var signature: Int {
        (session.isActive ? 1 : 0)
            | (session.isGenerating ? 2 : 0)
            | (visible ? 4 : 0)
            | (scenePhase == .active ? 8 : 0)
    }

    private var constrained: Bool {
        reduceMotion
            || lowPower
            || thermal.rawValue >= ProcessInfo.ThermalState.serious.rawValue
            || memoryPressure
    }

    private var animates: Bool {
        phase != .inactive && !constrained && visible && scenePhase == .active
    }

    private var masterOpacity: Double {
        guard phase.isVisible else { return 0 }
        switch phase {
        case .activating: return 0.65
        case .active: return colorScheme == .dark ? 0.92 : 0.78
        case .updating: return 0.98
        case .deactivating: return 0
        case .inactive: return 0
        }
    }

    var body: some View {
        Group {
            if phase.isVisible && visible {
                TimelineView(.animation(minimumInterval: nil, paused: !animates)) { context in
                    ambientCanvas(time: context.date.timeIntervalSinceReferenceDate)
                }
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
        .task(id: signature) { await updatePhase() }
        .onAppear {
            visible = true
            refreshPalette()
        }
        .onDisappear { visible = false }
        .onChange(of: tint) { _, _ in refreshPalette() }
        .onChange(of: colorScheme) { _, _ in refreshPalette() }
        .onReceive(NotificationCenter.default.publisher(for: .NSProcessInfoPowerStateDidChange)) { _ in
            lowPower = ProcessInfo.processInfo.isLowPowerModeEnabled
        }
        .onReceive(NotificationCenter.default.publisher(for: ProcessInfo.thermalStateDidChangeNotification)) { _ in
            thermal = ProcessInfo.processInfo.thermalState
        }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didReceiveMemoryWarningNotification)) { _ in
            memoryPressure = true
        }
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.45), value: phase)
    }

    private func ambientCanvas(time: TimeInterval) -> some View {
        let isPlaying = status.isPlaying
        let isGenerating = phase == .updating || phase == .activating
        let isDark = colorScheme == .dark

        // Reactive motion & color drift driven by playback & generation state.
        let speedMultiplier = isGenerating ? 1.85 : (isPlaying ? 1.15 : 0.35)
        let t = animates ? time * speedMultiplier : 0
        let hueShift = animates ? sin(t * 0.22) * 0.085 + cos(t * 0.13) * 0.045 : 0
        let energyBoost = isGenerating ? 1.0 : (isPlaying ? 0.75 : 0.2)
        let colors = palette.colors(hueShift: hueShift, isDark: isDark, boost: energyBoost)

        let breatheA = animates ? (sin(t * 1.15) + 1) * 0.5 : 0.5
        let breatheB = animates ? (cos(t * 0.85) + 1) * 0.5 : 0.5
        let opacityScale = masterOpacity * (isPlaying ? 1.0 : 0.72)

        return Canvas(rendersAsynchronously: true) { context, size in
            guard size.width > 0, size.height > 0 else { return }

            let minDim = min(size.width, size.height)
            let maxDim = max(size.width, size.height)
            let corner = min(46, minDim * 0.12)

            // 1. Dynamic orbiting radial aurora glows around the perimeter.
            //    Radial gradients naturally feather to .clear, avoiding expensive live .blur().
            context.drawLayer { layer in
                if isDark {
                    layer.blendMode = .plusLighter
                }

                let orbSpecs: [(xBase: Double, yBase: Double, xAmp: Double, yAmp: Double, freqX: Double, freqY: Double, color: Color, radiusFactor: Double, alpha: Double)] = [
                    (0.14, 0.10, 0.16, 0.08, 0.47, 0.31, colors[0], 0.62, 0.30 + breatheA * 0.12),
                    (0.86, 0.16, 0.15, 0.10, 0.37, 0.53, colors[2], 0.58, 0.28 + breatheB * 0.12),
                    (0.18, 0.88, 0.14, 0.09, 0.41, 0.29, colors[3], 0.60, 0.26 + breatheB * 0.10),
                    (0.84, 0.86, 0.16, 0.09, 0.33, 0.43, colors[1], 0.64, 0.28 + breatheA * 0.12),
                    (0.50, 0.50, 0.34, 0.36, 0.27, 0.39, colors[4], 0.48, 0.16 + breatheA * 0.08)
                ]

                for spec in orbSpecs {
                    let cx = (spec.xBase + sin(t * spec.freqX) * spec.xAmp) * size.width
                    let cy = (spec.yBase + cos(t * spec.freqY) * spec.yAmp) * size.height
                    let center = CGPoint(x: cx, y: cy)
                    let radius = maxDim * spec.radiusFactor
                    let peak = spec.alpha * opacityScale * (isDark ? 1.0 : 0.72)

                    let gradient = Gradient(stops: [
                        .init(color: spec.color.opacity(peak), location: 0.0),
                        .init(color: spec.color.opacity(peak * 0.45), location: 0.38),
                        .init(color: spec.color.opacity(peak * 0.12), location: 0.72),
                        .init(color: .clear, location: 1.0)
                    ])

                    let rect = CGRect(
                        x: center.x - radius,
                        y: center.y - radius,
                        width: radius * 2,
                        height: radius * 2
                    )
                    layer.fill(
                        Path(ellipseIn: rect),
                        with: .radialGradient(gradient, center: center, startRadius: 0, endRadius: radius)
                    )
                }
            }

            // 2. Multi-layered rotating conic perimeter ribbons.
            let perimeterRect = CGRect(origin: .zero, size: size).insetBy(dx: 2, dy: 2)
            let perimeterPath = RoundedRectangle(cornerRadius: corner, style: .continuous).path(in: perimeterRect)
            let center = CGPoint(x: size.width * 0.5, y: size.height * 0.5)
            let angle = animates ? Angle.degrees(t * 28) : .zero
            let counterAngle = animates ? Angle.degrees(-t * 19) : .zero
            let conicColors = colors + [colors[0]]

            // Outer soft halo
            context.stroke(
                perimeterPath,
                with: .conicGradient(Gradient(colors: conicColors), center: center, angle: angle),
                style: StrokeStyle(lineWidth: 26 + breatheA * 6, lineJoin: .round)
            )

            // Mid glowing ribbon
            context.drawLayer { mid in
                mid.opacity = (0.42 + breatheB * 0.18) * opacityScale
                mid.stroke(
                    perimeterPath,
                    with: .conicGradient(Gradient(colors: conicColors), center: center, angle: angle),
                    style: StrokeStyle(lineWidth: 10 + breatheB * 3, lineJoin: .round)
                )
            }

            // Crisp counter-rotating inner chromatic edge
            context.drawLayer { rim in
                rim.opacity = (0.78 + breatheA * 0.18) * opacityScale
                rim.stroke(
                    perimeterPath,
                    with: .conicGradient(Gradient(colors: conicColors.reversed()), center: center, angle: counterAngle),
                    style: StrokeStyle(lineWidth: 2.2, lineJoin: .round)
                )
            }
        }
        .opacity(opacityScale)
        .scaleEffect(phase == .activating ? 0.985 : 1)
    }

    private func refreshPalette() {
        var h1: CGFloat = 0.58, s1: CGFloat = 0.75, b1: CGFloat = 0.90
        var h2: CGFloat = 0.85, s2: CGFloat = 0.80, b2: CGFloat = 0.95
        #if canImport(UIKit)
        UIColor(tint).getHue(&h1, saturation: &s1, brightness: &b1, alpha: nil)
        UIColor(AppTheme.accent).getHue(&h2, saturation: &s2, brightness: &b2, alpha: nil)
        #endif
        palette = Palette(
            baseHue: Double(h1), baseSat: Double(s1), baseBright: Double(b1),
            accentHue: Double(h2), accentSat: Double(s2), accentBright: Double(b2)
        )
    }

    private func updatePhase() async {
        let wanted = visible && scenePhase == .active ? target : .inactive
        guard wanted != phase else { return }
        if wanted == .inactive, phase.isVisible {
            phase = .deactivating
            try? await Task.sleep(for: .milliseconds(460))
            guard !Task.isCancelled else { return }
            if target == .inactive { phase = .inactive }
            return
        }
        if wanted == .active, phase == .inactive || phase == .deactivating {
            phase = .activating
            try? await Task.sleep(for: .milliseconds(380))
            guard !Task.isCancelled else { return }
            phase = target == .updating ? .updating : .active
            return
        }
        phase = wanted
    }
}
