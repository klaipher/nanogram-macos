import AppKit
import SwiftSignalKit
import QuartzCore

public struct DisplayLinkRatePlan: Equatable {
    public let minimum: Int
    public let maximum: Int
    public let preferred: Int

    public static let lowestFramesPerSecond = 15

    /// The most frames per second one display is asked to deliver: its maximum, capped by the user limit.
    public static func ceiling(screenMaximum: Int, limit: Int? = nil) -> Int {
        var ceiling = max(1, screenMaximum)
        if let limit = limit {
            ceiling = min(ceiling, max(1, limit))
        }
        return ceiling
    }

    /// Seconds between two updates of one client, nil when it runs on every display link event. UI clocks (animations
    /// and the default `ConstantDisplayLinkAnimator`) run at half their rate while `reduced` (Low Power Mode, thermal
    /// pressure); they keep real-time speed, only the number of frames drops. Content clocks (video, Lottie, GIF,
    /// sound-synced) are never slowed here: content that wants to cut its own rate reads `DisplayLinkPowerPolicy`.
    public static func secondsPerFrame(for rate: SharedDisplayLinkDriver.FramesPerSecond, isContent: Bool, ceiling: Int, reduced: Bool) -> Double? {
        let halves = reduced && !isContent
        switch rate {
        case .max:
            return halves ? 1.0 / Double(max(1, ceiling / 2)) : nil
        case let .fps(value):
            let base = max(1, value)
            return 1.0 / Double(halves ? max(1, base / 2) : base)
        }
    }

    /// Rate for one display. `requested` are UI clocks, `content` content clocks (see `secondsPerFrame`).
    public static func make(requested: [SharedDisplayLinkDriver.FramesPerSecond], content: [SharedDisplayLinkDriver.FramesPerSecond] = [], screenMaximum: Int, limit: Int? = nil, reduced: Bool = false) -> DisplayLinkRatePlan {
        let ceiling = self.ceiling(screenMaximum: screenMaximum, limit: limit)
        func highestRate(in rates: [SharedDisplayLinkDriver.FramesPerSecond], halved: Bool) -> Int {
            var highest = 0
            for rate in rates {
                let base: Int
                switch rate {
                case .max:
                    base = ceiling
                case let .fps(value):
                    base = max(1, value)
                }
                highest = max(highest, halved ? max(1, base / 2) : base)
                if highest >= ceiling { return ceiling }
            }
            return highest
        }
        var preferred = highestRate(in: requested, halved: reduced)
        if preferred < ceiling {
            preferred = max(preferred, highestRate(in: content, halved: false))
        }
        if preferred == 0 {
            preferred = min(reduced ? 30 : 60, ceiling)
        }
        let minimum = max(preferred / 2, min(preferred, lowestFramesPerSecond))
        return DisplayLinkRatePlan(minimum: minimum, maximum: preferred, preferred: preferred)
    }

    @available(macOS 12.0, *)
    var frameRateRange: CAFrameRateRange {
        return CAFrameRateRange(minimum: Float(self.minimum), maximum: Float(self.maximum), preferred: Float(self.preferred))
    }
}

struct DisplayLinkFrameAccumulator {
    private(set) var accumulated: Double = 0

    mutating func advance(by elapsed: Double, secondsPerFrame: Double) -> Bool {
        self.accumulated += elapsed
        if self.accumulated >= secondsPerFrame * 0.95 {
            let remainder = self.accumulated - secondsPerFrame
            self.accumulated = remainder > 0 && remainder < secondsPerFrame ? remainder : 0
            return true
        }
        return false
    }
}

struct DisplayLinkDropCounter {
    private(set) var frames = 0
    private(set) var droppedFrames = 0
    private var lastTimestamp: Double?
    private var lastInterval = 0.0
    private var intervals = 0
    private var delayed = 0
    private var activeTime = 0.0
    private(set) var lostTime = 0.0
    private var worstGap = 0.0
    private var longestBatch = 0.0
    private(set) var slowBatches = 0
    private(set) var peakClients = 0

    var millisecondsPerSecond: Double {
        activeTime > 0 ? lostTime * 1000 / activeTime : 0
    }

    mutating func reset() {
        lastTimestamp = nil
    }

