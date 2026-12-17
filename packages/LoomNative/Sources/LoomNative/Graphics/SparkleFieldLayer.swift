import Cocoa
import QuartzCore
import SwiftSignalKit

public final class SparkleFieldLayer: SimpleLayer {
    public enum Shape: Equatable, Sendable {
        case circle
        case rectangle
    }

    public struct Style: Equatable, Sendable {
        public var count: Int
        public var cycleDuration: CFTimeInterval
        public var opacityCurve: [Double]
        public var drift: CGFloat
        public var positionsPerSparkle: Int
        public var shape: Shape

        public init(count: Int, cycleDuration: CFTimeInterval, opacityCurve: [Double], drift: CGFloat = 0, positionsPerSparkle: Int = 4, shape: Shape) {
            self.count = count
            self.cycleDuration = cycleDuration
            self.opacityCurve = opacityCurve
            self.drift = drift
            self.positionsPerSparkle = positionsPerSparkle
            self.shape = shape
        }
    }

    public static let fadeOutDuration: CFTimeInterval = 0.3
    public static let frameRateRange = CAFrameRateRange(minimum: 15, maximum: 30, preferred: 30)
    public static let opacityKey = "sparkle.opacity"
    public static let positionKey = "sparkle.position"
    public static let animationKeys = [opacityKey, positionKey]

    private var clock: SharedDisplayLinkDriver.Link?
    private let configuration: Style
    private let containerLayer = SimpleLayer()
    private var sparkles: [SimpleLayer] = []
    private var fadeGeneration: Int = 0
    private var areaSize: CGSize = .zero
    private var currentImage: CGImage?
    private var currentColor: CGColor?
    private var currentSide: CGFloat?
    private var currentSideRange: CGFloat?
    private var currentSize: CGSize?

    public var isPlaying: Bool = true {
        didSet {
            if self.isPlaying != oldValue {
                self.updatePlayback()
            }
        }
    }

    public init(style: Style) {
        self.configuration = style
        super.init()
        self.addSublayer(self.containerLayer)
        self.didEnterHierarchy = { [weak self] in self?.syncClock() }
        self.didExitHierarchy = { [weak self] in self?.syncClock() }
    }

    deinit {
        self.clock?.invalidate()
    }

    private func syncClock() {
        if self.isInHierarchy && self.isPlaying && !self.sparkles.isEmpty {
            guard self.clock == nil else { return }
            self.containerLayer.speed = 0
            self.containerLayer.timeOffset = CACurrentMediaTime()
            self.clock = SharedDisplayLinkDriver.shared.add(framesPerSecond: .fps(30), target: { [weak self] in
                DisplayLinkTarget.hosting(self)
            }, { [weak self] _ in
                self?.containerLayer.timeOffset = CACurrentMediaTime()
            })
        } else if let clock = self.clock {
            clock.invalidate()
            self.clock = nil
            self.containerLayer.speed = 1
            self.containerLayer.timeOffset = 0
        }
    }

    public override init(layer: Any) {
        self.configuration = (layer as? SparkleFieldLayer)?.configuration ?? Style(count: 0, cycleDuration: 1, opacityCurve: [0, 0], shape: .circle)
        super.init(layer: layer)
    }

    public required convenience init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    public static func positions(index: Int, count: Int, shape: Shape, areaSize: CGSize, center: CGPoint) -> [CGPoint] {
        var state = UInt64(truncatingIfNeeded: index &+ 1) &* 0x9E37_79B9_7F4A_7C15
        func next() -> CGFloat {
            state = state &* 6364136223846793005 &+ 1442695040888963407
            return CGFloat((state >> 33) & 0xFFFFFF) / CGFloat(0xFFFFFF)
        }
        return (0 ..< max(0, count)).map { _ in
            switch shape {
            case .circle:
                let radius = min(areaSize.width, areaSize.height) / 2.0
                let angle = next() * .pi * 2.0
                let distance = radius * next().squareRoot()
                return CGPoint(x: center.x + cos(angle) * distance, y: center.y + sin(angle) * distance)
            case .rectangle:
                return CGPoint(x: center.x + (next() - 0.5) * areaSize.width, y: center.y + (next() - 0.5) * areaSize.height)
            }
        }
    }

    private static func angles(index: Int, count: Int) -> [CGFloat] {
        var state = (UInt64(truncatingIfNeeded: index &+ 101) &* 0xBF58_476D_1CE4_E5B9) | 1
        return (0 ..< max(0, count)).map { _ in
            state = state &* 6364136223846793005 &+ 1442695040888963407
            return CGFloat((state >> 33) & 0xFFFFFF) / CGFloat(0xFFFFFF) * .pi * 2.0
        }
    }

    private static func tinted(_ image: CGImage, color: CGColor) -> CGImage? {
        guard let context = CGContext(data: nil, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue) else { return nil }
        let rect = CGRect(x: 0, y: 0, width: image.width, height: image.height)
        context.draw(image, in: rect)
        context.setBlendMode(.sourceIn)
        context.setFillColor(color)
        context.fill(rect)
        return context.makeImage()
    }

