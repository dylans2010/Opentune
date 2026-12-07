import XCTest
import Foundation
import AEFoundation
import AEFormat
import AESpatial
import CAEDSP

final class CoordinateTests: XCTestCase {
    func testSphericalCartesianRoundTrips() throws {
        for azimuth in [-179.5, -90, -45, 0, 30, 90, 179.0] {
            for elevation in [-90.0, -60, -20, 0, 25, 60, 90] {
                for distance in [0.1, 1.0, 7.5, 50.0] {
                    let spherical = AESphericalPosition(
                        azimuthDegrees: azimuth,
                        elevationDegrees: elevation,
                        distanceMeters: distance
                    )
                    let cartesian = AECoordinates.cartesian(from: spherical)
                    let restored = AECoordinates.spherical(from: cartesian)
                    let restoredCartesian = AECoordinates.cartesian(from: restored)
                    XCTAssertEqual(restoredCartesian.x, cartesian.x, accuracy: 1e-9)
                    XCTAssertEqual(restoredCartesian.y, cartesian.y, accuracy: 1e-9)
                    XCTAssertEqual(restoredCartesian.z, cartesian.z, accuracy: 1e-9)
                    XCTAssertEqual(restored.distanceMeters, distance, accuracy: 1e-9)
                }
            }
        }
    }

    func testFrontRightUpConventions() {
        let front = AECoordinates.cartesian(from: AESphericalPosition(azimuthDegrees: 0, distanceMeters: 1))
        XCTAssertEqual(front.x, 0, accuracy: 1e-12)
        XCTAssertEqual(front.z, -1, accuracy: 1e-12)

        let right = AECoordinates.cartesian(from: AESphericalPosition(azimuthDegrees: 90, distanceMeters: 1))
        XCTAssertEqual(right.x, 1, accuracy: 1e-12)

        let up = AECoordinates.cartesian(from: AESphericalPosition(azimuthDegrees: 0, elevationDegrees: 90, distanceMeters: 1))
        XCTAssertEqual(up.y, 1, accuracy: 1e-12)
    }

    func testAngleWrap() {
        XCTAssertEqual(AECoordinates.wrapDegrees(190), -170, accuracy: 1e-12)
        XCTAssertEqual(AECoordinates.wrapDegrees(-190), 170, accuracy: 1e-12)
        XCTAssertEqual(AECoordinates.wrapDegrees(540), 180, accuracy: 1e-12)
        XCTAssertEqual(AECoordinates.wrapDegrees(-180), 180, accuracy: 1e-12)
    }

    func testDistanceModelRollsOffAndClamps() {
        let model = AEDistanceModel(referenceDistanceMeters: 1, nearFieldStrength: 0)
        XCTAssertEqual(model.gainDB(atDistance: 1), 0, accuracy: 1e-9)
        XCTAssertEqual(model.gainDB(atDistance: 10), -20, accuracy: 1e-9)
        XCTAssertEqual(model.gainDB(atDistance: 100), model.gainDB(atDistance: 50), accuracy: 1e-9)
    }
}

final class SceneTests: XCTestCase {
    func testDuplicateObjectIDsAreRejected() {
        let scene = AESceneGraph(objects: [
            AESpatialObject(id: 1, position: AESphericalPosition(azimuthDegrees: 0)),
            AESpatialObject(id: 1, position: AESphericalPosition(azimuthDegrees: 30)),
        ])
        XCTAssertThrowsError(try scene.validated())
    }

    func testAutomationForUnknownObjectIsRejected() {
        let scene = AESceneGraph(
            objects: [AESpatialObject(id: 1, position: AESphericalPosition(azimuthDegrees: 0))],
            automation: [AEObjectAutomation(objectID: 2, keyframes: [
                AEObjectKeyframe(tick: 0, azimuthDegrees: 0, elevationDegrees: 0),
            ])]
        )
        XCTAssertThrowsError(try scene.validated())
    }