    mutating func record(timestamp: Double, interval: Double) -> Double? {
        guard timestamp.isFinite, interval.isFinite, interval > 0 else {
            reset()
            return nil
        }
        defer {
            lastTimestamp = timestamp
            lastInterval = interval
        }
        frames += 1
        guard let last = lastTimestamp, timestamp > last else {
            return nil
        }
        let gap = timestamp - last
        guard gap < 1 else { return nil }
        activeTime += gap
        intervals += 1
        worstGap = max(worstGap, gap)
        if gap > lastInterval * 1.5 {
            delayed += 1
            lostTime += gap - lastInterval
            droppedFrames += max(0, Int(min(1000, (gap / lastInterval).rounded())) - 1)
        }
        return gap
    }

    mutating func recordWork(seconds: Double, clients: Int) {
        peakClients = max(peakClients, clients)
        longestBatch = max(longestBatch, seconds)
        if seconds >= 0.005 { slowBatches += 1 }
    }

    mutating func takeSummary() -> DisplayLinkDropCounter? {
        guard activeTime >= 5 else { return nil }
        let result = self
        intervals = 0
        delayed = 0
        activeTime = 0
        lostTime = 0
        worstGap = 0
        longestBatch = 0
        slowBatches = 0
        peakClients = 0
        return result
    }

    func summary(preferred: Int, reduced: Bool) -> String {
        String(format: "UIClock shared intervals=%ld activeS=%.2f late=%ld gapMsPerS=%.2f maxGapMs=%.2f batches5ms=%ld maxBatchMs=%.2f peakClients=%ld preferred=%ld reduced=%d", intervals, activeTime, delayed, millisecondsPerSecond, worstGap * 1000, slowBatches, longestBatch * 1000, peakClients, preferred, reduced ? 1 : 0)
    }
}

/// The single policy for "the system asks apps to use less power" (Low Power Mode or serious/critical thermal state).
/// The display link driver reads it for the `.max` ceiling; content clocks (Lottie, video) read `systemReducesRate`
/// and observe changes with `observe`, instead of keeping their own monitors.
public enum DisplayLinkPowerPolicy {
    public static func reducesRate(isLowPowerModeEnabled: Bool, thermalState: ProcessInfo.ThermalState) -> Bool {
        return isLowPowerModeEnabled || thermalState.rawValue >= ProcessInfo.ThermalState.serious.rawValue
    }

    public static var systemReducesRate: Bool {
        var lowPower = false
        if #available(macOS 12.0, *) {
            lowPower = ProcessInfo.processInfo.isLowPowerModeEnabled
        }
        return reducesRate(isLowPowerModeEnabled: lowPower, thermalState: ProcessInfo.processInfo.thermalState)
    }

    /// The notifications that can change `systemReducesRate` (Low Power Mode only exists on macOS 12+).
    public static var notificationNames: [Notification.Name] {
        var names = [ProcessInfo.thermalStateDidChangeNotification]
        if #available(macOS 12.0, *) {
            names.append(Notification.Name.NSProcessInfoPowerStateDidChange)
        }
        return names
    }

    /// Calls `handler` on the main queue whenever the reduced state flips; it is not called for the current value.
    /// Keep the returned observation alive for as long as the handler is wanted.
    public static func observe(center: NotificationCenter = .default, reading: @escaping () -> Bool = { DisplayLinkPowerPolicy.systemReducesRate }, _ handler: @escaping (Bool) -> Void) -> DisplayLinkPowerObservation {
        return DisplayLinkPowerObservation(center: center, reading: reading, handler: handler)
    }
}

public final class DisplayLinkPowerObservation: NSObject {
    private let center: NotificationCenter
    private let reading: () -> Bool
    private let handler: (Bool) -> Void
    private var last: Bool
    /// The reduced state read when the observation began; the first change reported is relative to it.
    public let initialValue: Bool

