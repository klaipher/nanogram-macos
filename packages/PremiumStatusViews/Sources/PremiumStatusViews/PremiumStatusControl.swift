import Foundation
import LoomNative
import SwiftSignalKit
import TelegramCore
import Postbox
import QuartzCore
import AppKit
import LottiePlayer
import ColorPalette
import InlineStickers
import TelegramUtils
import TelegramTheme
import InAppSettings
import InlineStickerLayer
import Localization


/// Sparkles of a collectible-gift emoji status. They used to be a `CAEmitterLayer`, which is simulated in WindowServer at
/// the display's maximum rate (120 Hz on ProMotion) and forces a window update per tick (WindowServer ~44% CPU while the
/// window was key). Now a fixed set of sublayers loops plain Core Animation keyframes, capped at 30 fps.
public final class StarsEffectLayer: SimpleLayer {
    static let sparkleCount = 9
    static let cycleDuration: CFTimeInterval = 1.5
    static let positionsPerSparkle = 4
    static let fadeOutDuration: CFTimeInterval = 0.3
    static let frameRateRange = CAFrameRateRange(minimum: 15, maximum: 30, preferred: 30)
    static let animationKeys = ["sparkle.opacity", "sparkle.position"]

    private static let particleImage: CGImage? = {
        guard let path = Bundle.main.path(forResource: "particle", ofType: "png") else { return nil }
        return NSImage(contentsOfFile: path)?._cgImage
    }()

    private let containerLayer = SimpleLayer()
    private var sparkles: [SimpleLayer] = []
    private var currentColor: CGColor?
    private var currentSize: CGSize?
    private var fadeGeneration: Int = 0

    public var isPlaying: Bool = true {
        didSet {
            if self.isPlaying != oldValue {
                self.updatePlayback()
            }
        }
    }

    public override init() {
        super.init()
        self.addSublayer(self.containerLayer)
    }

    public override init(layer: Any) {
        super.init(layer: layer)
    }

