import XCTest
import QuartzCore
import SceneEffects
import LoomNative
import PremiumStatusViews
import ChatHistoryModel

final class StarsEmitterPauseTests: XCTestCase {
    override func setUp() {
        super.setUp()
        UITestBootstrap.install()
    }

    private func assertCappedAndLooping(_ layer: CALayer, sparkles: Int, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertFalse(self.allLayers(layer).contains { $0 is CAEmitterLayer }, file: file, line: line)
        let animations = self.sparkleAnimations(layer)
        XCTAssertEqual(animations.count, sparkles * 2, file: file, line: line)
        for animation in animations {
            XCTAssertGreaterThan(animation.preferredFrameRateRange.maximum, 0, file: file, line: line)
            XCTAssertLessThanOrEqual(animation.preferredFrameRateRange.maximum, 30, file: file, line: line)
            XCTAssertEqual(animation.repeatCount, .infinity, file: file, line: line)
        }
    }

    private func assertStopsAndResumes(_ layer: CALayer, field: SparkleFieldLayer, sparkles: Int, setPlaying: (Bool) -> Void, file: StaticString = #filePath, line: UInt = #line) {
        let container = field.sublayers?.first
        setPlaying(false)
        XCTAssertEqual(container?.opacity, 0, file: file, line: line)
        let removed = expectation(description: "animations removed")
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { removed.fulfill() }
        wait(for: [removed], timeout: 3)
        XCTAssertTrue(self.sparkleAnimations(layer).isEmpty, file: file, line: line)
        setPlaying(true)
        XCTAssertEqual(container?.opacity, 1, file: file, line: line)
        XCTAssertEqual(self.sparkleAnimations(layer).count, sparkles * 2, file: file, line: line)
    }

    func testRecolorKeepsAnimationPhaseAndResumeCancelsFade() {
        let layer = StarsButtonEffectLayer()
        layer.update(size: CGSize(width: 40, height: 30))
        let before = self.sparkleAnimations(layer).map { $0.beginTime }
        layer.color = .systemPurple
        XCTAssertEqual(self.sparkleAnimations(layer).map { $0.beginTime }, before)
        layer.isPlaying = false
        layer.isPlaying = true
        XCTAssertNil(layer.fieldLayer.sublayers?.first?.animation(forKey: "fade"))
        self.assertCappedAndLooping(layer, sparkles: 30)
    }

    func testAttachedSparklesUseASharedClockAndReleaseItOnExit() throws {
        let button = StarsButtonEffectLayer()
        button.update(size: CGSize(width: 40, height: 30))
        let field = button.fieldLayer
        let container = try XCTUnwrap(field.sublayers?.first)
        field.isInHierarchy = true
        XCTAssertEqual(container.speed, 0)
        let time = container.timeOffset
        XCTAssertGreaterThan(time, 0)
        field.isInHierarchy = false
        XCTAssertEqual(container.speed, 1)
        field.isInHierarchy = true
        XCTAssertEqual(container.speed, 0)
        XCTAssertGreaterThanOrEqual(container.timeOffset, time)
        field.isPlaying = false
        XCTAssertEqual(container.speed, 1)
        field.isPlaying = true
        XCTAssertEqual(container.speed, 0)
        field.isInHierarchy = false
    }

    func testStarReactionButtonHasNoEmitterAndCapsFrameRate() {
        let layer = StarsButtonEffectLayer()
        layer.update(size: CGSize(width: 40, height: 30))
        self.assertCappedAndLooping(layer, sparkles: 30)
    }

    func testStarReactionButtonStopsWhenNotPlayingAndResumes() {
        let layer = StarsButtonEffectLayer()
        layer.update(size: CGSize(width: 40, height: 30))
        self.assertStopsAndResumes(layer, field: layer.fieldLayer, sparkles: 30, setPlaying: { layer.isPlaying = $0 })
    }

    func testStarReactionButtonSparklesStayInsideEmitterArea() {
        let layer = StarsButtonEffectLayer()
        layer.update(size: CGSize(width: 40, height: 30))
        for sparkle in layer.fieldLayer.sublayers?.first?.sublayers ?? [] {
            guard let position = sparkle.animation(forKey: SparkleFieldLayer.positionKey) as? CAKeyframeAnimation,
                  let values = position.values as? [NSValue] else { return XCTFail() }
            XCTAssertEqual(position.keyTimes?.last, NSNumber(value: 1.0))
            for value in values.enumerated().filter({ $0.offset % 2 == 0 }).map({ $0.element }) {
                XCTAssertLessThanOrEqual(hypot(value.pointValue.x - 20, value.pointValue.y - 15), 0.7 * 30 / 2 + 0.001)
            }
        }
    }

