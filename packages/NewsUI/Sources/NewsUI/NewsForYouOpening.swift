import Foundation

struct NewsForYouOpening {
    private(set) var lastRefreshTime: TimeInterval?

    mutating func shouldRefresh(hasPosts: Bool, isRefreshing: Bool, now: TimeInterval) -> Bool {
        guard !isRefreshing else { return false }
        guard hasPosts else {
            if lastRefreshTime == nil {
                lastRefreshTime = now
            }
            return false
        }
        if let lastRefreshTime, now >= lastRefreshTime, now - lastRefreshTime < 600 {
            return false
        }
        lastRefreshTime = now
        return true
    }

    mutating func noteRefresh(now: TimeInterval) {
        lastRefreshTime = now
    }
}

struct NewsForYouUnseenPosts {
    private var ids: Set<AnyHashable> = []

    mutating func add(_ newIds: Set<AnyHashable>) {
        ids.formUnion(newIds)
    }

    mutating func clear() {
        ids.removeAll()
    }

    mutating func hasPostsAbove(rows: [AnyHashable], firstVisible: Int?, firstFullyVisible: Int?, atTop: Bool, above: [AnyHashable] = []) -> Bool {
        guard !ids.isEmpty else { return false }
        if atTop && above.isEmpty {
            clear()
            return false
        }
        let rows = above + rows
        ids.formIntersection(rows.prefix(firstFullyVisible.map { $0 + above.count } ?? rows.count))
        guard let firstVisible else { return false }
        return !ids.isDisjoint(with: rows.prefix(firstVisible + above.count))
    }

    var isEmpty: Bool {
        ids.isEmpty
    }
}

func newsForYouPrependedPostIds(_ ids: [AnyHashable], known: Set<AnyHashable>) -> Set<AnyHashable> {
    Set(ids.prefix { !known.contains($0) })
}
