import Combine
import Foundation
import SwiftUI

/// Drives the settings preview. It only moves a normalized progress value and
/// never touches `Player`, so previewing can never change real playback.
/// One engine exists for the whole app, so only one expensive preview runs.
@MainActor
final class PTPreviewEngine: ObservableObject {
    static let shared = PTPreviewEngine()

    static let expandBaseDuration: Double = 0.78
    static let collapseBaseDuration: Double = 0.66
    private static let frameInterval = Duration.milliseconds(16)
    private static let loopHold: Double = 0.7

    @Published private(set) var progress: CGFloat = 1
    @Published private(set) var isAnimating = false
    @Published private(set) var velocity: CGFloat = 0
    @Published private(set) var direction: PTTransitionPhase = .expanded
    @Published private(set) var isLooping = false

    private var task: Task<Void, Never>?
    private var generation = 0

    var isExpanded: Bool { progress < 0.5 }

    /// The phase used to pick the style (expand or collapse style in the
    /// advanced pair mode).
    var activePhase: PTTransitionPhase {
        if isAnimating { return direction }
        return progress < 0.5 ? .expanded : .collapsed
    }

    func expand(speed: Double) {
        animate(to: 0, phase: .expanding, baseDuration: Self.expandBaseDuration, speed: speed)
    }

    func collapse(speed: Double) {
        animate(to: 1, phase: .collapsing, baseDuration: Self.collapseBaseDuration, speed: speed)
    }

    func toggle(speed: Double) {
        if isExpanded {
            collapse(speed: speed)
        } else {
            expand(speed: speed)
        }
    }

    /// Always plays the full expand from the collapsed mini player.
    func replay(speed: Double) {
        stop()
        progress = 1
        animate(to: 0, phase: .expanding, baseDuration: Self.expandBaseDuration, speed: speed)
    }

    /// Interactive scrubbing: progress 0 is fully expanded, 1 is the mini player.
    func scrub(to value: CGFloat) {
        stop()
        isLooping = false
        let clamped = PTProgress.clamp(value)
        progress = clamped
        direction = clamped < 0.5 ? .expanded : .collapsed
    }

    func setLooping(_ enabled: Bool) {
        isLooping = enabled
        if enabled {
            startLoop()
        } else {
            stop()
        }
    }

    func reset() {
        stop()
        progress = 1
        direction = .expanded
    }

    /// Stops all timing and leaves the current frame visible.
    func stop() {
        generation += 1
        task?.cancel()
        task = nil
        isAnimating = false
        velocity = 0
    }

    private func startLoop() {
        stop()
        isLooping = true
        generation += 1
        let token = generation
        task = Task { [weak self] in
            var expandNext = true
            while !Task.isCancelled {
                guard let self, self.isLooping, token == self.generation else { return }
                let speed = min(max(PTTransitionPreferences.shared.customization.speed, 0.5), 1.5)
                let target: CGFloat = expandNext ? 0 : 1
                let base = expandNext ? Self.expandBaseDuration : Self.collapseBaseDuration
                let start = self.progress
                let distance = abs(target - start)
                let duration = max(0.15, (base / speed) * Double(max(distance, 0.25)))
                let sign: CGFloat = target > start ? 1 : -1
                self.direction = expandNext ? .expanding : .collapsing
                self.isAnimating = true
                self.velocity = sign * distance / CGFloat(duration)
                let startedAt = Date()
                while !Task.isCancelled {
                    guard token == self.generation else { return }
                    let elapsed = Date().timeIntervalSince(startedAt)
                    let t = min(1, max(0, elapsed / duration))
                    self.progress = PTProgress.clamp(start + (target - start) * Self.springCurve(CGFloat(t)))
                    if t >= 1 { break }
                    try? await Task.sleep(for: Self.frameInterval)
                }
                guard !Task.isCancelled, token == self.generation else { return }
                self.progress = target
                self.isAnimating = false
                self.velocity = 0
                self.direction = expandNext ? .expanded : .collapsed
                try? await Task.sleep(for: .seconds(Self.loopHold))
                expandNext.toggle()
            }
        }
    }

    private func animate(to target: CGFloat, phase: PTTransitionPhase, baseDuration: Double, speed: Double) {
        stop()
        isLooping = false
        generation += 1
        let token = generation
        let start = progress
        let distance = abs(target - start)
        guard distance > 0.001 else {
            progress = target
            direction = target < 0.5 ? .expanded : .collapsed
            return
        }
        let clampedSpeed = min(max(speed, 0.5), 1.5)
        let duration = max(0.12, (baseDuration / clampedSpeed) * Double(max(distance, 0.25)))
        let sign: CGFloat = target > start ? 1 : -1
        direction = phase
        isAnimating = true
        velocity = sign * distance / CGFloat(duration)

        task = Task { [weak self] in
            let startedAt = Date()
            while !Task.isCancelled {
                let elapsed = Date().timeIntervalSince(startedAt)
                let t = min(1, max(0, elapsed / duration))
                let eased = Self.springCurve(CGFloat(t))
                guard let self, token == self.generation else { return }
                self.progress = PTProgress.clamp(start + (target - start) * eased)
                if t >= 1 { break }
                try? await Task.sleep(for: Self.frameInterval)
            }
            guard let self, token == self.generation, !Task.isCancelled else { return }
            self.progress = target
            self.isAnimating = false
            self.velocity = 0
            self.direction = target < 0.5 ? .expanded : .collapsed
        }
    }

    /// Fast-out spring-like curve; monotonic so progress stays inside 0...1.
    private static func springCurve(_ t: CGFloat) -> CGFloat {
        let c = PTProgress.clamp(t)
        return 1 - pow(1 - c, 3.2)
    }
}
