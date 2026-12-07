import XCTest
import CAECodec
import AEFoundation

final class AECodecTests: XCTestCase {

    // MARK: - Planar storage helper

    private final class Planar {
        let pointer: UnsafeMutablePointer<UnsafeMutablePointer<Int32>?>
        let readPointer: UnsafeMutablePointer<UnsafePointer<Int32>?>
        let storage: [UnsafeMutablePointer<Int32>]
        let channels: Int
        let frames: Int

        init(_ planes: [[Int32]]) {
            channels = planes.count
            frames = planes.first?.count ?? 0
            let array = UnsafeMutablePointer<UnsafeMutablePointer<Int32>?>.allocate(capacity: channels)
            var buffers: [UnsafeMutablePointer<Int32>] = []
            for plane in planes {
                let buffer = UnsafeMutablePointer<Int32>.allocate(capacity: max(1, frames))
                buffer.initialize(repeating: 0, count: max(1, frames))
                for index in 0..<frames { buffer[index] = plane[index] }
                buffers.append(buffer)
            }
            storage = buffers
            for index in 0..<channels { array[index] = buffers[index] }
            pointer = array
            let readArray = UnsafeMutablePointer<UnsafePointer<Int32>?>.allocate(capacity: max(1, channels))
            for index in 0..<channels { readArray[index] = UnsafePointer(buffers[index]) }
            readPointer = readArray
            self.planes = planes
        }

        private let planes: [[Int32]]

        func values() -> [[Int32]] {
            storage.map { buffer in (0..<frames).map { buffer[$0] } }
        }

        deinit {
            for buffer in storage { buffer.deallocate() }
            pointer.deallocate()
            readPointer.deallocate()
        }
    }

    // MARK: - Fixtures

    private func fullScale(_ bitDepth: Int) -> Int32 {
        Int32((1 << (bitDepth - 1)) - 1)
    }

    private func sampleValue(_ kind: String, index: Int, bitDepth: Int, channel: Int, frames: Int) -> Int32 {
        let peak = fullScale(bitDepth)
        if kind == "silence" { return 0 }
        if kind == "dc" { return peak / 4 }
        if kind == "impulse" { return index == frames / 2 ? peak : 0 }
        if kind == "extremes" { return index % 2 == 0 ? -peak - 1 : peak }
        if kind == "padded" { return Int32((index * 7 + channel * 11) % 1024 - 512) << 4 }
        if kind == "sine" {
            let frequency = 440.0 + Double(channel) * 110.0
            let value = sin(2.0 * .pi * frequency * Double(index) / 44_100.0)
            return Int32((value * Double(peak) * 0.5).rounded())
        }
        if kind == "sweep" {
            let duration = Double(frames) / 44_100.0
            let t = Double(index) / 44_100.0
            let f0 = 40.0
            let f1 = 12_000.0
            let phase = 2.0 * .pi * (f0 * t + (f1 - f0) * t * t / (2.0 * max(duration, 0.0001)))
            return Int32((sin(phase) * Double(peak) * 0.7).rounded())
        }
        if kind == "noise" {
            var state = UInt64(index + 1) &* 0x9E37_79B9_7F4A_7C15 &+ UInt64(channel) &* 0x1234_5678
            state ^= state << 13
            state ^= state >> 7
            state ^= state << 17
            let unit = Double(state >> 11) / Double(UInt64(1) << 53)
            return Int32(((unit * 2 - 1) * Double(peak) * 0.8).rounded())
        }
        return 0
    }

    private func makePlanes(kind: String, channels: Int, frames: Int, bitDepth: Int) -> [[Int32]] {
        (0..<channels).map { channel in
            (0..<frames).map { sampleValue(kind, index: $0, bitDepth: bitDepth, channel: channel, frames: frames) }
        }
    }

    private func encode(_ planes: [[Int32]], bitDepth: Int, profile: Int32) -> [UInt8]? {
        guard let frames = planes.first?.count else { return nil }
        let capacity = ae_aelc_max_stream_bytes(Int32(planes.count), Int64(frames), Int32(bitDepth))
        var output = [UInt8](repeating: 0, count: max(Int(capacity), 1024))
        let planar = Planar(planes)
        var written = 0
        let status = output.withUnsafeMutableBufferPointer { buffer in
            ae_aelc_encode(UnsafePointer(planar.readPointer), Int32(planes.count), Int64(frames),
                           Int32(bitDepth), profile, buffer.baseAddress, buffer.count, &written)
        }
        guard status == AE_AELC_OK else { return nil }
        return Array(output.prefix(written))
    }

