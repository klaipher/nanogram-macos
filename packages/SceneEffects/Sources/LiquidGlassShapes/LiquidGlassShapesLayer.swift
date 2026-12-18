import Foundation
import Cocoa
import Metal
import LoomNative
import MetalEngine

public protocol LiquidGlassShapesSource: AnyObject {
    func liquidGlassShapesAdvance(by deltaTime: CGFloat)
    func liquidGlassShapes(size: CGSize, isFlat: Bool) -> LiquidGlassShapeSet?
    func liquidGlassAppearance(mode: LiquidGlassRenderMode, isDarkAppearance: Bool) -> LiquidGlassShapesAppearance
}

func liquidGlassColorVector(_ color: NSColor) -> SIMD4<Float> {
    let color = color.usingColorSpace(.sRGB) ?? color
    var red: CGFloat = 0.0
    var green: CGFloat = 0.0
    var blue: CGFloat = 0.0
    var alpha: CGFloat = 0.0
    color.getRed(&red, green: &green, blue: &blue, alpha: &alpha)
    return SIMD4<Float>(Float(red), Float(green), Float(blue), Float(alpha))
}

private func encodeShapeKernel<Parameters>(commandBuffer: MTLCommandBuffer, pipelineState: MTLComputePipelineState, parameters: Parameters, sampleCount: Int, output: MTLBuffer) -> MTLBuffer? {
    guard let encoder = commandBuffer.makeComputeCommandEncoder() else {
        return nil
    }
    encoder.setComputePipelineState(pipelineState)
    withUnsafeBytes(of: parameters) { bytes in
        encoder.setBytes(bytes.baseAddress!, length: MemoryLayout<Parameters>.stride, index: 0)
    }
    encoder.setBuffer(output, offset: 0, index: 1)
    let threadCount = min(sampleCount, pipelineState.maxTotalThreadsPerThreadgroup)
    encoder.dispatchThreadgroups(MTLSize(width: 3, height: 1, depth: 1), threadsPerThreadgroup: MTLSize(width: threadCount, height: 1, depth: 1))
    encoder.endEncoding()
    return output
}

struct LiquidGlassRenderScale: Equatable {
    let content: CGSize
    let map: CGSize

    init(backing: CGFloat, horizontalMapAtOne: Bool) {
        let scale = backing.isFinite && backing > 0 && backing <= 4 ? backing : 1
        self.content = CGSize(width: scale, height: scale)
        self.map = CGSize(width: horizontalMapAtOne ? 1 : scale, height: scale)
    }
}

final class LiquidGlassEnvironmentObservation {
    static let settingChanged = systemLiquidGlassDidChange

    static func current() -> (Bool, Bool) {
        (System.liquidGlass, NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency)
    }

    private let app: NotificationCenter
    private let workspace: NotificationCenter
    private let read: () -> (Bool, Bool)
    private let changed: (Bool) -> Void
    private var settingToken: NSObjectProtocol?
    private var accessibilityToken: NSObjectProtocol?
    private(set) var enabled: Bool

    init(app: NotificationCenter = .default, workspace: NotificationCenter = NSWorkspace.shared.notificationCenter, read: @escaping () -> (Bool, Bool) = LiquidGlassEnvironmentObservation.current, changed: @escaping (Bool) -> Void) {
        self.app = app
        self.workspace = workspace
        self.read = read
        self.changed = changed
        let (allowed, reduced) = read()
        self.enabled = allowed && !reduced
        self.settingToken = app.addObserver(forName: Self.settingChanged, object: nil, queue: .main) { [weak self] _ in
            self?.refresh()
        }
        self.accessibilityToken = workspace.addObserver(forName: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, object: nil, queue: .main) { [weak self] _ in
            self?.refresh()
        }
    }

    private func refresh() {
        let (allowed, reduced) = self.read()
        let next = allowed && !reduced
        guard next != self.enabled else { return }
        self.enabled = next
        self.changed(next)
    }

    deinit {
        if let settingToken { self.app.removeObserver(settingToken) }
        if let accessibilityToken { self.workspace.removeObserver(accessibilityToken) }
    }
}

public final class LiquidGlassShapesLayer: SimpleLayer, MetalEngineSubject {
    enum Constants {
        static let glassBlurRadius: CGFloat = 1.0
        static let backdropScale: CGFloat = 1.0
        static let colorTransitionDuration: Double = 0.3
        static let edgeInset = 2
    }

    private struct ColorTransition {
        var from: (SIMD4<Float>, SIMD4<Float>)
        var startTimestamp: Double
    }

    public var internalData: MetalEngineSubjectInternalData?
    public weak var source: LiquidGlassShapesSource?

    private var renderScale = LiquidGlassRenderScale(backing: System.backingScale, horizontalMapAtOne: false)