    fileprivate init(center: NotificationCenter, reading: @escaping () -> Bool, handler: @escaping (Bool) -> Void) {
        self.center = center
        self.last = reading()
        self.initialValue = self.last
        self.reading = reading
        self.handler = handler
        super.init()
        for name in DisplayLinkPowerPolicy.notificationNames {
            center.addObserver(self, selector: #selector(self.powerChanged(_:)), name: name, object: nil)
        }
    }

    @objc private func powerChanged(_ notification: Notification) {
        Queue.mainQueue().async { [weak self] in
            guard let self else { return }
            let value = self.reading()
            guard self.last != value else { return }
            self.last = value
            self.handler(value)
        }
    }

    deinit {
        self.center.removeObserver(self)
    }
}

protocol SharedDisplayLinkSource: AnyObject {
    var onFrame: ((_ timestamp: Double, _ targetTimestamp: Double) -> Void)? { get set }
    var maximumFramesPerSecond: Int { get }
    var isPaused: Bool { get set }
    func setScreen(_ screen: NSScreen?)
    func apply(_ plan: DisplayLinkRatePlan)
}

func makeDefaultSharedDisplayLinkSource() -> SharedDisplayLinkSource? {
    if #available(macOS 14.0, *) {
        return ScreenDisplayLinkSource()
    }
    return nil
}

/// A vsync stand-in that ticks from a main-queue timer. A real display link never fires while the display is asleep
/// or locked, so tests that wait for lottie frames to advance use this one (SharedDisplayLinkDriver.useTimerSource).
final class TimerDisplayLinkSource: SharedDisplayLinkSource {
    var onFrame: ((Double, Double) -> Void)?
    let maximumFramesPerSecond: Int = 60
    private var timer: DispatchSourceTimer?
    private var framesPerSecond = 60

    var isPaused: Bool = true {
        didSet {
            if self.isPaused != oldValue {
                self.restart()
            }
        }
    }

    deinit {
        self.timer?.cancel()
    }

    func setScreen(_ screen: NSScreen?) {
    }

    func apply(_ plan: DisplayLinkRatePlan) {
        if self.framesPerSecond != plan.preferred {
            self.framesPerSecond = max(1, plan.preferred)
            self.restart()
        }
    }

    private func restart() {
        self.timer?.cancel()
        self.timer = nil
        guard !self.isPaused else {
            return
        }
        let interval = 1.0 / Double(self.framesPerSecond)
        let timer = DispatchSource.makeTimerSource(queue: .main)
        timer.schedule(deadline: .now() + interval, repeating: interval)
        timer.setEventHandler { [weak self] in
            let now = ProcessInfo.processInfo.systemUptime
            self?.onFrame?(now, now + interval)
        }
        timer.resume()
        self.timer = timer
    }
}

@available(macOS 14.0, *)
final class ScreenDisplayLinkSource: SharedDisplayLinkSource {
    private final class Target: NSObject {
        weak var owner: ScreenDisplayLinkSource?

        @objc func tick(_ link: CADisplayLink) {
            self.owner?.onFrame?(link.timestamp, link.targetTimestamp)
        }
    }

    var onFrame: ((Double, Double) -> Void)?
    private let target = Target()
    private var link: CADisplayLink?
    private var screen: NSScreen?
    private var displayID: CGDirectDisplayID?
    private var plan: DisplayLinkRatePlan?

    var isPaused: Bool = true {
        didSet {
            self.link?.isPaused = self.isPaused
        }
    }

    init() {
        self.target.owner = self
    }

    deinit {
        self.link?.invalidate()
    }

    var maximumFramesPerSecond: Int {
        let value = (self.screen ?? NSScreen.main)?.maximumFramesPerSecond ?? 60
        return value > 0 ? value : 60
    }

    func setScreen(_ screen: NSScreen?) {
        guard let screen = screen ?? NSScreen.main else {
            return
        }
        let displayID = screen.displayLinkDisplayID
        if self.link != nil && displayID == self.displayID {
            self.screen = screen
            return
        }
        self.link?.invalidate()
        self.screen = screen
        self.displayID = displayID
        let link = screen.displayLink(target: self.target, selector: #selector(Target.tick(_:)))
        if let plan = self.plan {
            link.preferredFrameRateRange = plan.frameRateRange
        }
        link.isPaused = self.isPaused
        link.add(to: .main, forMode: .common)
        self.link = link
    }

    func apply(_ plan: DisplayLinkRatePlan) {
        if self.link == nil {
            self.setScreen(nil)
        }
        if self.plan != plan {
            self.plan = plan
            self.link?.preferredFrameRateRange = plan.frameRateRange
        }
    }
}

extension NSScreen {
    var displayLinkDisplayID: CGDirectDisplayID {
        if let number = self.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber {
            return CGDirectDisplayID(number.uint32Value)
        }
        return CGMainDisplayID()
    }
}
