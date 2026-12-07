import XCTest
import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import AEFoundation
import AEFormat
import AEIntelligence
import AEStreaming

final class StreamingTests: XCTestCase {

    // MARK: Fixtures

    private func makeContainer(packetCount: Int = 12, framesPerPacket: Int = 480) throws -> Data {
        let format = AEAudioFormat(
            sampleRate: 48_000,
            sampleFormat: .int24,
            channelLayout: .stereo,
            codec: "AELC"
        )
        let stream = AEStreamInfo(
            streamID: 1,
            role: .master,
            name: "Master",
            format: format,
            frameCount: UInt64(packetCount * framesPerPacket)
        )
        let provenance = AESourceProvenance(
            sourceContainer: "ae",
            sourceCodec: "AELC",
            sampleRate: 48_000,
            bitDepth: 24,
            channelCount: 2,
            isNativeContainer: true
        )
        var writer = AEContainerWriter(
            layoutProfile: .streamable,
            provenance: provenance,
            streams: [stream],
            includesMerkleIntegrity: true
        )
        for index in 0..<packetCount {
            var payload = AEBinaryWriter()
            for frame in 0..<framesPerPacket {
                let value = Int32((index * framesPerPacket + frame) % 4_096) - 2_048
                let unsigned = UInt32(bitPattern: value)
                payload.writeUInt8(UInt8(unsigned & 0xFF))
                payload.writeUInt8(UInt8((unsigned >> 8) & 0xFF))
                payload.writeUInt8(UInt8((unsigned >> 16) & 0xFF))
                _ = frame
            }
            try writer.addPacket(
                AEAudioPacket(
                    streamID: 1,
                    sampleStart: UInt64(index * framesPerPacket),
                    frameCount: UInt32(framesPerPacket),
                    data: payload.data
                )
            )
        }
        return try writer.encoded()
    }

    private func temporaryDirectory() throws -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("AEStreamingTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        return url
    }

    // MARK: Local source

    func testLocalSourceStreamsWholeFileByteForByte() async throws {
        let directory = try temporaryDirectory()
        let fileURL = directory.appendingPathComponent("fixture.ae")
        let container = try makeContainer()
        try container.write(to: fileURL)

        let source = AELocalFileSource(url: fileURL)
        XCTAssertEqual(source.contentLength, Int64(container.count))

        var assembled = Data()
        var offset: Int64 = 0
        while offset < Int64(container.count) {
            let end = min(Int64(container.count) - 1, offset + 4_096)
            assembled.append(try await source.read(range: offset...end))
            offset = end + 1
        }
        XCTAssertEqual(assembled, container)

        let reader = try AEContainerReader(data: assembled)
        XCTAssertEqual(reader.streams.count, 1)
        XCTAssertEqual(reader.packets(forStream: 1).count, 12)
    }

    // MARK: Jitter buffer

    func testJitterBufferIsBoundedAndCountsStarvation() throws {
        let buffer = AEAdaptiveJitterBuffer(maximumBytes: 64, maximumPackets: 32, minimumTargetDepth: 2)
        XCTAssertNil(buffer.dequeue(requireTargetDepth: false), "Empty buffer must report starvation")
        XCTAssertEqual(buffer.statistics().starvationEvents, 1)

        var accepted = 0
        for sequence in 0..<10 {
            let packet = AEJitterPacket(
                sequence: UInt64(sequence),
                mediaTimestampMicros: Int64(sequence) * 20_000,
                arrivalMicros: Int64(sequence) * 20_000 + Int64(sequence % 3) * 1_500,
                data: Data(repeating: UInt8(sequence), count: 32)
            )
            if buffer.enqueue(packet) { accepted += 1 }
        }
        XCTAssertEqual(accepted, 2, "Byte ceiling must cap the queue at two 32-byte packets")
        let statistics = buffer.statistics()
        XCTAssertLessThanOrEqual(statistics.bufferedBytes, 64)
        XCTAssertEqual(statistics.droppedOverflow, 8)
        XCTAssertEqual(statistics.currentDepth, 2)
        XCTAssertTrue(statistics.isStarving)

        let first = try XCTUnwrap(buffer.dequeue(requireTargetDepth: false))
        XCTAssertEqual(first.sequence, 0)
        XCTAssertEqual(buffer.statistics().bufferedBytes, 32)
    }