    private func decode(_ encoded: [UInt8], channels: Int, frames: Int, bitDepth: Int) -> [[Int32]]? {
        let planar = Planar(Array(repeating: Array(repeating: 0, count: frames), count: channels))
        var decodedFrames: Int64 = 0
        let status = encoded.withUnsafeBufferPointer { buffer in
            ae_aelc_decode(buffer.baseAddress, buffer.count, planar.pointer, Int32(channels),
                           Int64(frames), &decodedFrames)
        }
        guard status == AE_AELC_OK, decodedFrames == Int64(frames) else { return nil }
        return planar.values()
    }

    private func assertRoundTrip(kind: String, channels: Int, frames: Int, bitDepth: Int, profile: Int32) throws {
        let planes = makePlanes(kind: kind, channels: channels, frames: frames, bitDepth: bitDepth)
        let encoded = try XCTUnwrap(encode(planes, bitDepth: bitDepth, profile: profile), "encode failed for \(kind)")
        let decoded = try XCTUnwrap(decode(encoded, channels: channels, frames: frames, bitDepth: bitDepth), "decode failed for \(kind)")
        XCTAssertEqual(decoded, planes, "round trip mismatch for \(kind), \(bitDepth)-bit, \(channels) ch, profile \(profile)")
    }

    // MARK: - Round trips

    func testRoundTripAllBitDepthsMonoAndStereo() throws {
        let kinds = ["silence", "dc", "impulse", "extremes", "padded", "sine", "noise"]
        for bitDepth in [16, 24, 32] {
            for channels in [1, 2] {
                for kind in kinds {
                    try assertRoundTrip(kind: kind, channels: channels, frames: 3_001, bitDepth: bitDepth, profile: Int32(AE_AELC_PROFILE_BALANCED.rawValue))
                }
            }
        }
    }

    func testRoundTripSurroundAndHighOrder() throws {
        for channels in [6, 10, 12, 16] {
            try assertRoundTrip(kind: "sine", channels: channels, frames: 2_048, bitDepth: 24, profile: Int32(AE_AELC_PROFILE_BALANCED.rawValue))
        }
    }

    func testRoundTripArchivalAndFastProfiles() throws {
        for profile in [Int32(AE_AELC_PROFILE_FAST.rawValue), Int32(AE_AELC_PROFILE_ARCHIVAL.rawValue)] {
            for kind in ["sine", "extremes", "noise", "padded"] {
                try assertRoundTrip(kind: kind, channels: 2, frames: 8_192, bitDepth: 24, profile: profile)
            }
        }
    }

    func testRoundTripBlockBoundaries() throws {
        for frames in [1, 255, 256, 257, 1023, 1024, 1025, 4095, 4096, 4097, 8193] {
            try assertRoundTrip(kind: "sine", channels: 2, frames: frames, bitDepth: 16, profile: Int32(AE_AELC_PROFILE_BALANCED.rawValue))
        }
    }

    func testThirtySecondStereoRoundTrip() throws {
        let frames = 44_100 * 30
        try assertRoundTrip(kind: "sweep", channels: 2, frames: frames, bitDepth: 16, profile: Int32(AE_AELC_PROFILE_BALANCED.rawValue))
    }

    // MARK: - Compression behaviour

