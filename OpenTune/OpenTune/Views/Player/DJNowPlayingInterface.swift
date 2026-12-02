import OpenTuneCore
import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

/// A restrained, artwork-aware ambient perimeter for the Now Playing interface.
///
/// This is an overlay only: it never participates in layout, never accepts hit
/// tests, and never reads the playhead. Its pulse is driven by the real DJ
/// session lifecycle, and every expensive path is disabled for Reduce Motion,
/// Low Power Mode, thermal pressure, memory pressure or a background scene.
struct DJNowPlayingInterface: View {
    @ObservedObject var session: DJSession
    var tint: Color

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.colorScheme) private var colorScheme

    @State private var phase: Phase = .inactive
    @State private var visible = true
    @State private var lowPower = ProcessInfo.processInfo.isLowPowerModeEnabled
    @State private var thermal = ProcessInfo.processInfo.thermalState
    @State private var memoryPressure = false

    private enum Phase: Equatable {
        case inactive, activating, active, updating, deactivating

        var isVisible: Bool { self != .inactive }
    }

    private var target: Phase {
        if session.isGenerating && session.isActive { return .updating }
        if session.isGenerating { return .activating }
        if session.isActive { return .active }
        return .inactive
    }

    private var signature: Int {
        (session.isActive ? 1 : 0) | (session.isGenerating ? 2 : 0) | (visible ? 4 : 0) | (scenePhase == .active ? 8 : 0)
    }

    private var constrained: Bool {
        reduceMotion || lowPower || thermal.rawValue >= ProcessInfo.ThermalState.serious.rawValue || memoryPressure
    }

    private var animates: Bool {
        phase != .inactive && !constrained && visible && scenePhase == .active
    }

    private var opacity: Double {
        guard phase.isVisible else { return 0 }
        switch phase {
        case .activating: return 0.45
        case .active: return colorScheme == .dark ? 0.72 : 0.62
        case .updating: return 0.52
        case .deactivating: return 0
        case .inactive: return 0
        }
    }

    var body: some View {
        GeometryReader { geo in
            if phase.isVisible && visible {
                TimelineView(.animation(minimumInterval: 1 / 24, paused: !animates)) { context in
                    perimeter(size: geo.size, time: context.date.timeIntervalSinceReferenceDate)
                }
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
        .task(id: signature) { await updatePhase() }
        .onAppear { visible = true }
        .onDisappear { visible = false }
        .onReceive(NotificationCenter.default.publisher(for: .NSProcessInfoPowerStateDidChange)) { _ in
            lowPower = ProcessInfo.processInfo.isLowPowerModeEnabled
        }
        .onReceive(NotificationCenter.default.publisher(for: ProcessInfo.thermalStateDidChangeNotification)) { _ in
            thermal = ProcessInfo.processInfo.thermalState
        }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didReceiveMemoryWarningNotification)) { _ in
            memoryPressure = true
        }
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.5), value: phase)
    }

    private func updatePhase() async {
        let wanted = visible && scenePhase == .active ? target : .inactive
        guard wanted != phase else { return }
        if wanted == .inactive, phase.isVisible {
            phase = .deactivating
            try? await Task.sleep(for: .milliseconds(520))
            guard !Task.isCancelled else { return }
            if target == .inactive { phase = .inactive }
            return
        }
        if wanted == .active, phase == .inactive || phase == .deactivating {
            phase = .activating
            try? await Task.sleep(for: .milliseconds(460))
            guard !Task.isCancelled else { return }
            phase = target == .updating ? .updating : .active
            return
        }
        phase = wanted
    }

    private func perimeter(size: CGSize, time: TimeInterval) -> some View {
        let palette = palette()
        let angle = animates ? time * 16 : 0
        let breathe = animates ? (sin(time * 0.9) + 1) / 2 : 0.5
        let corner = min(44, min(size.width, size.height) * 0.12)
        return ZStack {
            // Layered translucent strokes give the perimeter a soft falloff
            // without a live full-screen blur, which would be expensive at
            // animation cadence on a large, constantly redrawn view.
            RoundedRectangle(cornerRadius: corner, style: .continuous)
                .strokeBorder(
                    AngularGradient(colors: palette + [palette[0]], center: .center,
                                    startAngle: .degrees(angle), endAngle: .degrees(angle + 360)),
                    lineWidth: 20
                )
                .opacity(0.10 + breathe * 0.05)

            RoundedRectangle(cornerRadius: corner, style: .continuous)
                .strokeBorder(
                    AngularGradient(colors: palette + [palette[0]], center: .center,
                                    startAngle: .degrees(angle), endAngle: .degrees(angle + 360)),
                    lineWidth: 8
                )
                .opacity(0.24 + breathe * 0.08)

            RoundedRectangle(cornerRadius: corner, style: .continuous)
                .strokeBorder(
                    AngularGradient(colors: palette + [palette[0]], center: .center,
                                    startAngle: .degrees(-angle * 0.7), endAngle: .degrees(-angle * 0.7 + 360)),
                    lineWidth: 1.6
                )
                .opacity(0.75)
        }
        .padding(2)
        .opacity(opacity * (phase == .updating ? 0.9 : 1))
        .scaleEffect(phase == .activating ? 0.985 : 1)
        .compositingGroup()
    }

    private func palette() -> [Color] {
        var hue: CGFloat = 0
        var saturation: CGFloat = 0
        var brightness: CGFloat = 0
        #if canImport(UIKit)
        UIColor(tint).getHue(&hue, saturation: &saturation, brightness: &brightness, alpha: nil)
        #endif
        let base = AppTheme.accent
        let second = Color(
            hue: Double((hue + 0.10).truncatingRemainder(dividingBy: 1)),
            saturation: Double(min(0.85, max(0.32, saturation * 0.8))),
            brightness: Double(min(1, max(0.55, brightness * 1.08)))
        )
        let third = Color(
            hue: Double((hue + 0.88).truncatingRemainder(dividingBy: 1)),
            saturation: Double(min(0.80, max(0.28, saturation * 0.7))),
            brightness: Double(min(1, max(0.50, brightness)))
        )
        return [tint, second, base, third]
    }
}