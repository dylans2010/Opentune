import Foundation
import AEFoundation

/// User policy for hardware control. Everything defaults to the safe, non-exclusive behaviour.
public struct AEHardwareConfiguration: Sendable, Hashable {
    public var enableRouteMonitoring: Bool
    public var enableRateMatching: Bool
    public var enableExclusiveAccess: Bool
    public var enableHeadTracking: Bool

    public init(
        enableRouteMonitoring: Bool = true,
        enableRateMatching: Bool = false,
        enableExclusiveAccess: Bool = false,
        enableHeadTracking: Bool = false
    ) {
        self.enableRouteMonitoring = enableRouteMonitoring
        self.enableRateMatching = enableRateMatching
        self.enableExclusiveAccess = enableExclusiveAccess
        self.enableHeadTracking = enableHeadTracking
    }
}

/// The SDK's hardware entry point: route truth, capability reporting and guarded hardware control.
public actor AEHardwareObserver: AEHardwareProvider {
    private let controller: AudioDeviceController
    private let monitor: OutputRouteMonitor
    private let motion: HeadTrackingProvider
    private let configuration: AEHardwareConfiguration
    private var monitoring = false

    public init(configuration: AEHardwareConfiguration = AEHardwareConfiguration()) {
        self.configuration = configuration
        controller = AudioDeviceController()
        monitor = OutputRouteMonitor()
        motion = HeadTrackingProvider()
    }

    // MARK: AEHardwareProvider

    public func currentRoute() async -> AEHardwareRoute? {
        controller.currentRoute()
    }

    public func availableRoutes() async -> [AEHardwareRoute] {
        controller.availableRoutes()
    }

    /// Requests a hardware rate change. macOS only, and only when the user enabled rate matching.
    @discardableResult
    public func requestSampleRate(_ sampleRate: Double) async throws(AEError) -> Double {
        guard configuration.enableRateMatching else {
            throw .capability("Hardware sample-rate matching is disabled in settings.")
        }
        return try controller.requestSampleRate(sampleRate)
    }

    public func setExclusiveAccess(_ enabled: Bool) async throws(AEError) {
        if enabled, !configuration.enableExclusiveAccess {
            throw .capability("Exclusive DAC access is disabled in settings.")
        }
        try controller.setExclusiveAccess(enabled)
    }

    /// Releases exclusive access. Called on pause, teardown, sleep and termination.
    public func releaseExclusiveAccess() {
        controller.releaseExclusiveAccess()
    }

    // MARK: Route observation

    public func routeChanges() -> AsyncStream<AEHardwareRoute?> {
        monitor.routeChanges()
    }

    public func startMonitoring() {
        guard configuration.enableRouteMonitoring else { return }
        monitor.start()
        monitoring = true
    }

    public func stopMonitoring() {
        monitor.stop()
        monitoring = false
    }

    public func defaultRoute() -> AEHardwareRoute? {
        controller.currentRoute()
    }

    // MARK: Capabilities

    public func capabilities() async -> AECapabilityMatrix {
        var matrix = AECapabilityMatrix()
        let route = controller.currentRoute()
        matrix.hardwareRouteKnown = route != nil
        matrix.headTracking = configuration.enableHeadTracking && HeadTrackingProvider.availability.isAvailable

        #if os(macOS)
        let isWiredDigital = route?.transport == .usbDAC || route?.transport == .thunderbolt
        matrix.hardwareRateMatch = isWiredDigital
        matrix.exclusiveHogMode = isWiredDigital
        if !isWiredDigital {
            matrix.limitations.append(
                "Sample-rate matching and exclusive access require a wired USB or Thunderbolt DAC."
            )
        }
        #else
        matrix.hardwareRateMatch = false
        matrix.exclusiveHogMode = false
        matrix.limitations.append(
            "iOS owns the output route and sample rate; per-track rate matching and exclusive access are unavailable."
        )
        #endif

        if route?.transport.isWireless == true {
            matrix.limitations.append(
                "\(route?.transport.displayName ?? "Wireless") output re-encodes audio, so an end-to-end bit-perfect path cannot be verified."
            )
        }
        if route == nil {
            matrix.limitations.append("No audio output route is currently available.")
        }
        if !HeadTrackingProvider.availability.isAvailable {
            matrix.limitations.append(HeadTrackingProvider.availability.displayName)
        }
        return matrix
    }

    // MARK: Head tracking

    public var headTrackingProvider: HeadTrackingProvider { motion }

    public func headTrackingAvailability() -> AEHeadTrackingAvailability {
        HeadTrackingProvider.availability
    }

    public func startHeadTracking() async throws(AEError) {
        guard configuration.enableHeadTracking else {
            throw .capability("Head tracking is disabled in settings.")
        }
        try motion.start()
    }

    public func stopHeadTracking() {
        motion.stop()
    }

    public func isMonitoring() -> Bool { monitoring }
}