    func testSummarizeAccessoryStarsHaveNoEmitterAndCapFrameRate() {
        let view = ChatAccessoryStarsView(frame: .zero)
        view.update(size: CGSize(width: 200, height: 40), color: .systemPurple)
        guard let layer = view.layer else { return XCTFail() }
        self.assertCappedAndLooping(layer, sparkles: 64)
    }

    func testSummarizeAccessoryStarsStayInsideRectangleAndStopWhenNotPlaying() {
        let view = ChatAccessoryStarsView(frame: .zero)
        view.update(size: CGSize(width: 200, height: 40), color: .systemPurple)
        guard let layer = view.layer else { return XCTFail() }
        for sparkle in view.fieldLayer.sublayers?.first?.sublayers ?? [] {
            guard let position = sparkle.animation(forKey: SparkleFieldLayer.positionKey) as? CAKeyframeAnimation,
                  let values = position.values as? [NSValue] else { return XCTFail() }
            for value in values.enumerated().filter({ $0.offset % 2 == 0 }).map({ $0.element }) {
                XCTAssertLessThanOrEqual(abs(value.pointValue.x - 100), 100.001)
                XCTAssertLessThanOrEqual(abs(value.pointValue.y - 20), 20.001)
            }
        }
        self.assertStopsAndResumes(layer, field: view.fieldLayer, sparkles: 64, setPlaying: { view.fieldLayer.isPlaying = $0 })
    }

    private func allLayers(_ layer: CALayer) -> [CALayer] {
        return [layer] + (layer.sublayers ?? []).flatMap { self.allLayers($0) }
    }

    private func sparkleAnimations(_ layer: CALayer) -> [CAAnimation] {
        return self.allLayers(layer).flatMap { sub in
            SparkleFieldLayer.animationKeys.compactMap { sub.animation(forKey: $0) }
        }
    }

    func testGiftStatusHasNoEmitterLayer() {
        let layer = StarsEffectLayer()
        layer.update(color: .systemYellow, size: CGSize(width: 25, height: 25))
        XCTAssertFalse(self.allLayers(layer).contains { $0 is CAEmitterLayer })
    }

    func testGiftStatusSparklesAnimateAtMost30FpsWhilePlaying() {
        let layer = StarsEffectLayer()
        layer.update(color: .systemYellow, size: CGSize(width: 25, height: 25))
        let animations = self.sparkleAnimations(layer)
        XCTAssertEqual(animations.count, 18)
        XCTAssertFalse(animations.isEmpty)
        for animation in animations {
            XCTAssertLessThanOrEqual(animation.preferredFrameRateRange.maximum, 30)
            XCTAssertEqual(animation.repeatCount, .infinity)
        }
    }

    func testGiftStatusPositionsStayInsideCircleAndAreDeterministic() {
        let size = CGSize(width: 25, height: 25)
        for index in 0 ..< 9 {
            let points = StarsEffectLayer.positions(index: index, size: size)
            XCTAssertEqual(points, StarsEffectLayer.positions(index: index, size: size))
            for point in points {
                XCTAssertLessThanOrEqual(hypot(point.x - 12.5, point.y - 12.5), 12.5 + 0.001)
            }
        }
    }

    func testGiftStatusStopsWhenNotPlayingAndResumes() {
        let layer = StarsEffectLayer()
        layer.update(color: .systemYellow, size: CGSize(width: 25, height: 25))
        layer.isPlaying = false
        let container = layer.sublayers?.first?.sublayers?.first
        XCTAssertEqual(container?.opacity, 0)
        let removed = expectation(description: "animations removed")
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { removed.fulfill() }
        wait(for: [removed], timeout: 3)
        XCTAssertTrue(self.sparkleAnimations(layer).isEmpty)
        layer.isPlaying = true
        XCTAssertEqual(container?.opacity, 1)
        XCTAssertEqual(self.sparkleAnimations(layer).count, 18)
    }
}