    func testJitterBufferOrdersOutOfOrderArrivals() throws {
        let buffer = AEAdaptiveJitterBuffer(minimumTargetDepth: 1)
        for sequence in [3, 1, 2, 0] {
            buffer.enqueue(
                AEJitterPacket(
                    sequence: UInt64(sequence),
                    mediaTimestampMicros: Int64(sequence) * 1_000,
                    arrivalMicros: Int64(4 - sequence) * 1_000,
                    data: Data([UInt8(sequence)])
                )
            )
        }
        var order: [UInt64] = []
        while let packet = buffer.dequeue(requireTargetDepth: false) {
            order.append(packet.sequence)
        }
        XCTAssertEqual(order, [0, 1, 2, 3])
    }

    // MARK: HTTP ranges

    func testRangeFetcherParsesPartialContent() async throws {
        let session = makeStubSession()
        let fetcher = AEHTTPRangeFetcher(session: session, maximumRetries: 0)
        StubURLProtocol.handler = { request in
            XCTAssertEqual(request.value(forHTTPHeaderField: "Range"), "bytes=10-19")
            let data = Data(repeating: 0xAB, count: 10)
            return (
                206,
                ["Content-Range": "bytes 10-19/100", "Content-Length": "10", "ETag": "\"v1\""],
                data
            )
        }
        let response = try await fetcher.fetch(url: URL(string: "https://example.com/audio.ae")!, range: 10...19)
        XCTAssertEqual(response.statusCode, 206)
        XCTAssertEqual(response.data.count, 10)
        XCTAssertEqual(response.totalLength, 100)
        XCTAssertEqual(response.etag, "\"v1\"")
        XCTAssertEqual(response.returnedRange, 10...19)
    }

    func testRangeFetcherRejectsUnsatisfiableRange() async throws {
        let session = makeStubSession()
        let fetcher = AEHTTPRangeFetcher(session: session, maximumRetries: 0)
        StubURLProtocol.handler = { _ in
            (416, ["Content-Range": "bytes */100", "Content-Length": "0"], Data())
        }
        do {
            _ = try await fetcher.fetch(url: URL(string: "https://example.com/audio.ae")!, range: 200...300)
            XCTFail("Expected a range error")
        } catch {
            XCTAssertEqual(error.code, .limitExceeded)
        }
    }

    func testRangeFetcherSlicesFullBodyResponse() async throws {
        let session = makeStubSession()
        let fetcher = AEHTTPRangeFetcher(session: session, maximumRetries: 0)
        let whole = Data((0..<100).map { UInt8($0) })
        StubURLProtocol.handler = { _ in
            (200, ["Content-Length": "100"], whole)
        }
        let response = try await fetcher.fetch(url: URL(string: "https://example.com/audio.ae")!, range: 10...19)
        XCTAssertEqual(response.statusCode, 200)
        XCTAssertEqual(response.data, whole.subdata(in: 10..<20))
        XCTAssertEqual(response.totalLength, 100)
    }

    func testRangeFetcherRejectsBodyThatDoesNotCoverRange() async throws {
        let session = makeStubSession()
        let fetcher = AEHTTPRangeFetcher(session: session, maximumRetries: 0)
        StubURLProtocol.handler = { _ in
            (200, ["Content-Length": "8"], Data(repeating: 0, count: 8))
        }
        do {
            _ = try await fetcher.fetch(url: URL(string: "https://example.com/audio.ae")!, range: 10...19)
            XCTFail("Expected a capability error")
        } catch {
            XCTAssertEqual(error.code, .capabilityUnavailable)
        }
    }

    // MARK: Progressive demuxer

