import XCTest
import Foundation
import AEFoundation
@testable import AESpatial

/// Reads a real chunked HDF5 file produced by libhdf5 (h5py) with 2×3 chunks over a 4×6 dataset.
/// The fixture is committed because a chunk B-tree cannot be meaningfully checked against a synthetic
/// byte pattern invented by this reader.
final class HDF5ChunkedTests: XCTestCase {
    private func fixtureURL() throws -> URL {
        let bundle = Bundle.module
        guard let url = bundle.url(forResource: "chunked", withExtension: "h5")
            ?? bundle.url(forResource: "chunked", withExtension: "h5", subdirectory: "Fixtures")
        else {
            throw XCTSkip("chunked.h5 fixture is missing from the test bundle")
        }
        return url
    }

    func testChunkedDatasetReadsInRowMajorOrder() throws {
        let url = try fixtureURL()
        let data = try Data(contentsOf: url)
        let reader = try HDF5Reader(data: data)
        let dataset = try reader.dataset(at: "/Data/IR")
        XCTAssertEqual(dataset.dimensions, [4, 6])
        let values = try XCTUnwrap(dataset.doubles)
        XCTAssertEqual(values.count, 24)
        for index in 0..<24 {
            XCTAssertEqual(values[index], Double(index), accuracy: 1e-12)
        }
    }

    func testChunkedAttributeAndContiguousSiblingStillRead() throws {
        let url = try fixtureURL()
        let data = try Data(contentsOf: url)
        let reader = try HDF5Reader(data: data)
        XCTAssertEqual(try reader.attribute(at: "/Data/IR", name: "units")?.string, "metres")
        let rate = try reader.dataset(at: "/SamplingRate")
        XCTAssertEqual(rate.doubles?.first, 48_000)
    }
}