    func testTonalMaterialCompressesAndNoiseStaysBounded() throws {
        let frames = 44_100
        let rawBytes = frames * 2 * 2

        let sine = makePlanes(kind: "sine", channels: 2, frames: frames, bitDepth: 16)
        let sineData = try XCTUnwrap(encode(sine, bitDepth: 16, profile: Int32(AE_AELC_PROFILE_BALANCED.rawValue)))
        XCTAssertLessThan(sineData.count, rawBytes, "Tonal material should compress below raw PCM")

        let noise = makePlanes(kind: "noise", channels: 2, frames: frames, bitDepth: 16)
        let noiseData = try XCTUnwrap(encode(noise, bitDepth: 16, profile: Int32(AE_AELC_PROFILE_BALANCED.rawValue)))
        XCTAssertLessThan(noiseData.count, rawBytes + rawBytes / 4, "Noise must stay within bounded overhead")

        let silence = makePlanes(kind: "silence", channels: 2, frames: frames, bitDepth: 16)
        let silenceData = try XCTUnwrap(encode(silence, bitDepth: 16, profile: Int32(AE_AELC_PROFILE_FAST.rawValue)))
        XCTAssertLessThan(silenceData.count, rawBytes / 10, "Silence should be extremely compact")
        print("AELC ratios: sine \(sineData.count)/\(rawBytes), noise \(noiseData.count)/\(rawBytes), silence \(silenceData.count)/\(rawBytes)")
    }

    // MARK: - Corruption

    func testTruncatedStreamsFailCleanly() throws {
        let planes = makePlanes(kind: "sine", channels: 2, frames: 4_000, bitDepth: 24)
        let encoded = try XCTUnwrap(encode(planes, bitDepth: 24, profile: Int32(AE_AELC_PROFILE_BALANCED.rawValue)))

        for cut in [0, 1, 4, 12, 19, 20, 25, 40, encoded.count / 2, encoded.count - 1] {
            let truncated = Array(encoded.prefix(cut))
            let planar = Planar(Array(repeating: Array(repeating: 0, count: 4_000), count: 2))
            var frames: Int64 = 0
            let status = truncated.withUnsafeBufferPointer { buffer in
                ae_aelc_decode(buffer.baseAddress, buffer.count, planar.pointer, 2, 4_000, &frames)
            }
            XCTAssertNotEqual(status, AE_AELC_OK, "Truncation at \(cut) bytes must be rejected")
        }
    }

    func testCorruptedFrameIsRejected() throws {
        let planes = makePlanes(kind: "sine", channels: 2, frames: 4_000, bitDepth: 16)
        var encoded = try XCTUnwrap(encode(planes, bitDepth: 16, profile: Int32(AE_AELC_PROFILE_BALANCED.rawValue)))
        let index = encoded.count / 2
        encoded[index] ^= 0x40

        let decoder = try XCTUnwrap(ae_aelc_decoder_create())
        defer { ae_aelc_decoder_destroy(decoder) }
        let status = encoded.withUnsafeBufferPointer { buffer in
            ae_aelc_decoder_feed(decoder, buffer.baseAddress, buffer.count)
        }
        XCTAssertNotEqual(status, AE_AELC_OK)
    }

    // MARK: - Incremental decoding and seeking

    func testIncrementalFeedAndSeek() throws {
        let frames = 20_000
        let planes = makePlanes(kind: "sweep", channels: 2, frames: frames, bitDepth: 24)
        let encoded = try XCTUnwrap(encode(planes, bitDepth: 24, profile: Int32(AE_AELC_PROFILE_FAST.rawValue)))

        let decoder = try XCTUnwrap(ae_aelc_decoder_create())
        defer { ae_aelc_decoder_destroy(decoder) }

        var decoded: [[Int32]] = [[], []]
        var offset = 0
        let chunk = 777
        while offset < encoded.count {
            let end = min(offset + chunk, encoded.count)
            let status = encoded[offset..<end].withUnsafeBufferPointer { buffer in
                ae_aelc_decoder_feed(decoder, buffer.baseAddress, buffer.count)
            }
            if status != AE_AELC_OK {
                XCTFail("feed failed at \(offset): \(status) \(String(cString: ae_aelc_decoder_last_error(decoder)))")
            }
            offset = end

            var available = ae_aelc_decoder_frames_available(decoder)
            while available > 0 {
                let planar = Planar(Array(repeating: Array(repeating: 0, count: Int(available)), count: 2))
                let read = ae_aelc_decoder_read(decoder, planar.pointer, available)
                XCTAssertEqual(read, available)
                let values = planar.values()
                decoded[0].append(contentsOf: values[0])
                decoded[1].append(contentsOf: values[1])
                available = ae_aelc_decoder_frames_available(decoder)
            }
        }
        XCTAssertEqual(decoded[0].count, frames)
        XCTAssertEqual(decoded, planes)

        var channels: Int32 = 0
        var bitDepth: Int32 = 0
        var total: Int64 = 0
        XCTAssertEqual(ae_aelc_decoder_info(decoder, &channels, &bitDepth, &total), AE_AELC_OK)
        XCTAssertEqual(channels, 2)
        XCTAssertEqual(bitDepth, 24)
        XCTAssertEqual(total, Int64(frames))

        let seekTarget: Int64 = 12_345
        XCTAssertEqual(ae_aelc_decoder_seek(decoder, seekTarget), AE_AELC_OK)
        let available = ae_aelc_decoder_frames_available(decoder)
        XCTAssertGreaterThanOrEqual(available, Int64(frames) - seekTarget)
        let planar = Planar(Array(repeating: Array(repeating: 0, count: Int(available)), count: 2))
        let read = ae_aelc_decoder_read(decoder, planar.pointer, available)
        XCTAssertEqual(Int(seekTarget) + Int(read), frames)
        let values = planar.values()
        XCTAssertEqual(Array(values[0]), Array(planes[0][Int(seekTarget)...]))
        XCTAssertEqual(Array(values[1]), Array(planes[1][Int(seekTarget)...]))
    }