    func testObjectFoldPreservesEnergy() async throws {
        // Eight evenly spaced directions make the cross terms cancel in the HOA sum, so the folded
        // bed energy can be compared with the individual object energies exactly.
        let objects = (0..<8).map { index in
            AESpatialObject(
                id: UInt16(index),
                position: AESphericalPosition(azimuthDegrees: Double(index) * 45, elevationDegrees: 0, distanceMeters: 1),
                priority: 10
            )
        }
        let scene = AESceneGraph(objects: objects, bedOrder: 2)
        let plan = AEObjectPrioritiser.plan(for: scene, maximumDiscreteObjects: 0)
        XCTAssertTrue(plan.discreteObjects.isEmpty)
        XCTAssertEqual(plan.foldedObjects.count, 8)

        // Render through the engine: folding must keep the summed bed energy equal to the energy
        // of rendering every object discretely.
        let frames = 256
        let source = [Float](repeating: 0.5, count: frames)
        let pcm = AEFloatPCM(
            format: AEAudioFormat(sampleRate: 48_000, sampleFormat: .float32, channelLayout: .mono),
            channels: [source]
        )
        let engine = AESpatialEngine(configuration: AESpatialConfiguration(order: 2, maximumDiscreteObjects: 0))
        let folded = try await engine.render(scene: scene, pcm: pcm, order: 2)
        let foldedEnergy = folded.channels.reduce(0.0) { total, channel in
            total + channel.reduce(0.0) { $0 + Double($1) * Double($1) }
        }
        let expected = Double(objects.count) * Double(frames) * 0.25
        let differenceDB = abs(10 * log10(foldedEnergy / expected))
        XCTAssertLessThan(differenceDB, 0.1)
    }

    func testPrioritiserKeepsNonFoldableObjects() {
        let objects = [
            AESpatialObject(id: 1, position: AESphericalPosition(azimuthDegrees: 0), priority: 1, isFoldable: false),
            AESpatialObject(id: 2, position: AESphericalPosition(azimuthDegrees: 10), priority: 200),
            AESpatialObject(id: 3, position: AESphericalPosition(azimuthDegrees: 20), priority: 100),
        ]
        let plan = AEObjectPrioritiser.plan(for: AESceneGraph(objects: objects), maximumDiscreteObjects: 1)
        XCTAssertTrue(plan.discreteObjects.contains { $0.id == 1 })
        XCTAssertTrue(plan.discreteObjects.contains { $0.id == 2 })
        XCTAssertTrue(plan.foldedObjects.contains { $0.id == 3 })
    }
}

final class AutomationTests: XCTestCase {
    private func keyframe(_ tick: Int64, az: Float, el: Float = 0, distance: Float = 1, gain: Float = 0,
                          spread: Float = 0, curve: AEInterpolationCurve) -> AEObjectKeyframe {
        AEObjectKeyframe(
            tick: tick,
            azimuthDegrees: az,
            elevationDegrees: el,
            distanceMeters: distance,
            spreadDegrees: spread,
            gainDB: gain,
            curve: curve
        )
    }

    func testLinearInterpolation() {
        let track = AEObjectAutomation(objectID: 1, keyframes: [
            keyframe(0, az: 0, el: 0, distance: 1, gain: 0, curve: .linear),
            keyframe(1_000, az: 90, el: 30, distance: 3, gain: 6, curve: .linear),
        ])
        let evaluator = AETimelineEvaluator(tracks: [track])
        let state = evaluator.state(objectID: 1, tick: 500)
        XCTAssertEqual(state?.position.azimuthDegrees ?? 0, 45, accuracy: 1e-9)
        XCTAssertEqual(state?.position.elevationDegrees ?? 0, 15, accuracy: 1e-9)
        XCTAssertEqual(state?.position.distanceMeters ?? 0, 2, accuracy: 1e-9)
        XCTAssertEqual(state?.gainDB ?? 0, 3, accuracy: 1e-9)
    }

    func testCubicHermiteMatchesAnalyticMidpoint() {
        // Uniform keyframes 0, 0, 10, 10 with Catmull-Rom tangents give exactly 5 at the midpoint.
        let track = AEObjectAutomation(objectID: 1, keyframes: [
            keyframe(0, az: 0, curve: .cubicHermite),
            keyframe(1_000, az: 0, curve: .cubicHermite),
            keyframe(2_000, az: 10, curve: .cubicHermite),
            keyframe(3_000, az: 10, curve: .cubicHermite),
        ])
        let evaluator = AETimelineEvaluator(tracks: [track])
        let state = evaluator.state(objectID: 1, tick: 1_500)
        XCTAssertEqual(state?.position.azimuthDegrees ?? -1, 5, accuracy: 1e-9)
    }

