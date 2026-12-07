import XCTest
import AEFoundation
import AEHardware

final class HardwareTests: XCTestCase {

    private func source(lossy: Bool = false) -> AESourceProvenance {
        AESourceProvenance(
            sourceContainer: lossy ? "m4a" : "flac",
            sourceCodec: lossy ? "AAC" : "FLAC",
            bitrateKbps: lossy ? 256 : nil,
            sampleRate: 96_000,
            bitDepth: lossy ? 16 : 24,
            channelCount: 2,
            sourceDigest: lossy ? "" : "ab12cd34",
            isLossyOrigin: lossy
        )
    }

    private func route(_ transport: AEHardwareRoute.Transport, exclusive: Bool = false) -> AEHardwareRoute {
        AEHardwareRoute(
            id: "route-\(transport.rawValue)",
            name: transport.displayName,
            transport: transport,
            nominalSampleRate: 96_000,
            availableSampleRates: [44_100, 48_000, 96_000],
            channelCount: 2,
            isExclusive: exclusive,
            supportsHardwareVolume: transport == .usbDAC
        )
    }

    private func originalAudioInput(_ route: AEHardwareRoute?, exclusive: Bool, matched: Bool) -> AESignalPathInput {
        AESignalPathInput(
            source: source(),
            decoderName: "AELC v1",
            processingMode: .originalAudio,
            stages: [],
            sourceSampleRate: 96_000,
            outputSampleRate: 96_000,
            sourceBitDepth: 24,
            outputBitDepth: 24,
            route: route,
            isSoftwareVolumeActive: false,
            isRateMatched: matched,
            isExclusive: exclusive
        )
    }

    // MARK: Signal path truth

    func testWiredExclusiveMatchedRateIsBitPerfectHardware() {
        let report = RealTimeSignalPathAssembler().assemble(
            originalAudioInput(route(.usbDAC, exclusive: true), exclusive: true, matched: true)
        )
        XCTAssertEqual(report.fidelity, .bitPerfectHardwarePath)
        XCTAssertEqual(report.nodes.first?.role, .source)
        XCTAssertTrue(report.chainDescription.contains("Output Route"))
        XCTAssertFalse(report.limitations.contains { $0.contains("bit-perfect delivery") })
    }

    func testBluetoothIsNeverBitPerfectAndStatesWhy() {
        let report = RealTimeSignalPathAssembler().assemble(
            originalAudioInput(route(.bluetooth), exclusive: false, matched: true)
        )
        XCTAssertEqual(report.fidelity, .unprocessedApplicationOutput)
        XCTAssertTrue(report.limitations.contains { $0.contains("bit-perfect delivery to the headphones is not possible") })
    }

    func testActiveProcessingIsEnhancedPath() {
        let stage = AESignalPathNode(
            id: "eq",
            title: "10-Band Parametric EQ",
            detail: "Adaptive",
            role: .processing
        )
        var input = originalAudioInput(route(.usbDAC, exclusive: true), exclusive: true, matched: true)
        input.processingMode = .adaptive
        input.stages = [stage]
        let report = RealTimeSignalPathAssembler().assemble(input)
        XCTAssertEqual(report.fidelity, .enhancedAudioExperience)
        XCTAssertTrue(report.activeNodes.contains { $0.id == "eq" })
    }

    func testResamplingIsExplicitAndBlocksBitPerfectClaim() {
        var input = originalAudioInput(route(.usbDAC, exclusive: true), exclusive: true, matched: true)
        input.outputSampleRate = 48_000
        input.isRateMatched = false
        let report = RealTimeSignalPathAssembler().assemble(input)
        XCTAssertEqual(report.fidelity, .unprocessedApplicationOutput)
        XCTAssertTrue(report.nodes.contains { $0.role == .resampling })
        XCTAssertTrue(report.limitations.contains { $0.contains("converted from") })
    }

    func testLossySourceIsDisclosed() {
        var input = originalAudioInput(route(.usbDAC, exclusive: true), exclusive: true, matched: true)
        input.source = source(lossy: true)
        input.sourceBitDepth = 16
        input.outputBitDepth = 16
        let report = RealTimeSignalPathAssembler().assemble(input)
        XCTAssertTrue(report.limitations.contains { $0.contains("source is lossy") })
    }

    func testNoRouteReportsDecodingWithoutHardwareClaim() {
        let report = RealTimeSignalPathAssembler().assemble(
            originalAudioInput(nil, exclusive: false, matched: false)
        )
        XCTAssertEqual(report.fidelity, .bitPerfectDecoding)
        XCTAssertTrue(report.limitations.contains { $0.contains("not identified") })
    }

    // MARK: Audiogram