    public func updateBackingScale(_ backing: CGFloat, horizontalMapAtOne: Bool = false) {
        let next = LiquidGlassRenderScale(backing: backing, horizontalMapAtOne: horizontalMapAtOne)
        guard self.renderScale != next else { return }
        self.renderScale = next
        self.backdropLayers?.containerLayer.rasterizationScale = next.content.width
        if self.isInWindow {
            self.requestRender()
        }
    }

    public var releasesSurfacesWhenHidden: Bool {
        get {
            return self.surfaceReleasePolicy.releasesWhenHidden
        } set {
            self.surfaceReleasePolicy.releasesWhenHidden = newValue
        }
    }

    public var isInWindow: Bool = false {
        didSet {
            if self.isInWindow != oldValue {
                if self.isInWindow {
                    let observation = LiquidGlassEnvironmentObservation { [weak self] enabled in
                        guard let self, self.isInWindow, !self.isFlat else { return }
                        self.updateStyle(glassEnabled: enabled)
                        self.requestRender()
                    }
                    self.environment = observation
                    self.updateStyle(glassEnabled: observation.enabled)
                } else {
                    self.environment = nil
                }
                if self.surfaceReleasePolicy.update(isInWindow: self.isInWindow) {
                    DispatchQueue.main.async { [weak self] in
                        guard let self, self.surfaceReleasePolicy.releasesNow else {
                            return
                        }
                        self.releaseSurfaces()
                    }
                }
                self.updateDisplayLink()
                if self.isInWindow {
                    self.requestRender()
                }
            }
        }
    }

    public var isOccluded: Bool = false {
        didSet {
            guard oldValue != self.isOccluded else { return }
            if self.isOccluded, self.colorTransition != nil {
                self.colors = self.targetColors
                self.colorTransition = nil
            }
            self.updateDisplayLink()
            if self.isInWindow && !self.isOccluded {
                self.requestRender()
            }
        }
    }

    public var isFlat: Bool = false {
        didSet {
            if self.isFlat != oldValue {
                self.updateStyle()
                self.updateDisplayLink()
                self.requestRender()
            }
        }
    }

    public var isAnimating: Bool = false {
        didSet {
            if self.isAnimating != oldValue {
                self.updateDisplayLink()
            }
        }
    }

    public var isDarkAppearance: Bool = false {
        didSet {
            if self.isDarkAppearance != oldValue {
                self.requestRender()
            }
        }
    }

    public var gradientLength: CGFloat = 1.0 {
        didSet {
            if self.gradientLength != oldValue {
                self.requestRender()
            }
        }
    }

    public var usesGlass: Bool {
        return self.backdropLayers != nil
    }

    private let contentLayer: MetalEngineSubjectLayer
    private var multiplyLayer: MetalEngineSubjectLayer?
    private var backdropLayers: LiquidGlassBackdropLayers?

    private let crestBuffer: PooledBuffer
    private let radialBuffer: PooledBuffer

    private var colors: (SIMD4<Float>, SIMD4<Float>)
    private var targetColors: (SIMD4<Float>, SIMD4<Float>)
    private var colorTransition: ColorTransition?

    private var environment: LiquidGlassEnvironmentObservation?
    private var displayLink: SharedDisplayLinkDriver.Link?
    private var lastTimestamp: Double?

    private var surfaceReleasePolicy = LiquidGlassSurfaceReleasePolicy(releasesWhenHidden: false)

    public static let isAvailable = MTLCreateSystemDefaultDevice() != nil

    public init(colors: (NSColor, NSColor)) {
        self.contentLayer = MetalEngineSubjectLayer()
        self.crestBuffer = MetalEngine.shared.pooledBuffer(spec: BufferSpec(length: 3 * LiquidGlassShapesConstants.crestSampleCount * MemoryLayout<Float>.size))
        self.radialBuffer = MetalEngine.shared.pooledBuffer(spec: BufferSpec(length: 3 * LiquidGlassShapesConstants.radialSampleCount * MemoryLayout<Float>.size))
        self.colors = (liquidGlassColorVector(colors.0), liquidGlassColorVector(colors.1))
        self.targetColors = self.colors

        super.init()

        self.isOpaque = false
        self.masksToBounds = false
        self.addSublayer(self.contentLayer)

        self.updateStyle()
    }

    override public init(layer: Any) {
        guard let layer = layer as? LiquidGlassShapesLayer else {
            preconditionFailure()
        }
        self.contentLayer = layer.contentLayer
        self.crestBuffer = layer.crestBuffer
        self.radialBuffer = layer.radialBuffer
        self.colors = layer.colors
        self.targetColors = layer.targetColors

        super.init(layer: layer)
    }

    required public convenience init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    deinit {
        self.displayLink?.invalidate()
    }