    public func update(image: CGImage?, color: CGColor, scale: CGFloat, scaleRange: CGFloat, size: CGSize, areaSize: CGSize) {
        let side = CGFloat(image?.width ?? 48) * scale
        let sideRange = CGFloat(image?.width ?? 48) * scaleRange
        let needsSetup = self.sparkles.isEmpty
        let imageChanged = self.currentImage !== image
        let colorChanged = self.currentColor != color
        let sizeChanged = self.currentSize != size || self.areaSize != areaSize || self.currentSide != side || self.currentSideRange != sideRange
        guard needsSetup || imageChanged || colorChanged || sizeChanged else { return }
        if needsSetup {
            for _ in 0 ..< max(0, self.configuration.count) {
                let sparkle = SimpleLayer()
                sparkle.opacity = 0
                self.containerLayer.addSublayer(sparkle)
                self.sparkles.append(sparkle)
            }
        }
        self.syncClock()
        self.currentImage = image
        self.currentColor = color
        self.currentSize = size
        self.areaSize = areaSize
        self.currentSide = side
        self.currentSideRange = sideRange

        if needsSetup || imageChanged || colorChanged {
            let tinted = image.flatMap { SparkleFieldLayer.tinted($0, color: color) }
            for sparkle in self.sparkles {
                sparkle.contents = tinted
            }
        }
        guard needsSetup || sizeChanged else { return }
        self.containerLayer.frame = CGRect(origin: .zero, size: size)
        let center = CGPoint(x: size.width / 2.0, y: size.height / 2.0)
        for (index, sparkle) in self.sparkles.enumerated() {
            let spread = self.configuration.count > 1 ? (CGFloat(index) / CGFloat(self.configuration.count - 1)) * 2.0 - 1.0 : 0
            let value = max(1.0, side + spread * sideRange)
            sparkle.bounds = CGRect(origin: .zero, size: CGSize(width: value, height: value))
            sparkle.position = center
        }
        if self.isPlaying {
            self.containerLayer.opacity = 1
            self.removeAnimations()
            self.addAnimations()
        }
    }

    private func addAnimations() {
        let style = self.configuration
        let now = self.containerLayer.convertTime(CACurrentMediaTime(), from: nil)
        let stagger = style.cycleDuration / Double(max(1, style.count))
        let center = CGPoint(x: (self.currentSize?.width ?? 0) / 2.0, y: (self.currentSize?.height ?? 0) / 2.0)
        let cycles = max(1, style.positionsPerSparkle)
        let curveCount = max(2, style.opacityCurve.count)
        let curve = style.opacityCurve.count >= 2 ? style.opacityCurve : [0, 0]
        for (index, sparkle) in self.sparkles.enumerated() {
            let begin = now - stagger * Double(index)

            let opacity = CAKeyframeAnimation(keyPath: "opacity")
            opacity.values = curve
            opacity.keyTimes = (0 ..< curveCount).map { NSNumber(value: Double($0) / Double(curveCount - 1)) }
            opacity.duration = style.cycleDuration
            opacity.repeatCount = .infinity
            opacity.beginTime = begin
            opacity.isRemovedOnCompletion = false
            opacity.preferredFrameRateRange = SparkleFieldLayer.frameRateRange
            sparkle.add(opacity, forKey: SparkleFieldLayer.opacityKey)

            let starts = SparkleFieldLayer.positions(index: index, count: cycles, shape: style.shape, areaSize: self.areaSize, center: center)
            let angles = SparkleFieldLayer.angles(index: index, count: cycles)
            var values: [NSValue] = []
            var keyTimes: [NSNumber] = []
            let epsilon = 0.0001
            for cycle in 0 ..< cycles {
                let start = starts[cycle]
                let end = CGPoint(x: start.x + cos(angles[cycle]) * style.drift, y: start.y + sin(angles[cycle]) * style.drift)
                values.append(NSValue(point: start))
                keyTimes.append(NSNumber(value: Double(cycle) / Double(cycles)))
                values.append(NSValue(point: end))
                let boundary = Double(cycle + 1) / Double(cycles)
                keyTimes.append(NSNumber(value: cycle == cycles - 1 ? 1.0 : boundary - epsilon))
            }
            let position = CAKeyframeAnimation(keyPath: "position")
            position.values = values
            position.keyTimes = keyTimes
            position.calculationMode = .linear
            position.duration = style.cycleDuration * Double(cycles)
            position.repeatCount = .infinity
            position.beginTime = begin
            position.isRemovedOnCompletion = false
            position.preferredFrameRateRange = SparkleFieldLayer.frameRateRange
            sparkle.add(position, forKey: SparkleFieldLayer.positionKey)
        }
    }

    private func removeAnimations() {
        for sparkle in self.sparkles {
            sparkle.removeAllAnimations()
        }
    }

    private func updatePlayback() {
        self.syncClock()
        self.fadeGeneration &+= 1
        let generation = self.fadeGeneration
        guard !self.sparkles.isEmpty else { return }
        if self.isPlaying {
            self.removeAnimations()
            self.containerLayer.removeAnimation(forKey: "fade")
            self.containerLayer.opacity = 1
            self.addAnimations()
        } else {
            let fade = CABasicAnimation(keyPath: "opacity")
            fade.fromValue = self.containerLayer.presentation()?.opacity ?? 1
            fade.toValue = 0
            fade.duration = SparkleFieldLayer.fadeOutDuration
            fade.preferredFrameRateRange = SparkleFieldLayer.frameRateRange
            self.containerLayer.opacity = 0
            self.containerLayer.add(fade, forKey: "fade")
            Queue.mainQueue().after(SparkleFieldLayer.fadeOutDuration) { [weak self] in
                guard let self, self.fadeGeneration == generation, !self.isPlaying else { return }
                self.removeAnimations()
            }
        }
    }
}
