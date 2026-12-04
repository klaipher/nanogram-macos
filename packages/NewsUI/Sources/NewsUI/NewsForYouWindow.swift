import Foundation
import CoreGraphics
import Postbox
import TelegramCore

func newsForYouItemsShowingInterests(_ items: [EngineForYouItem], hasBlockOutside: Bool) -> [EngineForYouItem] {
    var result: [EngineForYouItem] = []
    var hasInterests = false
    for item in items {
        if case .interests = item {
            if hasInterests {
                continue
            }
            hasInterests = true
        }
        result.append(item)
    }
    if !hasInterests && !hasBlockOutside {
        result.insert(.interests, at: 0)
    }
    return result
}

func newsForYouPostIdentities(_ items: [EngineForYouItem]) -> [String] {
    var identities: [String] = []
    for item in items {
        if case let .post(entry) = item {
            identities.append(newsPostIdentity(entry))
        }
    }
    return identities
}

func newsTopmostVisibleRowIndex(rows: [(index: Int, frame: CGRect)], viewport: CGRect) -> Int? {
    var result: Int?
    for row in rows where row.frame.maxY > viewport.minY + 1.0 && row.frame.minY < viewport.maxY - 1.0 {
        if let current = result, current <= row.index {
            continue
        }
        result = row.index
    }
    return result
}

func newsRowsDroppedAbove(left: [AnyHashable], right: [AnyHashable]) -> Bool {
    let kept = Set(right)
    return (left.firstIndex(where: { kept.contains($0) }) ?? 0) > 0
}

struct NewsForYouLoadAboveGate {
    private var asked: (firstItem: AnyHashable?, readingPosition: MessageId?)?

    mutating func shouldAsk(hasItemsAbove: Bool, firstItem: AnyHashable?, readingPosition: MessageId?) -> Bool {
        guard hasItemsAbove else {
            self.asked = nil
            return false
        }
        if let asked = self.asked, asked.firstItem == firstItem, asked.readingPosition == readingPosition {
            return false
        }
        self.asked = (firstItem, readingPosition)
        return true
    }
}

func newsAddedIsBeingRead(isShown: Bool, isSearchActive: Bool, isAddedSelected: Bool, applicationIsActive: Bool, windowIsKey: Bool, windowIsVisible: Bool) -> Bool {
    return isShown && !isSearchActive && isAddedSelected && applicationIsActive && windowIsKey && windowIsVisible
}

struct NewsAddedReadFlush {
    private(set) var isBeingRead = false

    mutating func update(isBeingRead: Bool) -> Bool {
        let stopped = self.isBeingRead && !isBeingRead
        self.isBeingRead = isBeingRead
        return stopped
    }
}