    func testStepHoldsPreviousValue() {
        let track = AEObjectAutomation(objectID: 1, keyframes: [
            keyframe(0, az: 10, gain: -3, curve: .step),
            keyframe(1_000, az: 40, gain: 3, curve: .step),
        ])
        let evaluator = AETimelineEvaluator(tracks: [track])
        let state = evaluator.state(objectID: 1, tick: 900)
        XCTAssertEqual(state?.position.azimuthDegrees ?? 0, 10, accuracy: 1e-9)
        XCTAssertEqual(state?.gainDB ?? 0, -3, accuracy: 1e-9)
    }

    func testSlerpMovesAlongShortestArc() {
        let track = AEObjectAutomation(objectID: 1, keyframes: [
            keyframe(0, az: -45, curve: .slerp),
            keyframe(1_000, az: 45, curve: .slerp),
        ])
        let evaluator = AETimelineEvaluator(tracks: [track])
        let state = evaluator.state(objectID: 1, tick: 500)
        XCTAssertEqual(state?.position.azimuthDegrees ?? -1, 0, accuracy: 1e-6)
    }

    func testQuaternionSlerpHalfAngle() {
        let start = AEQuaternion(yawDegrees: 0, pitchDegrees: 0, rollDegrees: 0)
        let end = AEQuaternion(yawDegrees: 90, pitchDegrees: 0, rollDegrees: 0)
        let middle = start.slerp(to: end, t: 0.5)
        let expected = AEQuaternion(yawDegrees: 45, pitchDegrees: 0, rollDegrees: 0)
        XCTAssertEqual(abs(middle.dot(expected)), 1, accuracy: 1e-12)
    }

    func testOTMLBinaryRoundTrip() throws {
        let tracks = [
            AEObjectAutomation(objectID: 3, keyframes: [
                keyframe(0, az: -20, el: 5, distance: 2, gain: -1.5, spread: 10, curve: .linear),
                keyframe(2_000, az: 60, el: 15, distance: 4, gain: 2.5, spread: 40, curve: .cubicHermite),
            ]),
        ]
        let encoder = AETimelineEvaluator(tracks: tracks)
        let data = try encoder.encodeOTML()
        let decoded = try AETimelineEvaluator.decodeOTML(data)
        XCTAssertEqual(decoded, tracks)
    }
}

final class SOFATests: XCTestCase {
    func testHandBuiltFixtureLoads() throws {
        var builder = SOFAFixtureBuilder(directions: 4, taps: 8, sampleRate: 48_000)
        let data = builder.build()
        let set = try SOFADatasetLoader.load(data: data)
        XCTAssertEqual(set.sampleRate, 48_000)
        XCTAssertEqual(set.directionCount, 4)
        XCTAssertEqual(set.taps, 8)
        XCTAssertTrue(set.provenance.isMeasured)
        XCTAssertEqual(set.directions[0].azimuthDegrees, 0, accuracy: 1e-9)
        // SOFA azimuth +90 (counter-clockwise) becomes −90 in the SDK's +right convention.
        XCTAssertEqual(set.directions[1].azimuthDegrees, -90, accuracy: 1e-9)
        XCTAssertEqual(set.directions[1].elevationDegrees, 0, accuracy: 1e-9)
        XCTAssertEqual(set.directions[3].elevationDegrees, 90, accuracy: 1e-9)
        XCTAssertEqual(set.hrir(directionIndex: 0, ear: 0).first ?? 0, 0.5, accuracy: 1e-6)
        XCTAssertEqual(set.hrir(directionIndex: 0, ear: 1).first ?? 0, 0.6, accuracy: 1e-6)
    }

    func testTruncatedFileIsRejected() {
        var builder = SOFAFixtureBuilder(directions: 4, taps: 8)
        let data = builder.build()
        for length in stride(from: 0, to: min(data.count, 400), by: 16) {
            XCTAssertThrowsError(try SOFADatasetLoader.load(data: data.prefix(length)), "length \(length)")
        }
    }

