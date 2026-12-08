import Foundation
import AEFoundation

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

    public func currentRoute() async -> AEHardwareRoute? {
        controller.currentRoute()
    }

    public func availableRoutes() async -> [AEHardwareRoute] {
        controller.availableRoutes()
    }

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

    public func releaseExclusiveAccess() {
        controller.releaseExclusiveAccess()
    }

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
