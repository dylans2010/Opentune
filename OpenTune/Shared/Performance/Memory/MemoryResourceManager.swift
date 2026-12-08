import Foundation

enum MemoryReclaimTier: Int, CaseIterable, Comparable, Sendable {
    case speculativeWork = 0
    case decodedMedia
    case derivedData
    case inactiveModels
    case lastResort

    static func < (lhs: MemoryReclaimTier, rhs: MemoryReclaimTier) -> Bool { lhs.rawValue < rhs.rawValue }
}

@MainActor
final class MemoryResourceManager {
    typealias Reclaimer = @MainActor () async -> Void

    private struct Participant {
        let name: String
        let tier: MemoryReclaimTier
        let reclaim: Reclaimer
    }

    private var participants: [Participant] = []
    private var reclaimTask: Task<Void, Never>?
    private var pendingTier: MemoryReclaimTier?
    private var pendingFloor: MemoryReclaimTier = .speculativeWork
    private(set) var budget: MemoryBudget
    private(set) var reclaimCount = 0
    private(set) var lastReclaimedTier: MemoryReclaimTier?
    var onReclaim: (@MainActor (_ through: MemoryReclaimTier, _ participants: Int) -> Void)?

    init(capabilities: DeviceCapabilities) {
        budget = MemoryBudget.resolve(capabilities: capabilities)
    }

    func updateBudget(capabilities: DeviceCapabilities) {
        budget = MemoryBudget.resolve(capabilities: capabilities)
    }

    func register(_ name: String, tier: MemoryReclaimTier, reclaim: @escaping Reclaimer) {
        participants.removeAll { $0.name == name }
        participants.append(Participant(name: name, tier: tier, reclaim: reclaim))
        participants.sort { $0.tier < $1.tier }
    }

    func unregister(_ name: String) {
        participants.removeAll { $0.name == name }
    }

    var registeredNames: [String] { participants.map(\.name) }

    static func highestTier(for level: MemoryPressureLevel) -> MemoryReclaimTier? {
        switch level {
        case .normal: nil
        case .warning: .decodedMedia
        case .critical: .lastResort
        }
    }

    func reclaim(for level: MemoryPressureLevel) {
        guard let tier = Self.highestTier(for: level) else { return }
        reclaim(through: tier)
    }

    @discardableResult
    func reclaim(through tier: MemoryReclaimTier, from floor: MemoryReclaimTier = .speculativeWork) -> Task<Void, Never> {
        if let reclaimTask {
            pendingFloor = pendingTier == nil ? floor : min(pendingFloor, floor)
            pendingTier = max(pendingTier ?? tier, tier)
            return reclaimTask
        }
        let task = Task { [weak self] in
            var current: (through: MemoryReclaimTier, floor: MemoryReclaimTier)? = (tier, floor)
            var highestDone: MemoryReclaimTier?
            var lowestDone = floor
            while let pass = current, let self {
                let selected = self.participants.filter { $0.tier <= pass.through && $0.tier >= pass.floor }
                for participant in selected { await participant.reclaim() }
                self.reclaimCount += 1
                self.lastReclaimedTier = pass.through
                self.onReclaim?(pass.through, selected.count)
                highestDone = max(highestDone ?? pass.through, pass.through)
                lowestDone = min(lowestDone, pass.floor)
                if let pending = self.pendingTier, pending > (highestDone ?? pending) || self.pendingFloor < lowestDone {
                    current = (pending, self.pendingFloor)
                } else {
                    current = nil
                }
                self.pendingTier = nil
                self.pendingFloor = .speculativeWork
            }
            self?.reclaimTask = nil
        }
        reclaimTask = task
        return task
    }
}