    func testMalformedChunkedLayoutIsRejected() {
        // The synthetic builder writes a deliberately incomplete chunk layout (no B-tree), so the
        // reader must refuse it. A real libhdf5 chunked file is covered by HDF5ChunkedTests.
        var builder = SOFAFixtureBuilder(directions: 4, taps: 8, chunkedIRLayout: true)
        let data = builder.build()
        XCTAssertThrowsError(try SOFADatasetLoader.load(data: data)) { error in
            let aeError = error as? AEError
            XCTAssertNotNil(aeError)
            XCTAssertTrue(
                aeError?.message.contains("chunk") == true || aeError?.code == .malformedContainer,
                "Unexpected error: \(aeError?.message ?? "none")"
            )
        }
    }

    func testNonHDF5InputIsRejected() {
        XCTAssertThrowsError(try SOFADatasetLoader.load(data: Data(repeating: 0, count: 200)))
    }
}

final class HRTFTests: XCTestCase {
    func testProceduralITDMatchesWoodworth() throws {
        let provider = AEProceduralHRTFProvider(sampleRate: 48_000, taps: 512)
        let directions = [
            AESphericalPosition(azimuthDegrees: 90),
            AESphericalPosition(azimuthDegrees: -90),
            AESphericalPosition(azimuthDegrees: 45),
        ]
        let set = try provider.makeHRIRSet(directions: directions)
        for (index, direction) in directions.enumerated() {
            let left = Array(set.hrir(directionIndex: index, ear: 0)).map(Double.init)
            let right = Array(set.hrir(directionIndex: index, ear: 1)).map(Double.init)
            let measuredITD = Self.itdFromCrossCorrelation(left: left, right: right, sampleRate: 48_000)
            let expected = AEProceduralHRTFProvider.woodworthITD(azimuthDegrees: direction.azimuthDegrees)
            XCTAssertEqual(abs(measuredITD), expected, accuracy: 10e-6, "Azimuth \(direction.azimuthDegrees)")
        }
    }

    func testProceduralSetIsExplicitlySynthetic() throws {
        let set = try AEProceduralHRTFProvider(taps: 128).makeHRIRSet()
        XCTAssertFalse(set.provenance.isMeasured)
        XCTAssertEqual(set.provenance, .syntheticSphericalHead)
    }

    func testITDScalingChangesDelayLinearly() throws {
        let provider = AEProceduralHRTFProvider(sampleRate: 48_000, taps: 512)
        let set = try provider.makeHRIRSet(directions: [AESphericalPosition(azimuthDegrees: 90)])
        let scaler = AEITDAnthropometricScaler(headRadiusMeters: 0.0875 * 1.2)
        let scaled = try scaler.scaled(set)
        let original = Self.itdFromCrossCorrelation(
            left: Array(set.hrir(directionIndex: 0, ear: 0)).map(Double.init),
            right: Array(set.hrir(directionIndex: 0, ear: 1)).map(Double.init),
            sampleRate: 48_000
        )
        let modified = Self.itdFromCrossCorrelation(
            left: Array(scaled.hrir(directionIndex: 0, ear: 0)).map(Double.init),
            right: Array(scaled.hrir(directionIndex: 0, ear: 1)).map(Double.init),
            sampleRate: 48_000
        )
        XCTAssertEqual(abs(modified) / max(abs(original), 1e-9), 1.2, accuracy: 0.06)
    }