    public func updateLayout() {
        let bounds = CGRect(origin: CGPoint(), size: self.bounds.size)
        self.contentLayer.frame = bounds
        self.multiplyLayer?.frame = bounds
        self.backdropLayers?.updateFrame(bounds)
        self.updateDisplayLink()
        self.requestRender()
    }

    public func updateColors(_ colors: (NSColor, NSColor), animated: Bool) {
        let targetColors = (liquidGlassColorVector(colors.0), liquidGlassColorVector(colors.1))
        if targetColors == self.targetColors {
            return
        }
        self.targetColors = targetColors
        if animated && self.canRender {
            self.colorTransition = ColorTransition(from: self.colors, startTimestamp: CACurrentMediaTime())
        } else {
            self.colorTransition = nil
            self.colors = targetColors
        }
        self.updateDisplayLink()
        self.requestRender()
    }

    private func releaseSurfaces() {
        self.contentLayer.releaseSurface()
        self.multiplyLayer?.releaseSurface()
        self.backdropLayers?.backdropMaskLayer.releaseSurface()
        self.backdropLayers?.displacementMapLayer.releaseSurface()
    }

    private func updateStyle(glassEnabled: Bool? = nil) {
        let bounds = CGRect(origin: CGPoint(), size: self.bounds.size)

        let wantsGlass = !self.isFlat && (glassEnabled ?? self.environment?.enabled ?? (System.liquidGlass && !NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency))
        guard wantsGlass != self.usesGlass else { return }
        if wantsGlass {
            if self.backdropLayers == nil, let backdropLayers = LiquidGlassBackdropLayers(blurRadius: Constants.glassBlurRadius, scale: Constants.backdropScale) {
                backdropLayers.containerLayer.rasterizationScale = self.renderScale.content.width
                backdropLayers.updateFrame(bounds)
                self.insertSublayer(backdropLayers.containerLayer, at: 0)
                self.backdropLayers = backdropLayers
            }
        } else if let backdropLayers = self.backdropLayers {
            self.backdropLayers = nil
            backdropLayers.containerLayer.removeFromSuperlayer()
        }

        if self.usesGlass {
            if self.multiplyLayer == nil {
                let multiplyLayer = MetalEngineSubjectLayer()
                multiplyLayer.compositingFilter = "multiplyBlendMode"
                multiplyLayer.frame = bounds
                self.insertSublayer(multiplyLayer, below: self.contentLayer)
                self.multiplyLayer = multiplyLayer
            }
            self.contentLayer.compositingFilter = "plusL"
        } else {
            if let multiplyLayer = self.multiplyLayer {
                self.multiplyLayer = nil
                multiplyLayer.removeFromSuperlayer()
            }
            self.contentLayer.compositingFilter = nil
        }
    }

    private var isAnimatingShapes: Bool {
        return self.isInWindow && self.isAnimating && !self.isFlat
    }

    static func canRender(visible: Bool, size: CGSize) -> Bool {
        visible && size.width.isFinite && size.height.isFinite && size.width > 0 && size.height > 0
    }

    static func needsClock(visible: Bool, size: CGSize, animating: Bool, flat: Bool, tinting: Bool) -> Bool {
        canRender(visible: visible, size: size) && ((animating && !flat) || tinting)
    }

    private var canRender: Bool {
        Self.canRender(visible: self.isInWindow && !self.isOccluded, size: self.bounds.size)
    }

    private func requestRender() {
        if self.canRender {
            self.setNeedsUpdate()
        }
    }

    private func updateDisplayLink() {
        if !self.canRender && self.colorTransition != nil {
            self.colors = self.targetColors
            self.colorTransition = nil
        }
        if Self.needsClock(visible: self.isInWindow && !self.isOccluded, size: self.bounds.size, animating: self.isAnimating, flat: self.isFlat, tinting: self.colorTransition != nil) {
            if self.displayLink == nil {
                self.lastTimestamp = nil
                self.displayLink = SharedDisplayLinkDriver.shared.add(framesPerSecond: .fps(60), hostView: self.source as? NSView, { [weak self] _ in
                    self?.displayLinkTick()
                })
            }
        } else if let displayLink = self.displayLink {
            self.displayLink = nil
            displayLink.invalidate()
        }
    }

    private func displayLinkTick() {
        let timestamp = CACurrentMediaTime()
        let deltaTime: CGFloat
        if let lastTimestamp = self.lastTimestamp {
            deltaTime = CGFloat(max(0.0, min(0.05, timestamp - lastTimestamp)))
        } else {
            deltaTime = 1.0 / 60.0
        }
        self.lastTimestamp = timestamp

        if self.isAnimatingShapes {
            self.source?.liquidGlassShapesAdvance(by: deltaTime)
        }

        if let colorTransition = self.colorTransition {
            let t = Float(max(0.0, min(1.0, (timestamp - colorTransition.startTimestamp) / Constants.colorTransitionDuration)))
            self.colors = (
                colorTransition.from.0 + (self.targetColors.0 - colorTransition.from.0) * t,
                colorTransition.from.1 + (self.targetColors.1 - colorTransition.from.1) * t
            )
            if t >= 1.0 {
                self.colorTransition = nil
                self.updateDisplayLink()
            }
        }

        self.requestRender()
    }