    // MARK: - Inspection

    func testInspectReportsHeader() throws {
        let planes = makePlanes(kind: "dc", channels: 2, frames: 1_000, bitDepth: 24)
        let encoded = try XCTUnwrap(encode(planes, bitDepth: 24, profile: Int32(AE_AELC_PROFILE_FAST.rawValue)))
        var channels: Int32 = 0
        var bitDepth: Int32 = 0
        var total: Int64 = 0
        var profile: Int32 = 0
        var crc: UInt32 = 0
        let status = encoded.withUnsafeBufferPointer { buffer in
            ae_aelc_inspect(buffer.baseAddress, buffer.count, &channels, &bitDepth, &total, &profile, &crc)
        }
        XCTAssertEqual(status, AE_AELC_OK)
        XCTAssertEqual(channels, 2)
        XCTAssertEqual(bitDepth, 24)
        XCTAssertEqual(total, 1_000)
        XCTAssertEqual(profile, Int32(AE_AELC_PROFILE_FAST.rawValue))
        XCTAssertNotEqual(crc, 0)
    }

    // MARK: - Reed-Solomon FEC

    private final class FECImmutable {
        let pointers: UnsafeMutablePointer<UnsafePointer<UInt8>?>
        let storage: [UnsafeMutablePointer<UInt8>]
        init(_ shards: [[UInt8]]) {
            let size = shards.first?.count ?? 0
            pointers = UnsafeMutablePointer<UnsafePointer<UInt8>?>.allocate(capacity: max(1, shards.count))
            storage = shards.map { shard in
                let buffer = UnsafeMutablePointer<UInt8>.allocate(capacity: max(1, size))
                buffer.initialize(repeating: 0, count: max(1, size))
                for index in 0..<size { buffer[index] = shard[index] }
                return buffer
            }
            for index in storage.indices { pointers[index] = UnsafePointer(storage[index]) }
        }
        deinit {
            for buffer in storage { buffer.deinitialize(count: 1); buffer.deallocate() }
            pointers.deallocate()
        }
    }

    private final class FECMutable {
        let pointers: UnsafeMutablePointer<UnsafeMutablePointer<UInt8>?>
        let storage: [UnsafeMutablePointer<UInt8>]
        let size: Int
        init(count: Int, size: Int) {
            self.size = size
            pointers = UnsafeMutablePointer<UnsafeMutablePointer<UInt8>?>.allocate(capacity: max(1, count))
            storage = (0..<count).map { _ in
                let buffer = UnsafeMutablePointer<UInt8>.allocate(capacity: max(1, size))
                buffer.initialize(repeating: 0, count: max(1, size))
                return buffer
            }
            for index in storage.indices { pointers[index] = storage[index] }
        }
        func contents() -> [[UInt8]] {
            storage.map { buffer in (0..<size).map { buffer[$0] } }
        }
        deinit {
            for buffer in storage { buffer.deinitialize(count: 1); buffer.deallocate() }
            pointers.deallocate()
        }
    }