    func testMagLSFrontalResponseHasNoDeepCombNotch() throws {
        // Delay-only HRIRs isolate the decoder: any narrow notch here would be comb filtering from
        // the ambisonic decode rather than a feature of a measured pinna response.
        let directions = AEProceduralHRTFProvider.defaultDirections(azimuthStep: 30)
        let taps = 256
        var impulseResponses = [Float](repeating: 0, count: directions.count * 2 * taps)
        for (index, direction) in directions.enumerated() {
            let itd = AEProceduralHRTFProvider.woodworthITD(azimuthDegrees: direction.azimuthDegrees)
            let delaySamples = Int((itd * 48_000).rounded())
            let ipsilateral = direction.azimuthDegrees >= 0 ? 1 : 0
            for ear in 0..<2 {
                let delay = ear == ipsilateral ? 0 : delaySamples
                let base = (index * 2 + ear) * taps
                impulseResponses[base + min(delay, taps - 1)] = 1
            }
        }
        let set = try AEHRIRSet(
            provenance: .syntheticSphericalHead,
            sampleRate: 48_000,
            directions: directions,
            taps: taps,
            impulseResponses: impulseResponses
        )
        let bank = try AEBinauralBankCompiler().compile(hrtf: set, order: 1, filterTaps: 256)
        let response = try bank.response(azimuthDegrees: 0, elevationDegrees: 0, fftSize: 1_024)
        let average = zip(response[0], response[1]).map { ($0 + $1) * 0.5 }
        let rate = 48_000.0
        let binCount = average.count
        let bandEdges = stride(from: 0.0, through: rate / 2, by: rate / 2 / Double(binCount - 1)).map { $0 }

        var smoothed: [(frequency: Double, level: Double)] = []
        let centers: [Double] = [2_000, 2_500, 3_150, 4_000, 5_000, 6_300, 8_000]
        for center in centers {
            let low = center / 1.26
            let high = center * 1.26
            var energy = 0.0
            for bin in 0..<binCount where bandEdges[bin] >= low && bandEdges[bin] <= high {
                energy += average[bin] * average[bin]
            }
            smoothed.append((center, 10 * log10(max(energy, 1e-20))))
        }
        let median = smoothed.map(\.level).sorted()[smoothed.count / 2]
        let deepest = smoothed.map { median - $0.level }.max() ?? 0
        XCTAssertLessThan(deepest, 6, "Smoothed frontal response dips \(deepest) dB")
        XCTAssertEqual(smoothed.count, centers.count)
    }

    func testBinauralBankRejectsTooFewDirections() throws {
        let set = try AEHRIRSet(
            provenance: .syntheticSphericalHead,
            sampleRate: 48_000,
            directions: [AESphericalPosition(azimuthDegrees: 0)],
            taps: 32,
            impulseResponses: [Float](repeating: 0, count: 2 * 32)
        )
        XCTAssertThrowsError(try AEBinauralBankCompiler().compile(hrtf: set, order: 2, filterTaps: 32))
    }

    // MARK: Helpers

    /// Cross-correlation lag measurement with parabolic interpolation.
    static func itdFromCrossCorrelation(left: [Double], right: [Double], sampleRate: Double) -> Double {
        let count = min(left.count, right.count)
        guard count > 4 else { return 0 }
        var bestLag = 0
        var best = -Double.infinity
        var correlations = [Double](repeating: 0, count: 2 * count)
        for lag in (-count + 1)..<count {
            var sum = 0.0
            for index in 0..<count {
                let other = index + lag
                if other >= 0, other < count { sum += left[index] * right[other] }
            }
            correlations[lag + count - 1] = sum
            if sum > best {
                best = sum
                bestLag = lag
            }
        }
        let arrayIndex = bestLag + count - 1
        var refined = Double(bestLag)
        if arrayIndex > 0, arrayIndex + 1 < correlations.count {
            let a = correlations[arrayIndex - 1]
            let b = correlations[arrayIndex]
            let c = correlations[arrayIndex + 1]
            let denominator = a - 2 * b + c
            if abs(denominator) > 1e-18 {
                refined += 0.5 * (a - c) / denominator
            }
        }
        // Positive lag means the right channel is earlier; report a signed ITD.
        return -refined / sampleRate
    }
}

final class ImmersiveTests: XCTestCase {
    func testHoaRotationPreservesEnergy() async throws {
        let frames = 64
        let order = 2
        let channels = 9
        var generator = AEXorShift64(seed: 0x1234)
        let input = AEFloatPCM(
            format: AEAudioFormat(sampleRate: 48_000, sampleFormat: .float32, channelLayout: .ambisonic(order: order)),
            channels: (0..<channels).map { _ in
                (0..<frames).map { _ in generator.nextUnitFloat() * 2 - 1 }
            }
        )
        let engine = AESpatialEngine()
        var generator2 = AEXorShift64(seed: 99)
        for _ in 0..<100 {
            let yaw = Double(generator2.next() % 360) - 180
            let pitch = Double(generator2.next() % 120) - 60
            let roll = Double(generator2.next() % 120) - 60
            let rotated = try await engine.rotate(soundfield: input, yaw: yaw, pitch: pitch, roll: roll)
            let inputEnergy = energy(input)
            let rotatedEnergy = energy(rotated)
            let difference = abs(10 * log10(max(rotatedEnergy, 1e-20) / max(inputEnergy, 1e-20)))
            XCTAssertLessThan(difference, 0.01, "Rotation \(yaw)/\(pitch)/\(roll)")
        }
    }