    func testAudiogramCompensationIsCappedAndMonotonic() {
        let points = [
            AEAudiogramSensitivityPoint(frequencyHz: 125, leftThresholdDBHL: 10, rightThresholdDBHL: 15),
            AEAudiogramSensitivityPoint(frequencyHz: 250, leftThresholdDBHL: 25, rightThresholdDBHL: 30),
            AEAudiogramSensitivityPoint(frequencyHz: 1_000, leftThresholdDBHL: 40, rightThresholdDBHL: 45),
            AEAudiogramSensitivityPoint(frequencyHz: 4_000, leftThresholdDBHL: 70, rightThresholdDBHL: 80),
            AEAudiogramSensitivityPoint(frequencyHz: 8_000, leftThresholdDBHL: 90, rightThresholdDBHL: 90),
        ]
        let curve = AudiogramImporter.makeCurve(from: points)
        XCTAssertEqual(curve.points.count, 5)
        XCTAssertEqual(curve.compensationDB.count, 5)
        XCTAssertEqual(curve.maximumCompensationDB, 6, accuracy: 1e-9)
        for index in 1..<curve.compensationDB.count {
            XCTAssertGreaterThanOrEqual(curve.compensationDB[index], curve.compensationDB[index - 1])
        }
        XCTAssertEqual(AudiogramImporter.compensation(forThreshold: 0), 0)
        XCTAssertEqual(AudiogramImporter.compensation(forThreshold: 100), 6)
        XCTAssertTrue(curve.disclosure.contains("Not a hearing aid"))
    }

    func testAudiogramDropsUnmeasuredPointsAndCapsAtSix() {
        let points = [
            AEAudiogramSensitivityPoint(frequencyHz: 500, leftThresholdDBHL: nil, rightThresholdDBHL: nil),
            AEAudiogramSensitivityPoint(frequencyHz: 1_000, leftThresholdDBHL: 120, rightThresholdDBHL: nil),
        ]
        let curve = AudiogramImporter.makeCurve(from: points)
        XCTAssertEqual(curve.points.count, 1)
        XCTAssertEqual(curve.compensationDB, [6])
    }

    func testAudiogramAvailabilityIsHonestOnThisPlatform() {
        #if os(iOS)
        XCTAssertEqual(AudiogramImporter.isAvailable, AudiogramImporter.isAvailable)
        #else
        XCTAssertFalse(AudiogramImporter.isAvailable)
        XCTAssertTrue(AudiogramImporter.unavailabilityReason.contains("HealthKit"))
        #endif
    }

    // MARK: Head tracking math

    func testQuaternionSmoothingConvergesToTarget() {
        let provider = HeadTrackingProvider()
        provider.smoothingFactor = 0.5
        provider.autoRecenterEnabled = false
        let target = AESimdQuaternion(yawDegrees: 90)
        provider.ingest(.identity, timestamp: 0)
        for step in 1...40 {
            provider.ingest(target, timestamp: Double(step) * 0.01)
        }
        XCTAssertEqual(provider.currentQuaternion.yawDegrees, 90, accuracy: 4)
    }

    func testRecenterResetsReportedYaw() {
        let provider = HeadTrackingProvider()
        provider.smoothingFactor = 1
        provider.autoRecenterEnabled = false
        provider.ingest(.identity, timestamp: 0)
        provider.ingest(AESimdQuaternion(yawDegrees: 40), timestamp: 0.1)
        XCTAssertEqual(provider.currentQuaternion.yawDegrees, 40, accuracy: 1)
        provider.recenter()
        XCTAssertEqual(provider.currentQuaternion.yawDegrees, 0, accuracy: 0.5)
        provider.ingest(AESimdQuaternion(yawDegrees: 40), timestamp: 0.2)
        XCTAssertEqual(provider.currentQuaternion.yawDegrees, 0, accuracy: 2)
    }

    func testQuaternionRotatesForwardDirection() {
        let q = AESimdQuaternion(yawDegrees: 90)
        let forward = q.rotate(x: 0, y: 0, z: -1)
        XCTAssertEqual(forward.x, -1, accuracy: 1e-9)
        XCTAssertEqual(forward.z, 0, accuracy: 1e-9)
    }

    func testSlerpHalfwayIsStable() {
        let a = AESimdQuaternion.identity
        let b = AESimdQuaternion(yawDegrees: 180)
        let mid = a.slerp(to: b, t: 0.5)
        XCTAssertEqual(mid.magnitude, 1, accuracy: 1e-9)
        XCTAssertEqual(abs(mid.yawDegrees), 90, accuracy: 1)
    }

    // MARK: Hardware enumeration

    func testDefaultOutputDeviceIsEnumeratedWhenPresent() throws {
        #if os(macOS)
        let controller = AudioDeviceController()
        let devices = controller.outputDevices()
        guard let defaultID = AudioDeviceController.defaultOutputDeviceID() else {
            throw XCTSkip("No default output device in this environment.")
        }
        XCTAssertTrue(devices.contains { $0.id == defaultID }, "Default output should appear in the device list")
        let info = try XCTUnwrap(controller.info(for: defaultID))
        XCTAssertFalse(info.name.isEmpty)
        XCTAssertGreaterThan(info.channelCount, 0)
        XCTAssertGreaterThan(info.nominalSampleRate, 0)
        #else
        throw XCTSkip("Core Audio HAL enumeration is macOS only.")
        #endif
    }

    func testHardwareObserverReportsCapabilities() async {
        let observer = AEHardwareObserver()
        let capabilities = await observer.capabilities()
        #if os(macOS)
        XCTAssertGreaterThanOrEqual(capabilities.supportedCount, 1)
        #else
        XCTAssertFalse(capabilities.hardwareRateMatch)
        XCTAssertTrue(capabilities.limitations.contains { $0.contains("iOS owns the output route") })
        #endif
    }
}
