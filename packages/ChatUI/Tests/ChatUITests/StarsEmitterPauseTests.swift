import XCTest
import QuartzCore
import SceneEffects
import PremiumStatusViews

final class StarsEmitterPauseTests: XCTestCase {
    override func setUp() {
        super.setUp()
        UITestBootstrap.install()
    }

    func testStarReactionEmitterStopsWhenNotPlaying() {
        let layer = StarsButtonEffectLayer()
        layer.update(size: CGSize(width: 40, height: 30))
        XCTAssertEqual(layer.emitterLayer.birthRate, 1)
        layer.isPlaying = false
        XCTAssertEqual(layer.emitterLayer.birthRate, 0)
        layer.isPlaying = true
        XCTAssertEqual(layer.emitterLayer.birthRate, 1)
    }

    private func allLayers(_ layer: CALayer) -> [CALayer] {
        return [layer] + (layer.sublayers ?? []).flatMap { self.allLayers($0) }
    }

    private func sparkleAnimations(_ layer: CALayer) -> [CAAnimation] {
        return self.allLayers(layer).flatMap { sub in
            ["sparkle.opacity", "sparkle.position"].compactMap { sub.animation(forKey: $0) }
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
        let container = layer.sublayers?.first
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