    func testAllRADPlacesEnergyAtSourceDirection() async throws {
        let order = 1
        var sh = [Double](repeating: 0, count: 4)
        ae_hoa_encode(Int32(order), 30, 0, 0, &sh)
        let soundfield = AEFloatPCM(
            format: AEAudioFormat(sampleRate: 48_000, sampleFormat: .float32, channelLayout: .ambisonic(order: order)),
            channels: sh.map { [Float($0)] }
        )
        let engine = AESpatialEngine()
        let speakers = [
            AESpeaker(id: 0, name: "L", position: AESphericalPosition(azimuthDegrees: -90, distanceMeters: 2)),
            AESpeaker(id: 1, name: "R", position: AESphericalPosition(azimuthDegrees: 30, distanceMeters: 2)),
            AESpeaker(id: 2, name: "C", position: AESphericalPosition(azimuthDegrees: 0, distanceMeters: 2)),
        ]
        let decoded = try await engine.decodeAllRAD(soundfield: soundfield, speakers: speakers, order: order)
        let levels = decoded.channels.map { abs($0[0]) }
        XCTAssertEqual(levels.firstIndex(of: levels.max() ?? 0), 1)
    }

    func testSceneRenderAccumulatesObjects() async throws {
        let scene = AESceneGraph(objects: [
            AESpatialObject(id: 1, position: AESphericalPosition(azimuthDegrees: 0, distanceMeters: 1), gainDB: -6),
        ], bedOrder: 1)
        let pcm = AEFloatPCM.silence(
            format: AEAudioFormat(sampleRate: 48_000, sampleFormat: .float32, channelLayout: .mono),
            frames: 64
        )
        var channels = pcm.channels
        channels[0] = [Float](repeating: 0.5, count: 64)
        let engine = AESpatialEngine(configuration: AESpatialConfiguration(order: 1))
        let rendered = try await engine.render(scene: scene, pcm: AEFloatPCM(format: pcm.format, channels: channels), order: 1)
        XCTAssertEqual(rendered.channelCount, 4)
        XCTAssertEqual(rendered.frameCount, 64)
        // W carries the omni component: 0.5 · 10^(−6/20) at 1 m reference distance.
        XCTAssertEqual(rendered.channels[0][0], 0.5 * pow(10, -6.0 / 20), accuracy: 1e-5)
    }

    private func energy(_ pcm: AEFloatPCM) -> Double {
        pcm.channels.reduce(0) { total, channel in
            total + channel.reduce(0) { $0 + Double($1) * Double($1) }
        }
    }
}

final class UpmixTests: XCTestCase {
    func testMonoInputStaysMonoCompatible() throws {
        let sampleRate = 48_000.0
        let frames = 24_000
        let left = (0..<frames).map { Float(sin(2 * Double.pi * 440 * Double($0) / sampleRate) * 0.3) }
        let result = try AEStereoUpmixer(configuration: AEStereoUpmixConfiguration(fftSize: 2_048))
            .render(left: left, right: left, sampleRate: sampleRate, order: 2)
        XCTAssertGreaterThan(result.monoCorrelation, 0.95)
        XCTAssertLessThan(result.spectralDeviationDB, 0.5)
        XCTAssertGreaterThan(result.bassCoherence, 0.99)
        XCTAssertEqual(result.provenance, .immersiveStereo)
    }

    func testBassStaysCoherentInWidthyStereo() throws {
        let sampleRate = 48_000.0
        let frames = 12_000
        let bass = (0..<frames).map { Float(sin(2 * Double.pi * 60 * Double($0) / sampleRate) * 0.3) }
        let hautLeft = (0..<frames).map { Float(sin(2 * Double.pi * 3_000 * Double($0) / sampleRate) * 0.2) }
        let hautRight = (0..<frames).map { _ in Float(0) }
        let left = zip(bass, hautLeft).map { $0 + $1 }
        let right = zip(bass, hautRight).map { $0 + $1 }
        let result = try AEStereoUpmixer().render(left: left, right: right, sampleRate: sampleRate, order: 2)
        XCTAssertGreaterThan(result.bassCoherence, 0.95)
        XCTAssertGreaterThan(result.interChannelLevelDB.max() ?? 0, 6)
        XCTAssertEqual(result.interChannelPhaseRadians.count, result.interChannelLevelDB.count)
    }

