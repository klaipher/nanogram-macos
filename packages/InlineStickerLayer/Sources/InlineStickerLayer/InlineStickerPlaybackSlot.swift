struct InlineStickerPlaybackSlot<Key: Equatable> {
    typealias Registration = (Int, Key)

    private(set) var current: Registration?

    mutating func replace(with next: Registration?, remove: (Int, Key) -> Void) {
        let previous = current
        current = next
        if let previous {
            remove(previous.0, previous.1)
        }
    }

    func shouldDetach(_ expected: Registration, hasWindow: Bool) -> Bool {
        guard !hasWindow, let current else { return false }
        return current == expected
    }
}