    public required convenience init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    /// Deterministic points inside the circle inscribed in `size`, for sparkle `index`.
    public static func positions(index: Int, size: CGSize) -> [CGPoint] {
        var state = UInt64(truncatingIfNeeded: index &+ 1) &* 0x9E37_79B9_7F4A_7C15
        func next() -> CGFloat {
            state = state &* 6364136223846793005 &+ 1442695040888963407
            return CGFloat((state >> 33) & 0xFFFFFF) / CGFloat(0xFFFFFF)
        }
        let radius = min(size.width, size.height) / 2.0
        return (0 ..< positionsPerSparkle).map { _ in
            let angle = next() * .pi * 2.0
            let distance = radius * next().squareRoot()
            return CGPoint(x: size.width / 2.0 + cos(angle) * distance, y: size.height / 2.0 + sin(angle) * distance)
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

    private func buildSparkles() {
        guard self.sparkles.isEmpty else { return }
        for _ in 0 ..< StarsEffectLayer.sparkleCount {
            let sparkle = SimpleLayer()
            sparkle.opacity = 0
            self.containerLayer.addSublayer(sparkle)
            self.sparkles.append(sparkle)
        }
    }

    private func addAnimations() {
        let now = self.containerLayer.convertTime(CACurrentMediaTime(), from: nil)
        let stagger = StarsEffectLayer.cycleDuration / Double(StarsEffectLayer.sparkleCount)
        let size = self.currentSize ?? .zero
        for (index, sparkle) in self.sparkles.enumerated() {
            // Negative begin times: every sparkle starts mid-cycle, so the effect is full at once.
            let begin = now - stagger * Double(index)

            let opacity = CAKeyframeAnimation(keyPath: "opacity")
            opacity.values = [0.0, 0.58, 0.58, 0.0]
            opacity.keyTimes = [0, 1.0 / 3.0, 2.0 / 3.0, 1.0] as [NSNumber]
            opacity.duration = StarsEffectLayer.cycleDuration
            opacity.repeatCount = .infinity
            opacity.beginTime = begin
            opacity.isRemovedOnCompletion = false
            opacity.preferredFrameRateRange = StarsEffectLayer.frameRateRange
            sparkle.add(opacity, forKey: StarsEffectLayer.animationKeys[0])

            // Moves to a new point only while invisible (the opacity cycle is 0 at every multiple of 1.5 s).
            let count = StarsEffectLayer.positionsPerSparkle
            let position = CAKeyframeAnimation(keyPath: "position")
            position.values = StarsEffectLayer.positions(index: index, size: size).map { NSValue(point: $0) }
            position.keyTimes = (0 ..< count).map { NSNumber(value: Double($0) / Double(count)) }
            position.calculationMode = .discrete
            position.duration = StarsEffectLayer.cycleDuration * Double(count)
            position.repeatCount = .infinity
            position.beginTime = begin
            position.isRemovedOnCompletion = false
            position.preferredFrameRateRange = StarsEffectLayer.frameRateRange
            sparkle.add(position, forKey: StarsEffectLayer.animationKeys[1])
        }
    }

    private func removeAnimations() {
        for sparkle in self.sparkles {
            sparkle.removeAllAnimations()
        }
    }

    private func updatePlayback() {
        self.fadeGeneration += 1
        let generation = self.fadeGeneration
        if self.isPlaying {
            guard !self.sparkles.isEmpty else { return }
            self.removeAnimations()
            self.containerLayer.removeAnimation(forKey: "fade")
            self.containerLayer.opacity = 1
            self.addAnimations()
        } else {
            guard !self.sparkles.isEmpty else { return }
            let fade = CABasicAnimation(keyPath: "opacity")
            fade.fromValue = self.containerLayer.presentation()?.opacity ?? 1
            fade.toValue = 0
            fade.duration = StarsEffectLayer.fadeOutDuration
            fade.preferredFrameRateRange = StarsEffectLayer.frameRateRange
            self.containerLayer.opacity = 0
            self.containerLayer.add(fade, forKey: "fade")
            DispatchQueue.main.asyncAfter(deadline: .now() + StarsEffectLayer.fadeOutDuration) { [weak self] in
                guard let self, self.fadeGeneration == generation, !self.isPlaying else { return }
                self.removeAnimations()
            }
        }
    }

    public func update(color: NSColor, size: CGSize) {
        let resolvedColor = color.cgColor
        let needsSetup = self.sparkles.isEmpty
        let colorChanged = self.currentColor != resolvedColor
        let sizeChanged = self.currentSize != size
        guard needsSetup || colorChanged || sizeChanged else {
            return
        }
        self.buildSparkles()
        self.currentColor = resolvedColor
        self.currentSize = size

        if needsSetup || colorChanged {
            let shown = theme.contentFilter.apply(color).withAlphaComponent(1.0).cgColor
            let image = StarsEffectLayer.particleImage.flatMap { StarsEffectLayer.tinted($0, color: shown) }
            for sparkle in self.sparkles {
                sparkle.contents = image
            }
        }
        if needsSetup || sizeChanged {
            self.containerLayer.frame = CGRect(origin: .zero, size: size)
            let scale = (size.width / 32.0) * 0.12
            let side = CGFloat(StarsEffectLayer.particleImage?.width ?? 48) * scale
            for (index, sparkle) in self.sparkles.enumerated() {
                // Scale variation of +-0.02 like the emitter's scaleRange.
                let variation = 1.0 + (CGFloat(index % 3) - 1.0) * 0.02 / scale
                sparkle.bounds = CGRect(origin: .zero, size: CGSize(width: side * variation, height: side * variation))
                sparkle.position = CGPoint(x: size.width / 2.0, y: size.height / 2.0)
            }
        }
        if self.isPlaying {
            self.containerLayer.opacity = 1
            self.removeAnimations()
            self.addAnimations()
        }
    }
}



protocol PremiumStatusRenderHost: AnyObject {
    var statusHostLayer: CALayer? { get }
    var statusHostSize: NSSize { get }
    func setStatusHostSize(_ size: NSSize)
    var statusHostAlpha: CGFloat { get }
    var statusVisibilityView: NSView? { get }
    var statusVisibleRect: NSRect { get }
    var statusWindow: NSWindow? { get }
    var statusExternalPlayable: Bool? { get }
    func statusClearTooltip()
    func statusDidUpdate()
}

final class PremiumStatusRenderer {
    private final class StatusConfiguration {
        let account: ObjectIdentifier
        let inlinePacksContext: ObjectIdentifier?
        let size: NSSize
        let loops: Bool
        let isSelected: Bool
        let tint: NSColor
        let hasCustomColor: Bool

        init(account: Account, inlinePacksContext: InlineStickersContext?, size: NSSize, loops: Bool, isSelected: Bool, color: NSColor?) {
            self.account = ObjectIdentifier(account)
            self.inlinePacksContext = inlinePacksContext.map(ObjectIdentifier.init)
            self.size = size
            self.loops = loops
            self.isSelected = isSelected
            self.tint = isSelected ? theme.colors.listSelectionText : color ?? theme.colors.accent
            self.hasCustomColor = color != nil
        }

        func matchesSource(account: Account, inlinePacksContext: InlineStickersContext?, loops: Bool) -> Bool {
            return self.account == ObjectIdentifier(account) && self.inlinePacksContext == inlinePacksContext.map(ObjectIdentifier.init) && self.loops == loops
        }

        func matches(account: Account, inlinePacksContext: InlineStickersContext?, size: NSSize, loops: Bool, isSelected: Bool, color: NSColor?, file: TelegramMediaFile?) -> Bool {
            guard matchesSource(account: account, inlinePacksContext: inlinePacksContext, loops: loops), self.size == size else {
                return false
            }
            let tint = isSelected ? theme.colors.listSelectionText : color ?? theme.colors.accent
            let sameTint = self.isSelected == isSelected && (self.tint === tint || self.tint.isEqual(tint))
            if sameTint && self.hasCustomColor == (color != nil) {
                return true
            }
            guard let file, !isDefaultStatusesPackId(file.emojiReference) else {
                return false
            }
            return !file.paintToText || sameTint
        }
    }

    private weak var host: PremiumStatusRenderHost?
    private(set) var imageLayer: SimpleLayer?
    private(set) var animateLayer: InlineStickerItemLayer?
    private var statusConfiguration: StatusConfiguration?
    private var statusSelected: Bool? = nil
    private(set) var starsLayer: StarsEffectLayer?
    private let peerObservation = PremiumStatusPeerObservation()
    private(set) var lite: Bool = false

    init(host: PremiumStatusRenderHost) {
        self.host = host
    }

    var hasAnimatedContent: Bool {
        return animateLayer != nil || starsLayer != nil
    }

    private func focus(_ size: NSSize) -> NSRect {
        return NSRect(origin: .zero, size: host?.statusHostSize ?? .zero).focus(size)
    }

    private func stickerFrame(_ size: NSSize) -> NSRect {
        var frame = focus(size)
        frame.origin.x = imageLayer.map { $0.frame.maxX - 7 } ?? 0
        return frame
    }

    func layout() {
        if let imageLayer = imageLayer {
            var rect = focus(imageLayer.frame.size)
            rect.origin.x = 0
            imageLayer.frame = rect
        }
        if let animateLayer = self.animateLayer {
            let frame = stickerFrame(animateLayer.bounds.size)
            if animateLayer.frame != frame {
                animateLayer.frame = frame
            }
        }
    }

    func set(_ peer: Peer, account: Account, inlinePacksContext: InlineStickersContext?, left: Bool, color: NSColor?, isSelected: Bool, isBig: Bool, animated: Bool, playTwice: Bool = true, isLite: Bool, autoupdate: Bool = true) {
        guard let host = self.host else {
            return
        }

        self.lite = isLite
        
        if let size = PremiumStatusControl.controlSize(peer, isBig, left: left) {
            host.setStatusHostSize(size)
        }
        host.statusHostLayer?.opacity = color != nil && peer.emojiStatus != nil ? 0.4 : 1

        if (peer.isFake || peer.isScam || peer.isPremium || peer.isVerified) && !left, ((peer.isPremium && peer.emojiStatus == nil) || !peer.isPremium || peer.isFake || peer.isScam || peer.isVerified) && !left  {

            let current: SimpleLayer
            if let layer = self.imageLayer {
                current = layer
            } else {
                current = SimpleLayer()
                current.masksToBounds = false
                self.imageLayer = current
                host.statusHostLayer?.addSublayer(current)
            }
            let image: CGImage?
            
            if peer.isVerified {
                image = isSelected ? (left ? theme.icons.verify_dialog_active_left : theme.icons.verifyDialogActive) : (left ? theme.icons.verify_dialog_left : theme.icons.verifyDialog)
            } else if peer.isScam {
                image = isSelected ? theme.icons.scamActive : theme.icons.scam
            } else if peer.isFake {
                image = isSelected ? theme.icons.fakeActive : theme.icons.fake
            } else if peer.isPremium {
                if isBig {
                    let color = color ?? theme.colors.accent
                    if isSelected {
                        let under = theme.colors.listSelectionText
                        image = theme.resourceCache.image(Int32(color.rgb + 1000), {
                            generatePremium(false, color: under)
                        })
                    } else {
                        image = theme.resourceCache.image(Int32(color.rgb + 1001), {
                            generatePremium(false, color: color)
                        })
                    }
                } else {
                    if isSelected {
                        let under = theme.colors.listSelectionText
                        image = theme.resourceCache.image(Int32(under.rgb + 1003), {
                            return generatePremium(false, color: under, small: true)
                        })
                    } else if let color = color {
                        image = theme.resourceCache.image(Int32(color.rgb + 1002), {
                            return generatePremium(false, color: color, small: true)
                        })
                    } else {
                        let under = theme.colors.accent
                        image = theme.resourceCache.image(Int32(under.rgb + 1004), {
                            return generatePremium(false, color: under, small: true)
                        })
                    }
                }
            } else {
                image = nil
            }
            if let image = image {
                current.contents = image
                current.contentsScale = System.backingScale
                current.contentsGravity = .resizeAspectFill
                var rect = focus(image.backingSize)
                rect.origin.x = 0
                current.frame = rect
            } else {
                current.contents = nil
            }
        } else if let imageLayer = imageLayer {
            performSublayerRemoval(imageLayer, animated: animated, scale: true)
            self.imageLayer = nil
        }
        
        let makeStatus:(Int64)->Void = { [weak self] fileId in
            guard let self, let host = self.host else {
                return
            }
            let current: InlineStickerItemLayer
            
            let getColors:(TelegramMediaFile?)->[LottieColor] = { file in
                var colors: [LottieColor] = []
                if let file = file {
                    if isDefaultStatusesPackId(file.emojiReference) || file.paintToText {
                        if isSelected {
                            colors.append(.init(keyPath: "", color: theme.colors.listSelectionText))
                        } else {
                            colors.append(.init(keyPath: "", color: color ?? theme.colors.accent))
                        }
                    }
                }
                return colors
            }
            
            let loops = isBig && !playTwice
            
            if let layer = self.animateLayer, layer.fileId == fileId,
               layer.file != nil || !layer.hasFileResolutionResult,
               self.statusConfiguration?.matches(account: account, inlinePacksContext: inlinePacksContext, size: host.statusHostSize, loops: loops, isSelected: isSelected, color: color, file: layer.file) == true {
                current = layer
                if isDefaultStatusesPackId(layer.file?.emojiReference), color != nil {
                    host.statusHostLayer?.opacity = 0.4
                } else {
                    host.statusHostLayer?.opacity = Float(host.statusHostAlpha)
                }
                
            } else {
                let animated = animated && statusSelected == isSelected
                var previousStopped: Bool = false
                if self.animateLayer?.fileId == fileId, self.statusConfiguration?.matchesSource(account: account, inlinePacksContext: inlinePacksContext, loops: loops) == true {
                    previousStopped = self.animateLayer?.stopped ?? false
                }
                if let animateLayer = animateLayer {
                    animateLayer.fileDidUpdate = nil
                    let contents = animateLayer.contents
                    animateLayer.isPlayable = false
                    animateLayer.contents = contents
                    performSublayerRemoval(animateLayer, animated: animated, scale: true)
                    self.animateLayer = nil
                }
                current = InlineStickerItemLayer(account: account, inlinePacksContext: inlinePacksContext, emoji: .init(fileId: fileId, file: nil, emoji: ""), size: host.statusHostSize, playPolicy: loops ? .loop : .playCount(2), checkStatus: true, getColors: getColors)
                current.frame = self.stickerFrame(current.bounds.size)
                
                current.fileDidUpdate = { [weak host] file in
                    guard let host else {
                        return
                    }
                    if isDefaultStatusesPackId(file?.emojiReference), color != nil {
                        host.statusHostLayer?.opacity = 0.4
                    } else {
                        host.statusHostLayer?.opacity = Float(host.statusHostAlpha)
                    }
                }
                current.fileDidUpdate?(current.file)
                
                current.stopped = previousStopped
                current.superview = host.statusVisibilityView
                self.animateLayer = current
                self.statusConfiguration = StatusConfiguration(account: account, inlinePacksContext: inlinePacksContext, size: host.statusHostSize, loops: loops, isSelected: isSelected, color: color)
                host.statusHostLayer?.addSublayer(current)
                
                if animated {
                    current.animateAlpha(from: 0, to: 1, duration: 0.2)
                    current.animateScale(from: 0.1, to: 1, duration: 0.2)
                }
            }
        }
        
        if let status = peer.emojiStatus, !peer.isFake && !peer.isScam, !left {
            let fileId: Int64 = status.fileId
            makeStatus(fileId)
        } else if let status = peer.verificationIconFileId, left {
            let fileId: Int64 = status
            makeStatus(fileId)
        } else if let animateLayer = animateLayer {
            animateLayer.fileDidUpdate = nil
            let contents = animateLayer.contents
            animateLayer.isPlayable = false
            animateLayer.contents = contents
            performSublayerRemoval(animateLayer, animated: animated)
            self.animateLayer = nil
            self.statusConfiguration = nil
        }
        
        if let status = peer.emojiStatus, case let .starGift(_, _, _, _, _, innerColor, _, _, _) = status.content, !left {
            let starsLayer: StarsEffectLayer
            if let current = self.starsLayer {
                starsLayer = current
            } else {
                starsLayer = StarsEffectLayer()
                host.statusHostLayer?.insertSublayer(starsLayer, at: 0)
                self.starsLayer = starsLayer
            }
            let availableSize = NSMakeSize(20, 20)
            let side = floor(availableSize.width * 1.25)
            let starsFrame = CGRect(origin: NSMakePoint(0, 0), size: availableSize).focus(CGSize(width: side, height: side))
            starsLayer.frame = starsFrame.offsetBy(dx: imageLayer != nil ? imageLayer!.frame.width : 0, dy: 0)
            starsLayer.update(color: isSelected ? theme.colors.listSelectionText : NSColor(UInt32(innerColor)), size: starsFrame.size)
            
        } else {
            if let starsLayer = self.starsLayer {
                starsLayer.isPlaying = false
                self.starsLayer = nil
                starsLayer.removeFromSuperlayer()
            }
            host.statusClearTooltip()
        }
        
        self.statusSelected = isSelected
        
        host.statusDidUpdate()
        
        self.peerObservation.update(peer: peer, account: account, enabled: autoupdate) { [weak self] updated in
            self?.set(updated, account: account, inlinePacksContext: inlinePacksContext, left: left, color: color, isSelected: isSelected, isBig: isBig, animated: animated, playTwice: playTwice, isLite: isLite, autoupdate: autoupdate)
        }
    }

    func updatePlayback() {
        guard let host else {
            return
        }
        if let playable = host.statusExternalPlayable {
            animateLayer?.isPlayable = playable && !lite
            starsLayer?.isPlaying = playable && !lite
            return
        }
        var isKeyWindow: Bool = false
        if let window = host.statusWindow {
            if !window.canBecomeKey {
                isKeyWindow = true
            } else {
                isKeyWindow = window.isKeyWindow
            }
        }
        let visibleRect = host.statusVisibleRect
        if let layer = self.animateLayer, layer.superview != nil {
            layer.isPlayable = NSIntersectsRect(layer.frame, visibleRect) && isKeyWindow && !lite
        }
        if let starsLayer = self.starsLayer {
            starsLayer.isPlaying = NSIntersectsRect(starsLayer.frame, visibleRect) && isKeyWindow && !lite
        }
    }
}

public final class PremiumStatusControl : Control, PremiumStatusRenderHost {
    private lazy var renderer = PremiumStatusRenderer(host: self)

    public required init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        userInteractionEnabled = false
        layer?.masksToBounds = false
    }
    
    public required convenience init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    var statusHostLayer: CALayer? { layer }
    var statusHostSize: NSSize { frame.size }
    func setStatusHostSize(_ size: NSSize) { setFrameSize(size) }
    var statusHostAlpha: CGFloat { alphaValue }
    var statusVisibilityView: NSView? { self }
    var statusVisibleRect: NSRect { visibleRect }
    var statusWindow: NSWindow? { window }
    var statusExternalPlayable: Bool? { nil }
    func statusClearTooltip() { appTooltip = nil }
    func statusDidUpdate() {
        updateAnimatableContent()
        updateListeners()
        needsLayout = true
    }
    
    public override func layout() {
        super.layout()
        renderer.layout()
    }
    
    public func set(_ peer: Peer, account: Account, inlinePacksContext: InlineStickersContext?, left: Bool, color: NSColor?, isSelected: Bool, isBig: Bool, animated: Bool, playTwice: Bool = true, isLite: Bool, autoupdate: Bool = true) {
        renderer.set(peer, account: account, inlinePacksContext: inlinePacksContext, left: left, color: color, isSelected: isSelected, isBig: isBig, animated: animated, playTwice: playTwice, isLite: isLite, autoupdate: autoupdate)
        setAccessibilityLabel(PremiumStatusControl.accessibilityLabel(peer, left: left))
    }

    public static func accessibilityTrustLabel(_ peer: Peer) -> String? {
        if peer.isScam {
            return L.voiceOver.commonScam
        }
        if peer.isFake {
            return L.voiceOver.commonFake
        }
        if peer.isVerified || peer.verificationIconFileId != nil {
            return L.voiceOver.commonVerified
        }
        return nil
    }

    public static func accessibilityLabel(_ peer: Peer, left: Bool) -> String? {
        if peer.isScam {
            return L.voiceOver.commonScam
        }
        if peer.isFake {
            return L.voiceOver.commonFake
        }
        if peer.isVerified || (left && peer.verificationIconFileId != nil) {
            return L.voiceOver.commonVerified
        }
        if peer.emojiStatus != nil {
            return L.voiceOver.commonEmojiStatus
        }
        if peer.isPremium {
            return L.voiceOver.commonPremium
        }
        return nil
    }
    
    @objc public func updateAnimatableContent() -> Void {
        renderer.updatePlayback()
    }
    
    public override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        self.updateListeners()
        self.updateAnimatableContent()
    }
    
