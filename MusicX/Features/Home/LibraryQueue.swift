enum LibraryQueue {
    static func successor<Song>(in queue: [Song], after index: Int, loops: Bool) -> Song? {
        guard queue.indices.contains(index) else { return nil }
        if index + 1 < queue.count { return queue[index + 1] }
        return loops ? queue.first : nil
    }
}

enum PlaybackOrder: Int, CaseIterable {
    case sequential = 0, listLoop = 1, singleLoop = 2, shuffle = 3

    init(stored: Int) { self = Self(rawValue: stored) ?? .sequential }

    var next: Self { Self(rawValue: (rawValue + 1) % Self.allCases.count) ?? .sequential }

    var title: String {
        switch self {
        case .sequential: "顺序播放"
        case .listLoop: "列表循环"
        case .singleLoop: "单曲循环"
        case .shuffle: "随机播放"
        }
    }

    var symbol: String {
        switch self {
        case .sequential: "arrow.right"
        case .listLoop: "repeat"
        case .singleLoop: "repeat.1"
        case .shuffle: "shuffle"
        }
    }

    func adjacentIndex(count: Int, index: Int, offset: Int) -> Int? {
        guard count > 0, (0..<count).contains(index), offset == -1 || offset == 1 else { return nil }
        let target = index + offset
        if (0..<count).contains(target) { return target }
        return self == .listLoop ? (offset > 0 ? 0 : count - 1) : nil
    }

    func finishIndex(count: Int, index: Int) -> Int? {
        if self == .singleLoop { return (0..<count).contains(index) ? index : nil }
        if self == .shuffle { return nil }
        return adjacentIndex(count: count, index: index, offset: 1)
    }

    func failureIndices(count: Int, index: Int) -> [Int] {
        guard (0..<count).contains(index), self != .singleLoop else { return [] }
        let following = Array((index + 1)..<count)
        if self == .listLoop { return following + Array(0..<index) }
        if self == .shuffle { return Array(0..<count).filter { $0 != index } }
        return following
    }
}

enum ShuffleCycle {
    static func candidates<ID: Hashable>(in ids: [ID], current: ID, visited: inout Set<ID>) -> [ID] {
        let available = ids.filter { $0 != current }
        visited.formIntersection(Set(ids))
        visited.insert(current)
        let fresh = available.filter { !visited.contains($0) }
        if !fresh.isEmpty { return fresh }
        visited = [current]
        return available
    }
}

extension PlaybackOrder {
    /// Unknown stream lifetimes receive a 15-second lease. Resolve at most one
    /// predictable successor in the last ten seconds, not at track start.
    func prefetchIndex(count: Int, index: Int, position: Double, duration: Double) -> Int? {
        guard position.isFinite, duration.isFinite, position >= 0, duration > 0,
              duration - position > 0, duration - position <= 10,
              self != .shuffle, self != .singleLoop,
              let next = finishIndex(count: count, index: index), next != index else { return nil }
        return next
    }
}