    func testProgressiveDemuxerMatchesWholeContainer() async throws {
        let container = try makeContainer(packetCount: 16)
        let demuxer = AEProgressiveAEDemuxer()

        var offset = 0
        let chunk = 97
        while offset < container.count {
            let end = min(container.count, offset + chunk)
            try await demuxer.append(container.subdata(in: offset..<end))
            offset = end
        }
        let complete = try await demuxer.finish(expectedLength: container.count)
        XCTAssertTrue(complete.isComplete)
        XCTAssertEqual(complete.streams.count, 1)
        XCTAssertEqual(complete.packets.count, 16)
        XCTAssertEqual(complete.totalPacketFrames, 16 * 480)
        XCTAssertEqual(complete.header?.versionMajor, 1)

        let whole = try AEContainerReader(data: container)
        XCTAssertEqual(complete.packets, whole.packets(forStream: 1))
        let streamedPackets = await demuxer.packets(forStream: 1)
        XCTAssertEqual(streamedPackets, whole.packets(forStream: 1))
    }

    func testProgressiveDemuxerReportsMissingBytesAndRejectsTruncation() async throws {
        let container = try makeContainer(packetCount: 4)
        let demuxer = AEProgressiveAEDemuxer()
        try await demuxer.append(container.prefix(64))
        let snapshot = await demuxer.current()
        XCTAssertNotNil(snapshot.header)
        let missingValue = await demuxer.missingRange()
        let missing = try XCTUnwrap(missingValue)
        XCTAssertGreaterThanOrEqual(missing.lowerBound, 64)

        try await demuxer.append(container.subdata(in: 64..<200))
        do {
            _ = try await demuxer.finish()
            XCTFail("A truncated container must not finish successfully")
        } catch {
            XCTAssertEqual(error.code, .malformedContainer)
        }
    }

    func testProgressiveDemuxerRejectsCorruptChunkCRC() async throws {
        var container = try makeContainer(packetCount: 2)
        // Flip a byte inside the first chunk payload (past the 64-byte superblock).
        let index = container.startIndex + 90
        container[index] ^= 0xFF
        let demuxer = AEProgressiveAEDemuxer()
        do {
            try await demuxer.append(container)
            _ = try await demuxer.finish()
            XCTFail("CRC corruption must be detected")
        } catch {
            XCTAssertTrue(
                [AEError.Code.integrityFailure, .malformedContainer, .limitExceeded].contains(error.code),
                "Unexpected error: \(error)"
            )
        }
    }

    // MARK: Resume store

    func testPartialStoreResumesAtExactOffset() async throws {
        let directory = try temporaryDirectory()
        let payload = Data((0..<4_096).map { UInt8(truncatingIfNeeded: $0) })

        let first = try AEResumablePartialStreamStore(root: directory, identifier: "track-42")
        try await first.append(payload.prefix(1_000))
        try await first.append(payload.subdata(in: 1_000..<1_731))
        let firstOffset = await first.resumeOffset()
        XCTAssertEqual(firstOffset, 1_731)

        // Simulate a crash: a fresh store over the same partial file must resume at the same byte.
        let resumed = try AEResumablePartialStreamStore(root: directory, identifier: "track-42")
        let resumedOffset = await resumed.resumeOffset()
        XCTAssertEqual(resumedOffset, 1_731)
        do {
            try await resumed.append(Data([0]), at: 10)
            // Overwriting already-written bytes is allowed (retry of the same chunk).
        } catch {
            XCTFail("Re-writing the same chunk should be allowed: \(error)")
        }
        await resumed.discard()

        let third = try AEResumablePartialStreamStore(root: directory, identifier: "track-42")
        let discardedOffset = await third.resumeOffset()
        XCTAssertEqual(discardedOffset, 0)
        try await third.append(payload)
        let finalURL = try await third.finish(expectedLength: Int64(payload.count))
        XCTAssertEqual(try Data(contentsOf: finalURL), payload)
    }

    // MARK: Read-ahead

    func testReadAheadStaysInsideItsWindow() async throws {
        let planner = AESpeculativeReadAhead(
            windowBytes: 4 * 1_024 * 1_024,
            chunkBytes: 512 * 1_024,
            maximumInFlight: 3,
            totalLength: 10 * 1_024 * 1_024
        )
        var requests = 0
        while let request = await planner.nextRequest() {
            XCTAssertGreaterThanOrEqual(request.range.lowerBound, 0)
            XCTAssertLessThan(request.range.upperBound, 10 * 1_024 * 1_024)
            requests += 1
            await planner.complete(request.id)
            if requests > 100 { break }
        }
        XCTAssertEqual(requests, 8, "A 4 MiB window in 512 KiB chunks issues eight requests")
        let inFlight = await planner.inFlightCount()
        XCTAssertEqual(inFlight, 0)
    }