    public override func viewDidMoveToSuperview() {
        super.viewDidMoveToSuperview()
        self.updateListeners()
        self.updateAnimatableContent()
    }
    
    deinit {
        NotificationCenter.default.removeObserver(self)
    }
    
    private var animatableContentObserver: AnimatableContentObserver?

    private func updateListeners() {
        guard window != nil, renderer.hasAnimatedContent else {
            animatableContentObserver = nil
            return
        }
        if animatableContentObserver == nil {
            animatableContentObserver = AnimatableContentObserver()
        }
        animatableContentObserver?.update(for: self, target: self, selector: #selector(updateAnimatableContent), options: [.contentBounds, .documentFrame, .ownFrame])
    }
    
    public static func control(_ peer: Peer, account: Account, inlinePacksContext: InlineStickersContext?, left: Bool, isSelected: Bool, isBig: Bool = false, playTwice: Bool = false, color: NSColor? = nil, cached: PremiumStatusControl?, animated: Bool, autoupdate: Bool = true) -> PremiumStatusControl? {
        var current: PremiumStatusControl? = nil
        if (peer.isVerified || peer.isScam || peer.isFake || peer.isPremium || peer.emojiStatus != nil) && !left || (left && peer.verificationIconFileId != nil) {
            current = cached ?? PremiumStatusControl(frame: .zero)
        }
                
        current?.set(peer, account: account, inlinePacksContext: inlinePacksContext, left: left, color: color, isSelected: isSelected, isBig: isBig, animated: animated, playTwice: playTwice, isLite: TelegramUtilsHooks.shared.isLite(.emoji), autoupdate: autoupdate)
        return current
    }
    
    public static func hasControl(_ peer: Peer, left: Bool) -> Bool {
        return (peer.isVerified || peer.isScam || peer.isFake || peer.isPremium || peer.emojiStatus != nil) && !left || (left && peer.verificationIconFileId != nil)
    }
    public static func controlSize(_ peer: Peer, _ isBig: Bool, left: Bool) -> NSSize? {
        if hasControl(peer, left: left) {
            var addition: NSSize = .zero
            if peer.isScam || peer.isFake {
                addition.width += 20
            }
            if peer.isVerified && peer.emojiStatus != nil, !left {
                addition.width += 18
            }
            return isBig ? NSMakeSize(20 + addition.width, 20 + addition.height) : NSMakeSize(16 + addition.width, 16 + addition.height)
        } else {
            return nil
        }
    }
}

public final class PremiumStatusLayer: SimpleLayer, PremiumStatusRenderHost {
    private lazy var renderer = PremiumStatusRenderer(host: self)
    public weak var visibilityView: NSView? {
        didSet {
            if visibilityView !== oldValue {
                renderer.animateLayer?.superview = visibilityView
                updateListeners()
                updatePlayback()
            }
        }
    }

