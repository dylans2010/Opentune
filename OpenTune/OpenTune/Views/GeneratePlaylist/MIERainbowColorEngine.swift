import SwiftUI
import UIKit

/// A continuously evolving full-spectrum rainbow. Hues move slowly and are
/// interpolated in RGB between neighbouring stops so changes never jump.
struct MIERainbowColorEngine {
    /// A short visible loop through the rainbow. Each pass drifts slightly so
    /// consecutive cycles do not look identical.
    static let cycleSeconds: Double = 64

    struct Stop: Sendable {
        let hue: Double
        let saturation: Double
        let brightness: Double
    }

    /// Ordered stops cover red, orange, yellow, green, cyan, blue, indigo,
    /// violet and magenta. Saturation stays below full so the palette reads soft.
    static let stops: [Stop] = [
        Stop(hue: 0.99, saturation: 0.72, brightness: 0.98), // red
        Stop(hue: 0.055, saturation: 0.76, brightness: 1.0), // orange
        Stop(hue: 0.145, saturation: 0.68, brightness: 1.0), // yellow
        Stop(hue: 0.28, saturation: 0.68, brightness: 0.94), // green
        Stop(hue: 0.48, saturation: 0.7, brightness: 0.96), // cyan
        Stop(hue: 0.60, saturation: 0.76, brightness: 0.98), // blue
        Stop(hue: 0.70, saturation: 0.68, brightness: 0.9), // indigo
        Stop(hue: 0.80, saturation: 0.7, brightness: 0.96), // violet
        Stop(hue: 0.90, saturation: 0.74, brightness: 0.96), // magenta
    ]

    /// Normalized phase (wraps every `cycleSeconds`).
    static func phase(at time: TimeInterval) -> Double {
        let cycle = time.truncatingRemainder(dividingBy: cycleSeconds)
        return (cycle < 0 ? cycle + cycleSeconds : cycle) / cycleSeconds
    }

    /// Fractional position around the full circle for a sub-color offset.
    static func position(phase: Double, offset: Double) -> Double {
        var value = phase + offset
        value = value.truncatingRemainder(dividingBy: 1)
        return value < 0 ? value + 1 : value
    }

    static func rgb(phase: Double, offset: Double = 0, intensity: Double = 1) -> SIMD3<Double> {
        let wrapped = position(phase: phase, offset: offset) * Double(stops.count)
        let lowerIndex = Int(wrapped) % stops.count
        let upperIndex = (lowerIndex + 1) % stops.count
        let t = wrapped - floor(wrapped)
        // Smoothstep between neighbouring stops for a softer blend.
        let eased = t * t * (3 - 2 * t)
        let a = stops[lowerIndex]
        let b = stops[upperIndex]
        let hue = interpolateHue(a.hue, b.hue, t: eased)
        let saturation = a.saturation + (b.saturation - a.saturation) * eased
        let brightness = (a.brightness + (b.brightness - a.brightness) * eased) * intensity
        return hsvToRGB(hue: hue, saturation: saturation, brightness: brightness)
    }

    static func color(phase: Double, offset: Double = 0, intensity: Double = 1) -> Color {
        let rgb = rgb(phase: phase, offset: offset, intensity: intensity)
        return Color(.sRGB, red: rgb.x, green: rgb.y, blue: rgb.z, opacity: 1)
    }

    static func uiColor(phase: Double, offset: Double = 0, intensity: Double = 1) -> UIColor {
        let rgb = rgb(phase: phase, offset: offset, intensity: intensity)
        return UIColor(red: rgb.x, green: rgb.y, blue: rgb.z, alpha: 1)
    }

    static func simd(phase: Double, offset: Double = 0, intensity: Double = 1) -> SIMD4<Float> {
        let rgb = rgb(phase: phase, offset: offset, intensity: intensity)
        return SIMD4<Float>(Float(rgb.x), Float(rgb.y), Float(rgb.z), 1)
    }

    /// A multi-stop gradient that spans neighbouring rainbow positions, used
    /// for glows, borders and the intelligence symbol.
    static func gradient(phase: Double, spread: Double = 0.16, opacity: Double = 1) -> LinearGradient {
        var colors: [Color] = []
        for step in 0..<5 {
            let offset = -spread + (spread * 2 * Double(step) / 4)
            colors.append(color(phase: phase, offset: offset).opacity(opacity))
        }
        return LinearGradient(colors: colors, startPoint: .topLeading, endPoint: .bottomTrailing)
    }

    static func angularGradient(phase: Double, spread: Double = 0.5, opacity: Double = 1) -> AngularGradient {
        let stopsCount = 7
        var colors: [Color] = []
        for step in 0..<stopsCount {
            let offset = -spread + (spread * 2 * Double(step) / Double(stopsCount - 1))
            colors.append(color(phase: phase, offset: offset).opacity(opacity))
        }
        return AngularGradient(colors: colors + [colors[0]], center: .center)
    }

    private static func interpolateHue(_ a: Double, _ b: Double, t: Double) -> Double {
        var delta = b - a
        if delta > 0.5 { delta -= 1 }
        if delta < -0.5 { delta += 1 }
        var hue = a + delta * t
        if hue < 0 { hue += 1 }
        if hue > 1 { hue -= 1 }
        return hue
    }

    static func hsvToRGB(hue: Double, saturation: Double, brightness: Double) -> SIMD3<Double> {
        let h = (hue.truncatingRemainder(dividingBy: 1) + 1).truncatingRemainder(dividingBy: 1) * 6
        let sector = Int(floor(h))
        let f = h - floor(h)
        let p = brightness * (1 - saturation)
        let q = brightness * (1 - saturation * f)
        let t = brightness * (1 - saturation * (1 - f))
        switch sector {
        case 0: return SIMD3(brightness, t, p)
        case 1: return SIMD3(q, brightness, p)
        case 2: return SIMD3(p, brightness, t)
        case 3: return SIMD3(p, q, brightness)
        case 4: return SIMD3(t, p, brightness)
        default: return SIMD3(brightness, p, q)
        }
    }
}

/// Observable phase that keeps SwiftUI surfaces in sync with the rainbow. The
/// Metal renderer computes the same phase from its own clock.
@MainActor
final class MIERainbowPhaseClock: ObservableObject {
    static let shared = MIERainbowPhaseClock()
    @Published private(set) var phase: Double = 0
    private var timer: Timer?

    private init() {}

    func start() {
        guard timer == nil else { return }
        timer = Timer.scheduledTimer(withTimeInterval: 1.0 / 15.0, repeats: true) { [weak self] _ in
            Task { @MainActor in
                guard let self else { return }
                let next = MIERainbowColorEngine.phase(at: Date().timeIntervalSinceReferenceDate)
                if abs(next - self.phase) > 0.0002 { self.phase = next }
            }
        }
    }

    func stop() {
        timer?.invalidate()
        timer = nil
    }
}