    func testPerspectiveObjectCountIsBounded() throws {
        let configuration = AEStereoUpmixConfiguration(spatialIntensity: 2, heightIntensity: -1, maximumAmbientGain: 4)
        XCTAssertEqual(configuration.spatialIntensity, 1)
        XCTAssertEqual(configuration.heightIntensity, 0)
        XCTAssertEqual(configuration.maximumAmbientGain, 1)
    }
}

final class AcousticsTests: XCTestCase {
    func testFDNTailDecaysAndStaysFinite() throws {
        let engine = AERoomAcousticsEngine()
        let tail = try engine.renderLateTail(room: .concert, sampleRate: 48_000, seconds: 6)
        var maximum: Float = 0
        for channel in tail.channels {
            for sample in channel {
                XCTAssertTrue(sample.isFinite)
                maximum = max(maximum, abs(sample))
            }
        }
        XCTAssertGreaterThan(maximum, 0)
        XCTAssertLessThan(maximum, 8)
        let frames = tail.frameCount
        let head = tail.channels[0][(frames / 10)..<(frames / 10 + 2_000)]
        let tailEnd = tail.channels[0][(frames - 4_000)..<frames]
        let headEnergy = head.reduce(0.0) { $0 + Double($1) * Double($1) }
        let endEnergy = tailEnd.reduce(0.0) { $0 + Double($1) * Double($1) }
        XCTAssertGreaterThan(headEnergy, 1e-12)
        let decayDB = 10 * log10(max(endEnergy, 1e-20) / headEnergy)
        XCTAssertLessThan(decayDB, -20, "Tail did not decay (Δ \(decayDB) dB)")
    }

    func testImageSourceReflectionsAreOrdered() throws {
        let engine = AERoomAcousticsEngine()
        let reflections = try engine.earlyReflections(
            room: .studio,
            source: AEPosition3D(x: -2, y: 1.2, z: -3),
            listener: AEPosition3D(x: 0, y: 1.2, z: 0)
        )
        XCTAssertFalse(reflections.isEmpty)
        let delays = reflections.map(\.delaySeconds)
        XCTAssertEqual(delays, delays.sorted())
        XCTAssertTrue(reflections.allSatisfy { $0.gain.isFinite && $0.gain >= 0 })
    }

    func testOriginalRoomHasNoTail() {
        XCTAssertThrowsError(try AERoomAcousticsEngine().renderLateTail(room: .original, sampleRate: 48_000, seconds: 1))
    }
}

final class CalibrationTests: XCTestCase {
    func testRecommendationRequiresEvidence() throws {
        var session = AEPerceptualCalibrationSession(profileIDs: ["A", "B"], minimumTrialsForRecommendation: 6)
        XCTAssertNil(session.recommendedProfileID)
        for index in 0..<6 {
            var trial = AECalibrationTrial(
                axis: .frontBack,
                firstProfileID: "A",
                secondProfileID: "B"
            )
            try session.present(trial)
            try session.answer(trialID: trial.id, preferredProfileID: index < 5 ? "A" : "B")
            trial.preferredProfileID = "A"
        }
        XCTAssertEqual(session.recommendedProfileID, "A")
        XCTAssertEqual(session.scores["A"] ?? 0, 5.0 / 6.0, accuracy: 1e-9)
        XCTAssertEqual(session.answeredTrials.count, 6)
    }

    func testTrialsRejectUnknownProfiles() {
        var session = AEPerceptualCalibrationSession(profileIDs: ["A", "B"])
        XCTAssertThrowsError(try session.present(AECalibrationTrial(axis: .elevation, firstProfileID: "A", secondProfileID: "Z")))
        XCTAssertThrowsError(try session.present(AECalibrationTrial(axis: .elevation, firstProfileID: "A", secondProfileID: "A")))
    }
}
