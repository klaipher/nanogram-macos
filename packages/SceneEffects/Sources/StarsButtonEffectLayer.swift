import Cocoa
import TGUIKit
import ColorPalette
import TelegramTheme
import LoomNative

public final class StarsButtonEffectLayer: SimpleLayer {
    fileprivate static let whiteParticle: CGImage = TelegramThemeHooks.shared.image(.starReactionParticle).precomposed(.white)

    private static let sparkleStyle = SparkleFieldLayer.Style(count: 30, cycleDuration: 1.5, opacityCurve: [0.0, 1.0, 1.0, 0.0], drift: 15, positionsPerSparkle: 4, shape: .circle)

    public let fieldLayer = SparkleFieldLayer(style: StarsButtonEffectLayer.sparkleStyle)

    private var currentSize: CGSize?
    public var color: NSColor = NSColor(0xffbe27) {
        didSet {
            if let size = self.currentSize {
                self.refresh(size: size)
            }
        }
    }

    public var isPlaying: Bool {
        get { self.fieldLayer.isPlaying }
        set { self.fieldLayer.isPlaying = newValue }
    }

    public override init() {
        super.init()
        self.addSublayer(self.fieldLayer)
    }

    public override init(layer: Any) {
        super.init(layer: layer)
    }

    public required convenience init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private func refresh(size: CGSize) {
        let shown = theme.contentFilter.apply(self.color).withAlphaComponent(1.0)
        self.fieldLayer.frame = CGRect(origin: .zero, size: size)
        self.fieldLayer.update(image: StarsButtonEffectLayer.whiteParticle, color: shown.cgColor, scale: 0.1, scaleRange: 0.08, size: size, areaSize: CGSize(width: size.width * 0.7, height: size.height * 0.7))
    }

    public func update(size: CGSize) {
        self.currentSize = size
        self.refresh(size: size)
    }
}
