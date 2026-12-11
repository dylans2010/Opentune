import XCTest
@testable import MusicIntelligenceKit
import MusicIntelligenceCXX

final class NativeKernelTests: XCTestCase {
    func testDecayHalvesAtHalfLife() {
        XCTAssertEqual(mi_kern_decay(0, 86_400), 1, accuracy: 1e-4)
        XCTAssertEqual(mi_kern_decay(86_400, 86_400), 0.5, accuracy: 1e-4)
        XCTAssertEqual(mi_kern_decay(172_800, 86_400), 0.25, accuracy: 1e-4)
        XCTAssertEqual(mi_kern_decay(-10, 86_400), 1, accuracy: 1e-6)
        XCTAssertEqual(mi_kern_decay(10, 0), 0, accuracy: 1e-6)
    }

    func testBM25RewardsMoreTermHits() {
        let low = mi_kern_bm25(2.0, 1, 10, 10, 1.2, 0.75)
        let high = mi_kern_bm25(2.0, 4, 10, 10, 1.2, 0.75)
        XCTAssertGreaterThan(high, low)
        XCTAssertEqual(mi_kern_bm25(2.0, 0, 10, 10, 1.2, 0.75), 0, accuracy: 1e-6)
    }

    func testCosineIsScaleInvariant() {
        let a: [Float] = [1, 2, 3]
        let b: [Float] = [2, 4, 6]
        let similarity = a.withUnsafeBufferPointer { pa in
            b.withUnsafeBufferPointer { pb in
                mi_kern_cosine(pa.baseAddress, pb.baseAddress, 3)
            }
        }
        XCTAssertEqual(similarity, 1, accuracy: 1e-5)
    }

    func testMmrBalancesRelevanceAndDiversity() {
        // Two near-identical high scorers and one distinct, slightly lower scorer.
        let scores: [Float] = [1.0, 0.99, 0.95]
        let vectors: [Float] = [
            1, 0,
            0.99, 0.01,
            0, 1,
        ]
        var selected = [Int32](repeating: 0, count: 3)
        var count: Int32 = 0
        selected.withUnsafeMutableBufferPointer { out in
            vectors.withUnsafeBufferPointer { vec in
                scores.withUnsafeBufferPointer { score in
                    mi_mmr_select(score.baseAddress, vec.baseAddress, 3, 2, 0.5, 3, out.baseAddress, &count)
                }
            }
        }
        XCTAssertEqual(count, 3)
        XCTAssertEqual(Int(selected[0]), 0)
        XCTAssertEqual(Int(selected[1]), 2, "The duplicate should be demoted for diversity")
    }

    func testPreferenceObservationRisesWithEvidence() {
        guard let model = mi_pref_create(4, 86_400) else { return XCTFail("model") }
        defer { mi_pref_destroy(model) }
        XCTAssertEqual(mi_pref_value(model, 0), 0.5, accuracy: 1e-5)
        for _ in 0..<20 { mi_pref_observe(model, 0, 1.0, 1.0) }
        XCTAssertGreaterThan(mi_pref_value(model, 0), 0.8)
        XCTAssertGreaterThan(mi_pref_confidence(model, 0), 0.5)
        // A single observation must not reach certainty.
        mi_pref_observe(model, 1, 1.0, 1.0)
        XCTAssertLessThan(mi_pref_value(model, 1), 0.7)
    }

    func testANNReturnsExactNearestNeighbour() {
        guard let index = mi_ann_create(8, 10, 64) else { return XCTFail("index") }
        defer { mi_ann_destroy(index) }
        var vectors: [[Float]] = []
        for i in 0..<64 {
            var v = [Float](repeating: 0, count: 8)
            v[i % 8] = 1
            v[(i / 8) % 8] += 0.2
            vectors.append(v)
            v.withUnsafeBufferPointer { mi_ann_add(index, $0.baseAddress, Int32(i)) }
        }
        var ids = [Int32](repeating: -1, count: 3)
        var scores = [Float](repeating: 0, count: 3)
        var found: Int32 = 0
        vectors[5].withUnsafeBufferPointer { query in
            mi_ann_search(index, query.baseAddress, 3, &ids, &scores, &found)
        }
        XCTAssertGreaterThan(found, 0)
        XCTAssertEqual(ids[0], 5)
    }
}