    func testReedSolomonRecoversErasures() {
        let dataCount = 6
        let parityCount = 3
        let shardSize = 64
        var generator = SystemRandomNumberGenerator()
        let data = (0..<dataCount).map { _ in (0..<shardSize).map { _ in UInt8.random(in: 0...255, using: &generator) } }
        let dataBuffers = FECImmutable(data)
        let parityBuffers = FECMutable(count: parityCount, size: shardSize)

        XCTAssertEqual(ae_fec_encode(UnsafePointer(dataBuffers.pointers), Int32(dataCount), Int32(parityCount),
                                     shardSize, UnsafePointer(parityBuffers.pointers)), 0)
        let parity = parityBuffers.contents()
        XCTAssertTrue(parity.contains { $0.contains { $0 != 0 } })

        var present = Array(repeating: Int32(1), count: dataCount + parityCount)
        present[1] = 0
        present[dataCount] = 0
        present[dataCount + 2] = 0

        let shards = data + parity
        let shardBuffers = FECImmutable(shards)
        let recoveredBuffers = FECMutable(count: dataCount, size: shardSize)
        let status = present.withUnsafeBufferPointer { presentBuffer in
            ae_fec_recover(UnsafePointer(shardBuffers.pointers), presentBuffer.baseAddress,
                           Int32(dataCount), Int32(parityCount), shardSize,
                           UnsafePointer(recoveredBuffers.pointers))
        }
        XCTAssertEqual(status, 0)
        XCTAssertEqual(recoveredBuffers.contents(), data)
    }

    func testReedSolomonRejectsTooManyMissingShards() {
        let dataCount = 4
        let parityCount = 2
        let shardSize = 32
        let data = (0..<dataCount).map { index in [UInt8](repeating: UInt8(17 + index), count: shardSize) }
        let dataBuffers = FECImmutable(data)
        let parityBuffers = FECMutable(count: parityCount, size: shardSize)

        XCTAssertEqual(ae_fec_encode(UnsafePointer(dataBuffers.pointers), Int32(dataCount), Int32(parityCount),
                                     shardSize, UnsafePointer(parityBuffers.pointers)), 0)
        let shards = data + parityBuffers.contents()
        let shardBuffers = FECImmutable(shards)

        var present = Array(repeating: Int32(1), count: dataCount + parityCount)
        present[0] = 0
        present[1] = 0
        present[2] = 0

        let recoveredBuffers = FECMutable(count: dataCount, size: shardSize)
        let status = present.withUnsafeBufferPointer { presentBuffer in
            ae_fec_recover(UnsafePointer(shardBuffers.pointers), presentBuffer.baseAddress,
                           Int32(dataCount), Int32(parityCount), shardSize,
                           UnsafePointer(recoveredBuffers.pointers))
        }
        XCTAssertEqual(status, -1)
    }

    // MARK: - Bitstream

    func testBitstreamRoundTripAndBounds() {
        var buffer = [UInt8](repeating: 0, count: 64)
        var writer = ae_bit_writer()
        buffer.withUnsafeMutableBufferPointer { pointer in
            ae_bw_init(&writer, pointer.baseAddress, pointer.count)
            XCTAssertEqual(ae_bw_write_bits(&writer, 0b1011, 4), 0)
            XCTAssertEqual(ae_bw_write_bits(&writer, 0xDEAD_BEEF, 32), 0)
            XCTAssertEqual(ae_bw_write_unary(&writer, 5), 0)
        }
        let bytes = ae_bw_bytes(&writer)
        XCTAssertEqual(bytes, 6)

        var reader = ae_bit_reader()
        buffer.withUnsafeBufferPointer { pointer in
            ae_br_init(&reader, pointer.baseAddress, bytes)
            XCTAssertEqual(ae_br_read_bits(&reader, 4), 0b1011)
            XCTAssertEqual(ae_br_read_bits(&reader, 32), 0xDEAD_BEEF)
            XCTAssertEqual(ae_br_read_unary(&reader, 64), 5)
            XCTAssertEqual(ae_br_failed(&reader), 0)
            _ = ae_br_read_bits(&reader, 64)
            XCTAssertEqual(ae_br_failed(&reader), 1)
        }
        XCTAssertEqual(ae_zigzag_decode(ae_zigzag_encode(-123_456)), -123_456)
    }
}
