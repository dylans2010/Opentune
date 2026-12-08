import Foundation

struct ConcurrencyLimits: Equatable, Sendable {
    var total: Int
    var perPriority: [WorkloadPriority: Int]

    func limit(for priority: WorkloadPriority) -> Int {
        priority == .critical ? Int.max : (perPriority[priority] ?? 0)
    }
}

enum ConcurrencyResourceManager {
    static func limits(profile: ResourceProfile, capabilities: DeviceCapabilities) -> ConcurrencyLimits {
        let cores = max(2, capabilities.processorCount)
        let perPriority: [WorkloadPriority: Int]
        switch profile {
        case .maximumPerformance:
            perPriority = [.high: 8, .normal: min(6, cores), .low: min(4, max(2, cores / 2)), .discretionary: min(2, max(1, cores / 4))]
        case .balanced:
            perPriority = [.high: 8, .normal: min(4, cores), .low: 2, .discretionary: 1]
        case .energyEfficient:
            perPriority = [.high: 6, .normal: min(3, cores), .low: 1, .discretionary: 1]
        case .thermalProtection:
            perPriority = [.high: 4, .normal: 2, .low: 0, .discretionary: 0]
        case .essentialOperations:
            perPriority = [.high: 4, .normal: 1, .low: 0, .discretionary: 0]
        }
        let total: Int
        switch profile {
        case .maximumPerformance: total = cores + 2
        case .balanced: total = cores
        case .energyEfficient: total = max(3, cores / 2 + 1)
        case .thermalProtection: total = 4
        case .essentialOperations: total = 3
        }
        return ConcurrencyLimits(total: total, perPriority: perPriority)
    }

    static func forEach<Element: Sendable>(
        _ elements: [Element],
        maxConcurrent: Int,
        priority: TaskPriority? = nil,
        operation: @escaping @Sendable (Element) async -> Void
    ) async {
        let width = max(1, maxConcurrent)
        await withTaskGroup(of: Void.self) { group in
            var iterator = elements.makeIterator()
            var running = 0
            while running < width, let element = iterator.next() {
                group.addTask(priority: priority) { await operation(element) }
                running += 1
            }
            while await group.next() != nil {
                if Task.isCancelled {
                    group.cancelAll()
                    continue
                }
                if let element = iterator.next() {
                    group.addTask(priority: priority) { await operation(element) }
                }
            }
        }
    }

    static func map<Element: Sendable, Output: Sendable>(
        _ elements: [Element],
        maxConcurrent: Int,
        priority: TaskPriority? = nil,
        transform: @escaping @Sendable (Element) async -> Output
    ) async -> [Output] {
        let width = max(1, maxConcurrent)
        var results = [Output?](repeating: nil, count: elements.count)
        await withTaskGroup(of: (Int, Output).self) { group in
            var next = 0
            while next < min(width, elements.count) {
                let index = next
                group.addTask(priority: priority) { (index, await transform(elements[index])) }
                next += 1
            }
            while let (index, output) = await group.next() {
                results[index] = output
                if Task.isCancelled {
                    group.cancelAll()
                    continue
                }
                if next < elements.count {
                    let index = next
                    group.addTask(priority: priority) { (index, await transform(elements[index])) }
                    next += 1
                }
            }
        }
        return results.compactMap { $0 }
    }
}
