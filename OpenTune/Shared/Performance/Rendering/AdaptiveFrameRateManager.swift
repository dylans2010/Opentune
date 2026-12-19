import Foundation
#if canImport(QuartzCore)
import QuartzCore
#endif

struct AdaptiveFrameRateManager: Equatable, Sendable {
    enum ContentKind: Sendable {
        case interactive
        case decorative
        case ambient
    }

    var maximumFramesPerSecond: Int

    func framesPerSecond(for kind: ContentKind, cap: Int?) -> Int {
        let ceiling = max(30, maximumFramesPerSecond)
        switch kind {
        case .interactive:
            return ceiling
        case .decorative:
            // On a ProMotion device every view runs at the screen's own rate unless
            // a real policy cap (serious thermal) says otherwise.
            return min(ceiling, cap ?? ceiling)
        case .ambient:
            return min(ceiling, min(cap ?? 30, 30))
        }
    }

    func minimumFrameInterval(for kind: ContentKind, cap: Int?) -> TimeInterval {
        1 / Double(framesPerSecond(for: kind, cap: cap))
    }

    #if canImport(QuartzCore)
    func frameRateRange(for kind: ContentKind, cap: Int?) -> CAFrameRateRange {
        let preferred = Float(framesPerSecond(for: kind, cap: cap))
        let minimum: Float = kind == .interactive ? min(preferred, 60) : min(preferred, 24)
        return CAFrameRateRange(minimum: minimum, maximum: preferred, preferred: preferred)
    }
    #endif
}
