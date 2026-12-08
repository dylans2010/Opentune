import Foundation
#if canImport(UIKit)
import UIKit
#endif

struct DeviceCapabilities: Equatable, Codable, Sendable {
    enum Tier: Int, Comparable, Codable, Sendable {
        case constrained = 0
        case standard
        case high

        static func < (lhs: Tier, rhs: Tier) -> Bool { lhs.rawValue < rhs.rawValue }
    }

    var physicalMemoryBytes: UInt64
    var processorCount: Int
    var maximumFramesPerSecond: Int

    var tier: Tier {
        let gigabytes = Double(physicalMemoryBytes) / 1_073_741_824
        if gigabytes < 3.5 || processorCount <= 2 { return .constrained }
        if gigabytes >= 7.5 && processorCount >= 6 { return .high }
        return .standard
    }

    static let unknown = DeviceCapabilities(physicalMemoryBytes: 4 * 1_073_741_824, processorCount: 4, maximumFramesPerSecond: 60)
}

@MainActor
final class DeviceCapabilityManager {
    private(set) var capabilities: DeviceCapabilities

    init() {
        capabilities = Self.measure()
    }

    @discardableResult
    func refresh() -> DeviceCapabilities {
        capabilities = Self.measure()
        return capabilities
    }

    static func measure() -> DeviceCapabilities {
        let info = ProcessInfo.processInfo
        #if canImport(UIKit) && !os(watchOS)
        let frames = UIApplication.shared.connectedScenes
            .compactMap { ($0 as? UIWindowScene)?.screen.maximumFramesPerSecond }
            .max() ?? 60
        #else
        let frames = 60
        #endif
        return DeviceCapabilities(
            physicalMemoryBytes: info.physicalMemory,
            processorCount: max(1, info.activeProcessorCount),
            maximumFramesPerSecond: max(30, frames)
        )
    }
}
