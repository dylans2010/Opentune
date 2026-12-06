import Foundation
import XCTest
@testable import OpenTunesCloudKit

final class ChangeApplierTests: XCTestCase {
    private struct Recorder: CloudChangeApplying {
        let category: String?
        let counter: Counter

        func applyRemoteChange(_ change: SyncChange) async throws {
            guard category == nil || change.category == category else { return }
            await counter.increment()
        }
    }

    private actor Counter {
        private(set) var value = 0
        func increment() { value += 1 }
    }

    private func change(category: String) -> SyncChange {
        SyncChange(
            sequence: 1,
            category: category,
            recordID: "record-1",
            action: .upsert,
            revision: CloudRevision(1),
            payload: Data("{}".utf8),
            updatedAt: Date()
        )
    }

    func testRouterDeliversToEveryApplier() async throws {
        let counter = Counter()
        let router = ChangeRouter()
        await router.add(Recorder(category: nil, counter: counter))
        await router.add(Recorder(category: nil, counter: counter))

        try await router.applyRemoteChange(change(category: SyncCategory.playlist.rawValue))

        let value = await counter.value
        XCTAssertEqual(value, 2)
    }

    func testAppliersIgnoreCategoriesTheyDoNotOwn() async throws {
        let playlistCounter = Counter()
        let otherCounter = Counter()
        let router = ChangeRouter()
        await router.add(Recorder(category: SyncCategory.playlist.rawValue, counter: playlistCounter))
        await router.add(Recorder(category: SyncCategory.settings.rawValue, counter: otherCounter))

        try await router.applyRemoteChange(change(category: SyncCategory.playlist.rawValue))

        let playlistValue = await playlistCounter.value
        let otherValue = await otherCounter.value
        XCTAssertEqual(playlistValue, 1)
        XCTAssertEqual(otherValue, 0)
    }
}