    public override init() {
        super.init()
        anchorPoint = .zero
        masksToBounds = false
        isOpaque = true
        edgeAntialiasingMask = []
        if #available(macOS 10.15, *) {
            cornerCurve = .continuous
        }
    }

    public override init(layer: Any) {
        super.init(layer: layer)
    }

    public required convenience init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    var statusHostLayer: CALayer? { self }
    var statusHostSize: NSSize { bounds.size }
    func setStatusHostSize(_ size: NSSize) {
        if bounds.size != size {
            bounds = CGRect(origin: .zero, size: size)
        }
    }
    var statusHostAlpha: CGFloat { 1 }
    var statusVisibilityView: NSView? { visibilityView }
    var statusVisibleRect: NSRect {
        guard let view = visibilityView else { return .zero }
        var origin = NSPoint(x: frame.minX, y: frame.minY)
        var parent = superlayer
        let root = view.layer
        while let current = parent, current !== root {
            origin.x += current.frame.minX - current.bounds.minX
            origin.y += current.frame.minY - current.bounds.minY
            parent = current.superlayer
        }
        guard parent === root else { return .zero }
        return view.visibleRect.offsetBy(dx: -origin.x, dy: -origin.y)
    }
    var statusWindow: NSWindow? { visibilityView?.window }
    var statusExternalPlayable: Bool? { playsExternally ? externalPlayable : nil }
    func statusClearTooltip() {}
    func statusDidUpdate() {
        renderer.layout()
        updateListeners()
        updatePlayback()
    }

