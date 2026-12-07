import XCTest
import CAERuntime

final class CAERuntimeTests: XCTestCase {

    // MARK: Ring buffer

    func testRingWrapsAndPreservesOrder() throws {
        let ring = try XCTUnwrap(ae_ring_f32_create(7))
        defer { ae_ring_f32_destroy(ring) }

        XCTAssertGreaterThanOrEqual(ae_ring_f32_capacity(ring), 7)

        var sample: Float = 0
        for _ in 0..<500 {
            let block = (0..<5).map { _ -> Float in
                defer { sample += 1 }
                return sample
            }
            let accepted = block.withUnsafeBufferPointer { buffer in
                ae_ring_f32_write(ring, buffer.baseAddress, UInt32(buffer.count))
            }
            XCTAssertEqual(ae_ring_f32_available(ring), accepted)

            var output = [Float](repeating: -1, count: Int(accepted))
            let read = output.withUnsafeMutableBufferPointer { buffer in
                ae_ring_f32_read(ring, buffer.baseAddress, UInt32(buffer.count))
            }
            XCTAssertEqual(read, accepted)
            XCTAssertEqual(output, Array(block.prefix(Int(read))))
            XCTAssertEqual(ae_ring_f32_available(ring), 0)
        }
    }

    func testRingRejectsOverflowWithoutBlocking() throws {
        let ring = try XCTUnwrap(ae_ring_f32_create(4))
        defer { ae_ring_f32_destroy(ring) }
        let capacity = Int(ae_ring_f32_capacity(ring))
        let input = [Float](repeating: 0.5, count: capacity + 10)
        let accepted = input.withUnsafeBufferPointer { buffer in
            ae_ring_f32_write(ring, buffer.baseAddress, UInt32(buffer.count))
        }
        XCTAssertEqual(Int(accepted), capacity)
        XCTAssertEqual(ae_ring_f32_available(ring), UInt32(capacity))
    }

    // MARK: Epoch snapshot

    func testEpochSnapshotPublishesAtomically() throws {
        let snapshot = try XCTUnwrap(ae_epoch_create(16, 16))
        defer { ae_epoch_destroy(snapshot) }

        XCTAssertNil(ae_epoch_acquire(snapshot))
        XCTAssertEqual(ae_epoch_generation(snapshot), 0)

        for generation in 1...64 {
            let slot = try XCTUnwrap(ae_epoch_begin_write(snapshot))
            slot.assumingMemoryBound(to: Int64.self)[0] = Int64(generation)
            slot.assumingMemoryBound(to: Int64.self)[1] = Int64(generation * 2)
            ae_epoch_publish(snapshot)

            XCTAssertEqual(ae_epoch_generation(snapshot), UInt64(generation))
            let read = try XCTUnwrap(ae_epoch_acquire(snapshot))
            XCTAssertEqual(read.assumingMemoryBound(to: Int64.self)[0], Int64(generation))
            XCTAssertEqual(read.assumingMemoryBound(to: Int64.self)[1], Int64(generation * 2))
            ae_epoch_reclaim(snapshot)
        }
    }

    // MARK: Arena

    func testArenaIsAlignedAndExhaustsSafely() throws {
        let arena = try XCTUnwrap(ae_rt_arena_create(4096))
        defer { ae_rt_arena_destroy(arena) }

        XCTAssertEqual(ae_rt_arena_capacity(arena), 4096)
        ae_rt_arena_reset(arena)
        XCTAssertEqual(ae_rt_arena_used(arena), 0)

        let first = try XCTUnwrap(ae_rt_arena_alloc(arena, 64, 64))
        let second = try XCTUnwrap(ae_rt_arena_alloc(arena, 32, 64))
        XCTAssertEqual(UInt(bitPattern: first) % 64, 0)
        XCTAssertEqual(UInt(bitPattern: second) % 64, 0)
        XCTAssertGreaterThan(ae_rt_arena_used(arena), 0)
        XCTAssertEqual(ae_rt_arena_allocations(arena), 2)

        XCTAssertNil(ae_rt_arena_alloc(arena, 1_000_000, 64))
        XCTAssertEqual(ae_rt_arena_exhaustions(arena), 1)

        ae_rt_arena_reset(arena)
        XCTAssertEqual(ae_rt_arena_used(arena), 0)
        XCTAssertNotNil(ae_rt_arena_alloc(arena, 4096, 64))
        XCTAssertGreaterThanOrEqual(ae_rt_arena_high_water(arena), 4096)
    }

    // MARK: Watchdog

    func testWatchdogFlagsAllocationsOnRenderThread() {
        ae_rt_watchdog_set_enabled(1)
        ae_rt_watchdog_reset()
        ae_rt_watchdog_enter_render()
        XCTAssertEqual(ae_rt_watchdog_is_in_render(), 1)
        ae_rt_watchdog_note_allocation()
        ae_rt_watchdog_note_lock()
        ae_rt_watchdog_exit_render()
        XCTAssertEqual(ae_rt_watchdog_allocation_violations(), 1)
        XCTAssertEqual(ae_rt_watchdog_lock_violations(), 1)
        XCTAssertEqual(ae_rt_watchdog_violations(), 2)
        XCTAssertEqual(ae_rt_watchdog_is_in_render(), 0)

        // Allocations made outside a render bracket are legal and must not count.
        ae_rt_watchdog_note_allocation()
        XCTAssertEqual(ae_rt_watchdog_allocation_violations(), 1)
        ae_rt_watchdog_note_underrun()
        XCTAssertEqual(ae_rt_watchdog_underruns(), 1)
        ae_rt_watchdog_reset()
        XCTAssertEqual(ae_rt_watchdog_violations(), 0)
        ae_rt_watchdog_set_enabled(0)
    }

    // MARK: Checksums

    func testCRC32CKnownVectors() {
        let data = Data("123456789".utf8)
        let crc = data.withUnsafeBytes { buffer in
            ae_crc32c(buffer.baseAddress, buffer.count)
        }
        XCTAssertEqual(crc, 0xE306_9283)

        let empty = Data()
        XCTAssertEqual(empty.withUnsafeBytes { ae_crc32c($0.baseAddress, 0) }, 0)

        var context = ae_crc32c_ctx()
        ae_crc32c_init(&context)
        var split = Data("1234".utf8)
        split.withUnsafeBytes { ae_crc32c_update(&context, $0.baseAddress, $0.count) }
        var tail = Data("56789".utf8)
        tail.withUnsafeBytes { ae_crc32c_update(&context, $0.baseAddress, $0.count) }
        XCTAssertEqual(ae_crc32c_final(&context), 0xE306_9283)
    }

    func testOtherChecksums() {
        let data = Data("123456789".utf8)
        data.withUnsafeBytes { buffer in
            XCTAssertEqual(ae_crc16(buffer.baseAddress, buffer.count), 0xBB3D)
            XCTAssertEqual(ae_crc8(buffer.baseAddress, buffer.count), 0xF4)
            XCTAssertEqual(ae_xxh64(buffer.baseAddress, buffer.count, 0), 0x8CB841DB40E6AE83)
        }
        let empty = Data()
        empty.withUnsafeBytes { buffer in
            XCTAssertEqual(ae_xxh64(buffer.baseAddress, 0, 0), 0xEF46_DB37_51D8_E999)
        }
    }

    // MARK: Type layout

    func testAudioBufferViewLayout() {
        let buffer = ae_audio_buffer_f32(channels: nil, channel_count: 2, frame_count: 256)
        XCTAssertEqual(buffer.channel_count, 2)
        XCTAssertEqual(buffer.frame_count, 256)
    }
}
