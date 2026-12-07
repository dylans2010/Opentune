import AEFoundation
import CAEDSP
import XCTest
@testable import AEDSP

final class AEDSPEngineTests: XCTestCase {

    private func stereoInput(sineFrequency: Double = 440, frames: Int, amplitude: Double = 0.4) -> AEFloatPCM {
        let format = AEAudioFormat(sampleRate: 48_000, sampleFormat: .float32, channelLayout: .stereo)
        let plane = (0..<frames).map { index in
            Float(amplitude * sin(2 * Double.pi * sineFrequency * Double(index) / 48_000))
        }
        return AEFloatPCM(format: format, channels: [plane, plane])
    }

    private func processBlock(_ graph: CompiledRenderGraph, _ input: AEFloatPCM) -> [[Double]]? {
        let frames = graph.maximumBlockFrames
        let channels = input.channelCount
        let inStorage = (0..<channels).map { _ in UnsafeMutablePointer<Double>.allocate(capacity: frames) }
        let outStorage = (0..<channels).map { _ in UnsafeMutablePointer<Double>.allocate(capacity: frames) }
        defer {
            for pointer in inStorage { pointer.deallocate() }
            for pointer in outStorage { pointer.deallocate() }
        }
        for channel in 0..<channels {
            for frame in 0..<frames {
                inStorage[channel][frame] = Double(input.channels[channel][frame])
            }
            outStorage[channel].initialize(repeating: 0, count: frames)
        }
        let inOptionals: [UnsafePointer<Double>?] = inStorage.map { UnsafePointer($0) }
        var outOptionals: [UnsafeMutablePointer<Double>?] = outStorage.map { $0 }
        let ok = inOptionals.withUnsafeBufferPointer { inputBuffer in
            outOptionals.withUnsafeMutableBufferPointer { outputBuffer in
                graph.process(
                    input: inputBuffer.baseAddress!,
                    output: outputBuffer.baseAddress!,
                    frames: frames
                )
            }
        }
        guard ok else { return nil }
        return (0..<channels).map { channel in
            (0..<frames).map { Double(outStorage[channel][$0]) }
        }
    }

    func testRuntimeBypassIsBitExact() throws {
        let node = AENodeDescriptor(
            id: 1,
            name: "EQ",
            kind: .biquadCascade,
            eqBands: [AEEQBand(type: .peaking, frequency: 440, gainDB: 12, q: 1)]
        )
        let description = AERenderGraphDescription.linearChain(sampleRate: 48_000, nodes: [node])
        let graph = try AERenderGraphCompiler.compile(description)
        let input = stereoInput(frames: 256)

        let boosted = try XCTUnwrap(processBlock(graph, input))
        XCTAssertNotEqual(boosted[0], input.channels[0].map(Double.init))

        graph.setBypass(true, nodeID: 1)
        XCTAssertTrue(graph.isBypassed(nodeID: 1))
        let bypassed = try XCTUnwrap(processBlock(graph, input))
        XCTAssertEqual(bypassed[0], input.channels[0].map(Double.init))
        XCTAssertEqual(graph.activeNodeCount, 0)
    }

    func testLimiterCeilingThroughGraph() throws {
        let node = AENodeDescriptor(
            id: 1,
            name: "Limiter",
            kind: .limiter,
            limiter: AELimiterConfiguration(ceilingDBTP: -6, lookaheadMilliseconds: 3, releaseMilliseconds: 100)
        )
        let description = AERenderGraphDescription.linearChain(sampleRate: 48_000, nodes: [node])
        let graph = try AERenderGraphCompiler.compile(description)
        let frames = graph.maximumBlockFrames
        let format = AEAudioFormat(sampleRate: 48_000, sampleFormat: .float32, channelLayout: .stereo)
        let loud = [Float](repeating: 0.95, count: frames)
        let input = AEFloatPCM(format: format, channels: [loud, loud])

        var peak: Double = 0
        for _ in 0..<8 {
            guard let output = processBlock(graph, input) else { return XCTFail("graph rejected the block") }
            peak = max(peak, output[0].map(abs).max() ?? 0)
        }
        let ceiling = pow(10, -6.0 / 20)
        XCTAssertLessThanOrEqual(peak, ceiling * 1.0001)
    }

    func testRepeatedProcessingStaysFinite() throws {
        let node = AENodeDescriptor(
            id: 1,
            name: "Shelf",
            kind: .biquadCascade,
            eqBands: [AEEQBand(type: .highShelf, frequency: 8_000, gainDB: -4, q: 0.7)]
        )
        let graph = try AERenderGraphCompiler.compile(
            AERenderGraphDescription.linearChain(sampleRate: 48_000, nodes: [node])
        )
        let input = stereoInput(frames: 256)
        for _ in 0..<200 {
            let output = try XCTUnwrap(processBlock(graph, input))
            XCTAssertTrue(output.flatMap { $0 }.allSatisfy(\.isFinite))
        }
    }

    func testCrossoverReconstructsBroadbandSignal() throws {
        let node = AENodeDescriptor(
            id: 1,
            name: "Crossover",
            kind: .crossover4,
            crossover: AECrossoverParameters(
                lowFrequency: 180,
                midFrequency: 1_200,
                highFrequency: 6_000,
                order: 4,
                bandGainsDB: [0, 0, 0, 0]
            )
        )
        let description = AERenderGraphDescription(
            sampleRate: 48_000,
            maximumBlockFrames: 1_024,
            nodes: [node],
            edges: [
                AEGraphEdge(from: .input, to: .node(1)),
                AEGraphEdge(from: .node(1), to: .output),
            ]
        )
        let graph = try AERenderGraphCompiler.compile(description)
        let input = stereoInput(sineFrequency: 500, frames: 1_024)
        var output: [[Double]] = []
        for _ in 0..<4 {
            output = try XCTUnwrap(processBlock(graph, input))
        }
        let inputRMS = rms(input.channels[0].map(Double.init), 200, 1_024)
        let outputRMS = rms(output[0], 200, 1_024)
        XCTAssertEqual(outputRMS / max(inputRMS, 1e-9), 1.0, accuracy: 0.12)
    }

    func testSnapshotPublisherSwapsGraphsAtomically() throws {
        let first = try AERenderGraphCompiler.compile(
            AERenderGraphDescription.linearChain(
                sampleRate: 48_000,
                nodes: [AENodeDescriptor(id: 1, name: "Gain", kind: .gain, gainDB: 0)]
            )
        )
        let second = try AERenderGraphCompiler.compile(
            AERenderGraphDescription.linearChain(
                sampleRate: 48_000,
                nodes: [
                    AENodeDescriptor(
                        id: 1,
                        name: "Limiter",
                        kind: .limiter,
                        limiter: AELimiterConfiguration(ceilingDBTP: -1, lookaheadMilliseconds: 3)
                    )
                ]
            )
        )
        let publisher = AEGraphSnapshotPublisher(initial: first)
        XCTAssertEqual(publisher.acquire()?.totalLatency, first.totalLatency)
        let generation = publisher.publishedGeneration

        publisher.publish(second)
        XCTAssertEqual(publisher.acquire()?.totalLatency, second.totalLatency)
        XCTAssertGreaterThan(publisher.publishedGeneration, generation)
    }

    private func rms(_ samples: [Double], _ from: Int, _ to: Int) -> Double {
        let start = max(0, min(from, samples.count))
        let end = max(start, min(to, samples.count))
        guard end > start else { return 0 }
        var sum = 0.0
        for index in start..<end { sum += samples[index] * samples[index] }
        return (sum / Double(end - start)).squareRoot()
    }
}
