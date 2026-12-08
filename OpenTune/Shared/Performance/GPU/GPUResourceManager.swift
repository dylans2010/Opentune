import Foundation

enum GPUSurfaceKind: String, Sendable {
    case animatedArtwork
    case blurredBackdrop
    case video
    case decodedTextureCache
}

@MainActor
final class GPUResourceManager {
    typealias Release = @MainActor () -> Void

    private struct Surface {
        let kind: GPUSurfaceKind
        let releasesWhenHidden: Bool
        let release: Release
    }

    private let coordinator: PerformanceCoordinator
    private var surfaces: [String: Surface] = [:]
    private var observation: PerformanceObservation?
    private var wasConstrained = false
    private var wasVisible = true
    private(set) var releaseCount = 0
    var onRelease: (@MainActor (_ reason: String, _ surfaces: Int) -> Void)?

    init(coordinator: PerformanceCoordinator) {
        self.coordinator = coordinator
    }

    func start() {
        guard observation == nil else { return }
        observation = coordinator.observe { [weak self] policy, state in
            self?.evaluate(policy: policy, state: state)
        }
    }

    func register(_ id: String, kind: GPUSurfaceKind, releasesWhenHidden: Bool = false, release: @escaping Release) {
        surfaces[id] = Surface(kind: kind, releasesWhenHidden: releasesWhenHidden, release: release)
    }

    func unregister(_ id: String) {
        surfaces[id] = nil
    }

    var registeredSurfaces: [String: GPUSurfaceKind] { surfaces.mapValues(\.kind) }

    func evaluate(policy: PerformancePolicy, state: PerformanceState) {
        let constrained = policy.profile == .essentialOperations || policy.profile == .thermalProtection
        let visible = state.phase != .background
        if constrained && !wasConstrained {
            release(reason: policy.profile.rawValue) { _ in true }
        } else if !visible && wasVisible {
            release(reason: "hidden") { $0.releasesWhenHidden || !state.isPlaying }
        }
        wasConstrained = constrained
        wasVisible = visible
    }

    private func release(reason: String, where shouldRelease: (Surface) -> Bool) {
        let selected = surfaces.values.filter(shouldRelease)
        guard !selected.isEmpty else { return }
        for surface in selected { surface.release() }
        releaseCount += 1
        onRelease?(reason, selected.count)
    }
}
