struct InlineStickerPlaybackSlot<Key: Equatable> {
    typealias Registration = (Int, Key)

    private(set) var revision: UInt64 = 0
    private(set) var current: Registration?

    mutating func replace(with next: Registration?, remove: (Int, Key) -> Void) {
        let previous = current
        revision &+= 1
        current = next
        if let previous {
            remove(previous.0, previous.1)
        }
    }

    func shouldDetach(_ expectedRevision: UInt64, hasWindow: Bool) -> Bool {
        return !hasWindow && current != nil && revision == expectedRevision
    }
}
