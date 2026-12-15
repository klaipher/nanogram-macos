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

    mutating func hasPostsAbove<S: Sequence>(rows: S, firstVisible: Int?, firstFullyVisible: Int?, atTop: Bool, above: [AnyHashable] = []) -> Bool where S.Element == AnyHashable {
        guard !ids.isEmpty else { return false }
        if atTop && above.isEmpty {
            clear()
            return false
        }
        let all = [AnySequence(above), AnySequence(rows)].joined()
        if let firstFullyVisible {
            ids.formIntersection(all.prefix(firstFullyVisible + above.count))
        } else {
            ids.formIntersection(all)
        }
        guard let firstVisible else { return false }
        return !ids.isDisjoint(with: all.prefix(firstVisible + above.count))
    }

    var isEmpty: Bool {
        ids.isEmpty
    }
}

func newsForYouPrependedPostIds(_ ids: [AnyHashable], known: Set<AnyHashable>) -> Set<AnyHashable> {
    Set(ids.prefix { !known.contains($0) })
}
