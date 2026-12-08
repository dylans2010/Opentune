import Combine
import Foundation
import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

struct RenderingPolicy: Equatable, Sendable {
    var allowsAnimatedArtwork = true
    var allowsDecorativeAnimation = true
    var decorativeFrameRateCap: Int?
    var isSceneVisible = true
    var thermal: ThermalLevel = .nominal
    var isLowPowerMode = false
    var isMemoryPressured = false
    var ambientFrameInterval: TimeInterval = 1.0 / 30

    var animatesDecorations: Bool { allowsDecorativeAnimation && isSceneVisible }

    static func resolve(policy: PerformancePolicy, state: PerformanceState, frameRates: AdaptiveFrameRateManager) -> RenderingPolicy {
        RenderingPolicy(
            allowsAnimatedArtwork: policy.allowsAnimatedArtwork,
            allowsDecorativeAnimation: policy.allowsDecorativeAnimation,
            decorativeFrameRateCap: policy.decorativeFrameRateCap,
            isSceneVisible: state.phase != .background,
            thermal: state.thermal,
            isLowPowerMode: state.isLowPowerMode,
            isMemoryPressured: state.memoryPressure != .normal,
            ambientFrameInterval: frameRates.minimumFrameInterval(for: .ambient, cap: policy.decorativeFrameRateCap)
        )
    }
}

@MainActor
final class RenderingOptimizationSystem: ObservableObject {
    @Published private(set) var policy = RenderingPolicy()

    private let coordinator: PerformanceCoordinator
    private var observation: PerformanceObservation?
    private var accessibilityObserver: NSObjectProtocol?
    private(set) var frameRates: AdaptiveFrameRateManager

    init(coordinator: PerformanceCoordinator) {
        self.coordinator = coordinator
        frameRates = AdaptiveFrameRateManager(maximumFramesPerSecond: coordinator.state.capabilities.maximumFramesPerSecond)
        policy = RenderingPolicy.resolve(policy: coordinator.policy, state: coordinator.state, frameRates: frameRates)
    }

    func start() {
        guard observation == nil else { return }
        observation = coordinator.observe { [weak self] policy, state in
            self?.apply(policy: policy, state: state)
        }
        #if canImport(UIKit) && !os(watchOS)
        accessibilityObserver = NotificationCenter.default.addObserver(
            forName: UIAccessibility.reduceMotionStatusDidChangeNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.refreshAccessibility() }
        }
        #endif
        refreshAccessibility()
    }

    func refreshAccessibility() {
        #if canImport(UIKit) && !os(watchOS)
        let reduced = UIAccessibility.isReduceMotionEnabled
        if coordinator.state.prefersReducedMotion != reduced {
            coordinator.update { $0.prefersReducedMotion = reduced }
        }
        #endif
        apply(policy: coordinator.policy, state: coordinator.state)
    }

    private func apply(policy: PerformancePolicy, state: PerformanceState) {
        if frameRates.maximumFramesPerSecond != state.capabilities.maximumFramesPerSecond {
            frameRates = AdaptiveFrameRateManager(maximumFramesPerSecond: state.capabilities.maximumFramesPerSecond)
        }
        let next = RenderingPolicy.resolve(policy: policy, state: state, frameRates: frameRates)
        if next != self.policy { self.policy = next }
    }
}

private struct RenderingPolicyKey: EnvironmentKey {
    static let defaultValue = RenderingPolicy()
}

extension EnvironmentValues {
    var renderingPolicy: RenderingPolicy {
        get { self[RenderingPolicyKey.self] }
        set { self[RenderingPolicyKey.self] = newValue }
    }
}

private struct RenderingPolicyProvider: ViewModifier {
    @ObservedObject var system: RenderingOptimizationSystem

    func body(content: Content) -> some View {
        content.environment(\.renderingPolicy, system.policy)
    }
}

extension View {
    func renderingPolicy(from system: RenderingOptimizationSystem) -> some View {
        modifier(RenderingPolicyProvider(system: system))
    }
}