    public func update(context: MetalEngineSubjectContext) {
        let size = self.bounds.size
        guard self.canRender, let source = self.source, let shapes = source.liquidGlassShapes(size: size, isFlat: self.isFlat) else {
            return
        }
        switch shapes {
        case let .crest(parameters):
            self.update(context: context, kind: LiquidGlassCrestKind.self, parameters: parameters, sampleBuffer: self.crestBuffer, shapeCenter: SIMD2<Float>(), size: size, source: source)
        case let .radial(parameters, center):
            self.update(context: context, kind: LiquidGlassRadialKind.self, parameters: parameters, sampleBuffer: self.radialBuffer, shapeCenter: center, size: size, source: source)
        }
    }

    private func update<Kind: LiquidGlassShapesKind, Parameters>(context: MetalEngineSubjectContext, kind: Kind.Type, parameters: Parameters, sampleBuffer: PooledBuffer, shapeCenter: SIMD2<Float>, size: CGSize, source: LiquidGlassShapesSource) {
        guard LiquidGlassShapesPipelines.shared.computePipelineState(device: MetalEngine.shared.device, functionName: Kind.kernelFunctionName) != nil, let buffer = sampleBuffer.get(context: context) else {
            return
        }
        let samples = context.compute(state: LiquidGlassShapesComputeState<Kind>.self, inputs: buffer.placeholer, commands: { commandBuffer, state, buffer -> MTLBuffer? in
            guard let buffer else {
                return nil
            }
            return encodeShapeKernel(commandBuffer: commandBuffer, pipelineState: state.pipelineState, parameters: parameters, sampleCount: Kind.sampleCount, output: buffer)
        })

        let mode: LiquidGlassRenderMode
        if self.isFlat {
            mode = .flat
        } else if self.usesGlass {
            mode = .glass
        } else {
            mode = .plain
        }
        let baseUniforms = LiquidGlassShapesUniforms(
            appearance: source.liquidGlassAppearance(mode: mode, isDarkAppearance: self.isDarkAppearance),
            colors: self.colors,
            boundsSize: size,
            gradientLength: self.gradientLength,
            shapeCenter: shapeCenter,
            mode: mode,
            isDarkAppearance: self.isDarkAppearance,
            edgeInset: Float(Constants.edgeInset)
        )

        func render<Pass: LiquidGlassShapesPass>(_ pass: Pass.Type, layer: MetalEngineSubjectLayer, scale: CGSize) {
            let renderSize = RenderSize(width: max(1, Int(ceil(size.width * scale.width))), height: max(1, Int(ceil(size.height * scale.height))))
            var uniforms = baseUniforms
            uniforms.renderSize = SIMD2<Float>(Float(renderSize.width), Float(renderSize.height))

            let spec = RenderLayerSpec(size: renderSize, edgeInset: Constants.edgeInset, prefersDedicatedSurface: true)
            context.renderToLayer(spec: spec, state: LiquidGlassShapesRenderState<Pass, Kind>.self, layer: layer, inputs: samples, commands: { encoder, placement, samples in
                guard let samples else {
                    return
                }
                let effectiveRect = placement.effectiveRect
                var rect = SIMD4<Float>(Float(effectiveRect.minX), Float(effectiveRect.minY), Float(effectiveRect.width), Float(effectiveRect.height))
                encoder.setVertexBytes(&rect, length: MemoryLayout<SIMD4<Float>>.size, index: 0)

                var uniforms = uniforms
                encoder.setFragmentBytes(&uniforms, length: MemoryLayout<LiquidGlassShapesUniforms>.stride, index: 0)
                encoder.setFragmentBuffer(samples, offset: 0, index: 1)

                encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 6)
            })
        }

        let screenScale = self.renderScale.content
        render(LiquidGlassContentPass.self, layer: self.contentLayer, scale: screenScale)
        if let multiplyLayer = self.multiplyLayer {
            render(LiquidGlassMultiplyPass.self, layer: multiplyLayer, scale: screenScale)
        }
        if let backdropLayers = self.backdropLayers {
            render(LiquidGlassBackdropMaskPass.self, layer: backdropLayers.backdropMaskLayer, scale: self.renderScale.map)
            render(LiquidGlassDisplacementPass.self, layer: backdropLayers.displacementMapLayer, scale: self.renderScale.map)
        }
    }
}