    // MARK: Live radio

    func testLiveRadioLoudnessMatchesOfflineAnalyzer() throws {
        let sampleRate = 8_000.0
        let seconds = 6.0
        let frames = Int(sampleRate * seconds)
        let amplitude = 0.1
        let sine = (0..<frames).map { index in
            Float(amplitude * sin(2 * .pi * 997 * Double(index) / sampleRate))
        }
        let processor = try AEBoundedRollingRadioProcessor(sampleRate: sampleRate)
        var telemetry: AELiveRadioTelemetry?
        var offset = 0
        while offset < frames {
            let end = min(frames, offset + 512)
            telemetry = processor.process([Array(sine[offset..<end]), Array(sine[offset..<end])])
            offset = end
        }
        let measured = try XCTUnwrap(telemetry)
        let offline = try XCTUnwrap(
            LoudnessAnalyzer().analyze(channels: [sine, sine], sampleRate: sampleRate)
        )
        XCTAssertEqual(measured.momentaryLUFS, offline.integratedLUFS, accuracy: 0.2)
        XCTAssertEqual(measured.underruns, 0)
        XCTAssertTrue(measured.isWithinMemoryCeiling)
        XCTAssertEqual(measured.processedFrames, Int64(frames))
    }

    func testLiveRadioMemoryIsConstantOverLongStream() throws {
        let sampleRate = 8_000.0
        let processor = try AEBoundedRollingRadioProcessor(sampleRate: sampleRate, maximumBytes: 16 * 1024 * 1024)
        let block = (0..<512).map { index in Float(0.2 * sin(Double(index) * 0.05)) }
        var baseline: Int?
        // Ten simulated minutes, fed as ten-second blocks.
        for _ in 0..<120 {
            for _ in 0..<156 {
                processor.process([block, block])
            }
            let telemetry = processor.telemetry()
            if let baseline {
                XCTAssertEqual(telemetry.allocatedSampleBytes, baseline)
            } else {
                baseline = telemetry.allocatedSampleBytes
            }
            XCTAssertLessThanOrEqual(telemetry.allocatedSampleBytes, telemetry.maximumBytes)
        }
        let telemetry = processor.telemetry()
        XCTAssertLessThanOrEqual(telemetry.allocatedSampleBytes, 16 * 1024 * 1024)
        XCTAssertEqual(telemetry.underruns, 0)
        if let bpm = telemetry.estimatedBPM {
            XCTAssertTrue((40...220).contains(bpm), "Tempo estimate \(bpm) is outside the plausible range")
        }
    }

    func testRadioRejectsOversizedChunkChannelMismatchGracefully() throws {
        let processor = try AEBoundedRollingRadioProcessor(sampleRate: 8_000, channelCount: 2)
        let telemetry = processor.process([Array(repeating: 0.1, count: 256)])
        XCTAssertEqual(telemetry.underruns, 1)
        XCTAssertTrue(telemetry.isWithinMemoryCeiling)
    }

    // MARK: Helpers

    private func makeStubSession() -> URLSession {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [StubURLProtocol.self]
        return URLSession(configuration: configuration)
    }
}

// MARK: - URLProtocol stub

final class StubURLProtocol: URLProtocol {
    nonisolated(unsafe) static var handler: (@Sendable (URLRequest) -> (Int, [String: String], Data))?

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        guard let handler = Self.handler, let url = request.url else {
            client?.urlProtocol(self, didFailWithError: URLError(.badServerResponse))
            return
        }
        let (status, headers, data) = handler(request)
        guard let response = HTTPURLResponse(
            url: url,
            statusCode: status,
            httpVersion: "HTTP/1.1",
            headerFields: headers
        ) else {
            client?.urlProtocol(self, didFailWithError: URLError(.badServerResponse))
            return
        }
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        if !data.isEmpty {
            client?.urlProtocol(self, didLoad: data)
        }
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}
