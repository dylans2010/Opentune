import XCTest
@testable import MusicIntelligenceKit
import MusicIntelligenceCXX

final class BenchmarkTests: XCTestCase {
    func testRankingThroughputOnLargerLibrary() async throws {
        let directory = freshDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let intelligence = await makeIntelligence(directory: directory)

        var pool: [MIMusicItem] = []
        pool.reserveCapacity(2_000)
        for index in 0..<2_000 {
            pool.append(MIMusicItem(
                id: "bench-\(index)", title: "Bench Track \(index)",
                artist: "Artist \(index % 160)", genre: ["rock", "pop", "jazz", "electronic", "folk"][index % 5],
                releaseYear: 1980 + (index % 44), durationSeconds: 150 + Double(index % 160),
                tempoBPM: Double(70 + (index % 90)), energy: Double(index % 100) / 100
            ))
        }
        await intelligence.register(pool)

        var events: [MIEvent] = []
        events.reserveCapacity(250)
        let start = Date().addingTimeInterval(-200 * 3_600)
        for index in 0..<250 {
            events.append(.playback(
                .playbackCompleted, item: pool[index % pool.count],
                at: start.addingTimeInterval(Double(index) * 600), listened: 1
            ))
        }
        await intelligence.record(events)

        let request = MIRequest(objective: .forYou, limit: 20)
        let clock = ContinuousClock()
        let startTime = clock.now
        for _ in 0..<10 {
            let results = await intelligence.rank(request)
            XCTAssertFalse(results.isEmpty)
        }
        let elapsed = startTime.duration(to: clock.now)
        let milliseconds = Double(elapsed.components.seconds) * 1_000
            + Double(elapsed.components.attoseconds) / 1e15
        let average = milliseconds / 10
        print("BENCH rank avg on 2000 items: \(String(format: "%.2f", average)) ms")
        XCTAssertLessThan(average, 250, "Ranking 2,000 items must stay interactive")

        let flushStart = clock.now
        await intelligence.flush()
        let storage = flushStart.duration(to: clock.now)
        let flushMs = Double(storage.components.seconds) * 1_000
            + Double(storage.components.attoseconds) / 1e15
        print("BENCH flush: \(String(format: "%.2f", flushMs)) ms")
    }

    func testEmbeddingAndCosineThroughput() {
        var vectors: [[Float]] = []
        let engine = MusicEmbeddingEngine()
        let clock = ContinuousClock()
        let elapsed = clock.measure {
            for index in 0..<2_000 {
                let item = MIMusicItem(
                    id: "e-\(index)", title: "A Track \(index)", artist: "Artist \(index % 100)",
                    genre: ["rock", "pop", "jazz"][index % 3], energy: Double(index % 100) / 100
                )
                vectors.append(engine.embed(item))
            }
        }
        let ms = Double(elapsed.components.seconds) * 1_000
            + Double(elapsed.components.attoseconds) / 1e15
        print("BENCH 2000 embeddings: \(String(format: "%.2f", ms)) ms")

        let pairMs = clock.measure {
            var total: Float = 0
            for index in 0..<10_000 {
                total += mi_kern_cosine(vectors[index % vectors.count], vectors[(index * 7) % vectors.count], Int32(MusicEmbeddingEngine.dimensions))
            }
            XCTAssertTrue(total.isFinite)
        }
        let pairs = Double(pairMs.components.seconds) * 1_000 + Double(pairMs.components.attoseconds) / 1e15
        print("BENCH 10000 cosine pairs: \(String(format: "%.2f", pairs)) ms")
        XCTAssertNotEqual(vectors.count, 0)
    }

    func testMetalScorerMatchesCPUAboveThreshold() throws {
        let scorer = VectorScoringMetal()
        guard scorer.isAvailable else {
            print("BENCH Metal unavailable; CPU path is used")
            return
        }
        let rows = VectorScoringMetal.minimumRows
        let dim = MusicEmbeddingEngine.dimensions
        var query = [Float](repeating: 0, count: dim)
        for index in 0..<dim { query[index] = Float(index % 7) / 7 }
        var matrix = [Float](repeating: 0, count: rows * dim)
        for row in 0..<rows {
            for d in 0..<dim { matrix[row * dim + d] = Float((row + d) % 11) / 11 }
        }
        let cpuStart = ContinuousClock.now
        var cpu = [Float](repeating: 0, count: rows)
        mi_kern_cosine_batch(query, matrix, Int32(rows), Int32(dim), &cpu)
        let cpuElapsed = cpuStart.duration(to: .now)
        let cpuMs = Double(cpuElapsed.components.seconds) * 1_000 + Double(cpuElapsed.components.attoseconds) / 1e15

        let gpuStart = ContinuousClock.now
        guard let gpu = scorer.scores(query: query, matrix: matrix, rows: rows, dim: dim) else {
            throw XCTSkip("Metal dispatch failed on this host")
        }
        let gpuElapsed = gpuStart.duration(to: .now)
        let gpuMs = Double(gpuElapsed.components.seconds) * 1_000 + Double(gpuElapsed.components.attoseconds) / 1e15
        print("BENCH cosine \(rows)x\(dim): CPU \(String(format: "%.2f", cpuMs)) ms, GPU \(String(format: "%.2f", gpuMs)) ms")

        var maximumDelta: Float = 0
        for index in 0..<rows { maximumDelta = max(maximumDelta, abs(cpu[index] - gpu[index])) }
        XCTAssertLessThan(maximumDelta, 1e-4, "GPU and CPU cosine must agree")
        XCTAssertNil(scorer.scores(query: query, matrix: matrix, rows: 100, dim: dim), "Small batches stay on CPU")

        // Measure the crossover: the threshold should follow evidence, not hope.
        let largeRows = 32_768
        var large = [Float](repeating: 0, count: largeRows * dim)
        for row in 0..<largeRows {
            for d in 0..<dim { large[row * dim + d] = Float((row &+ d) % 13) / 13 }
        }
        var largeCPU = [Float](repeating: 0, count: largeRows)
        let largeStart = ContinuousClock.now
        mi_kern_cosine_batch(query, large, Int32(largeRows), Int32(dim), &largeCPU)
        let largeCPUElapsed = largeStart.duration(to: .now)
        let largeCPUms = Double(largeCPUElapsed.components.seconds) * 1_000 + Double(largeCPUElapsed.components.attoseconds) / 1e15
        let gpuLargeStart = ContinuousClock.now
        let gpuLarge = scorer.scores(query: query, matrix: large, rows: largeRows, dim: dim)
        let gpuLargeElapsed = gpuLargeStart.duration(to: .now)
        let gpuLargems = Double(gpuLargeElapsed.components.seconds) * 1_000 + Double(gpuLargeElapsed.components.attoseconds) / 1e15
        print("BENCH cosine \(largeRows)x\(dim): CPU \(String(format: "%.2f", largeCPUms)) ms, GPU \(String(format: "%.2f", gpuLargems)) ms")
        XCTAssertNotNil(gpuLarge)
    }
}
