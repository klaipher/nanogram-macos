import Cocoa
import CoreVideo
import XCTest

private final class DisplayLinkTicks: @unchecked Sendable {
    private let lock = NSLock()
    private var count = 0

    func tick() {
        lock.lock()
        count += 1
        lock.unlock()
    }

    var value: Int {
        lock.lock()
        defer { lock.unlock() }
        return count
    }
}

private func displayLinkSilence(wait: TimeInterval) -> String? {
    var created: CVDisplayLink?
    guard CVDisplayLinkCreateWithActiveCGDisplays(&created) == kCVReturnSuccess, let link = created else {
        return "no CVDisplayLink can be made for the active displays"
    }
    let ticks = DisplayLinkTicks()
    CVDisplayLinkSetOutputHandler(link) { _, _, _, _, _ in
        ticks.tick()
        return kCVReturnSuccess
    }
    guard CVDisplayLinkStart(link) == kCVReturnSuccess else {
        return "the CVDisplayLink of the active displays does not start"
    }
    defer { CVDisplayLinkStop(link) }
    let deadline = Date().addingTimeInterval(wait)
    while Date() < deadline {
        if ticks.value >= 2 {
            return nil
        }
        Thread.sleep(forTimeInterval: 0.01)
    }
    return String(format: "the CVDisplayLink of the active displays sent fewer than two frames in %.1f s", wait)
}

func displayUnavailableReason(waitingForFrames wait: TimeInterval = 0.5) -> String? {
    let display = CGMainDisplayID()
    if CGDisplayIsAsleep(display) != 0 {
        return "the main display (\(display)) is asleep"
    }
    if CGDisplayIsActive(display) == 0 {
        return "the main display (\(display)) is not active"
    }
    if let session = CGSessionCopyCurrentDictionary().map({ $0 as NSDictionary }) {
        if (session["kCGSSessionOnConsoleKey"] as? Bool) == false {
            return "this login session is not on the console"
        }
        if (session["CGSSessionScreenIsLocked"] as? Bool) == true {
            return "the screen is locked"
        }
    }
    return displayLinkSilence(wait: wait)
}

func skipUnlessTheDisplayShowsWindows(_ needs: String) throws {
    if let reason = displayUnavailableReason() {
        throw XCTSkip("\(needs) needs an awake, unlocked display that sends display-link frames, and \(reason)")
    }
}
