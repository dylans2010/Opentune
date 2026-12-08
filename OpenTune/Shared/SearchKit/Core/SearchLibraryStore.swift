import Foundation
import os

final class SearchLibraryStore: Sendable {
    private let state = OSAllocatedUnfairLock(initialState: SearchLibrarySnapshot.empty)

    func current() -> SearchLibrarySnapshot {
        state.withLock { $0 }
    }

    func update(_ snapshot: SearchLibrarySnapshot) {
        state.withLock { $0 = snapshot }
    }
}