    public var hasAnimatedContent: Bool { renderer.hasAnimatedContent }

    public func hostDidMoveToWindow() {
        updateListeners()
        updatePlayback()
    }

    public func set(_ peer: Peer, account: Account, inlinePacksContext: InlineStickersContext?, left: Bool, color: NSColor?, isSelected: Bool, isBig: Bool, animated: Bool, playTwice: Bool = true, isLite: Bool, autoupdate: Bool = true) {
        renderer.set(peer, account: account, inlinePacksContext: inlinePacksContext, left: left, color: color, isSelected: isSelected, isBig: isBig, animated: animated, playTwice: playTwice, isLite: isLite, autoupdate: autoupdate)
    }

    @objc public func updatePlayback() {
        renderer.updatePlayback()
    }

    public var playsExternally: Bool = false {
        didSet {
            guard playsExternally != oldValue else { return }
            updateListeners()
            updatePlayback()
        }
    }
    private var externalPlayable: Bool = false

    public func setPlayable(_ playable: Bool) {
        guard playable != externalPlayable else { return }
        externalPlayable = playable
        updatePlayback()
    }

    private var animatableContentObserver: AnimatableContentObserver?

    private func updateListeners() {
        guard !playsExternally, let view = visibilityView, view.window != nil, renderer.hasAnimatedContent else {
            animatableContentObserver = nil
            return
        }
        if animatableContentObserver == nil {
            animatableContentObserver = AnimatableContentObserver()
        }
        animatableContentObserver?.update(for: view, target: self, selector: #selector(updatePlayback), options: [.contentBounds, .documentFrame, .ownFrame])
    }

    public static func layer(_ peer: Peer, account: Account, inlinePacksContext: InlineStickersContext?, left: Bool, isSelected: Bool, isBig: Bool = false, playTwice: Bool = false, color: NSColor? = nil, cached: PremiumStatusLayer?, animated: Bool, autoupdate: Bool = true) -> PremiumStatusLayer? {
        guard PremiumStatusControl.hasControl(peer, left: left) else {
            return nil
        }
        let current = cached ?? PremiumStatusLayer()
        current.set(peer, account: account, inlinePacksContext: inlinePacksContext, left: left, color: color, isSelected: isSelected, isBig: isBig, animated: animated, playTwice: playTwice, isLite: TelegramUtilsHooks.shared.isLite(.emoji), autoupdate: autoupdate)
        return current
    }
}
