import Foundation

struct SearchMemoryCache<Key: Hashable & Sendable, Value: Sendable>: Sendable {
    private struct Node: Sendable {
        var key: Key
        var value: Value
        var previous: Int?
        var next: Int?
    }

    private var nodes: [Node?] = []
    private var free: [Int] = []
    private var lookup: [Key: Int] = [:]
    private var head: Int?
    private var tail: Int?
    private(set) var capacity: Int

    init(capacity: Int) {
        self.capacity = max(capacity, 1)
    }

    var count: Int { lookup.count }
    var isEmpty: Bool { lookup.isEmpty }

    mutating func value(for key: Key) -> Value? {
        guard let index = lookup[key], let node = nodes[index] else { return nil }
        if head != index {
            unlink(index)
            pushFront(index)
        }
        return node.value
    }

    func peek(_ key: Key) -> Value? {
        guard let index = lookup[key] else { return nil }
        return nodes[index]?.value
    }

    mutating func insert(_ value: Value, for key: Key) {
        if let index = lookup[key] {
            nodes[index]?.value = value
            if head != index {
                unlink(index)
                pushFront(index)
            }
            return
        }
        let node = Node(key: key, value: value, previous: nil, next: nil)
        let index: Int
        if let reused = free.popLast() {
            nodes[reused] = node
            index = reused
        } else {
            nodes.append(node)
            index = nodes.count - 1
        }
        lookup[key] = index
        pushFront(index)
        trim(to: capacity)
    }

    @discardableResult
    mutating func remove(_ key: Key) -> Value? {
        guard let index = lookup.removeValue(forKey: key), let node = nodes[index] else { return nil }
        unlink(index)
        nodes[index] = nil
        free.append(index)
        return node.value
    }

    mutating func resize(_ newCapacity: Int) {
        capacity = max(newCapacity, 1)
        trim(to: capacity)
    }

    mutating func trim(to limit: Int) {
        let target = max(limit, 0)
        while lookup.count > target, let last = tail, let node = nodes[last] {
            unlink(last)
            lookup[node.key] = nil
            nodes[last] = nil
            free.append(last)
        }
        if lookup.isEmpty { removeAll() }
    }

    mutating func removeAll() {
        nodes.removeAll()
        free.removeAll()
        lookup.removeAll()
        head = nil
        tail = nil
    }

    private mutating func unlink(_ index: Int) {
        guard let node = nodes[index] else { return }
        if let previous = node.previous { nodes[previous]?.next = node.next } else { head = node.next }
        if let next = node.next { nodes[next]?.previous = node.previous } else { tail = node.previous }
        nodes[index]?.previous = nil
        nodes[index]?.next = nil
    }

    private mutating func pushFront(_ index: Int) {
        nodes[index]?.previous = nil
        nodes[index]?.next = head
        if let head { nodes[head]?.previous = index }
        head = index
        if tail == nil { tail = index }
    }
}
