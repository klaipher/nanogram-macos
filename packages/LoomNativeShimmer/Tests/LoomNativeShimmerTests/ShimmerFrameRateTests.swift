import XCTest
import AppKit
import QuartzCore
@testable import LoomNativeShimmer

/// Moved from TGUIKitTests/CAAnimationFrameRateTests: SilhouetteShimmerLayer lives here since the shimmer split, and TGUIKit cannot depend on this package.
@available(macOS 12.0, *)
final class ShimmerFrameRateTests: XCTestCase {
    private let decorative = CAFrameRateRange(minimum: 30, maximum: 60, preferred: 60)

    private func infiniteAnimations(in layer: CALayer) -> [CAAnimation] {
        var result: [CAAnimation] = []
        for key in layer.animationKeys() ?? [] {
            if let animation = layer.animation(forKey: key), animation.repeatCount.isInfinite || animation.repeatCount >= 1000 {
                result.append(animation)
            }
        }
        for sublayer in layer.sublayers ?? [] {
            result.append(contentsOf: self.infiniteAnimations(in: sublayer))
        }
        return result
    }

    func testSilhouetteShimmerLoopIsDecorative() {
        let layer = SilhouetteShimmerLayer()
        layer.frame = CGRect(x: 0, y: 0, width: 100, height: 20)
        layer.update(foregroundColor: .gray, shimmeringColor: .white, data: nil, size: CGSize(width: 100, height: 20), imageSize: NSSize(width: 100, height: 20))
        let animations = self.infiniteAnimations(in: layer)
        XCTAssertFalse(animations.isEmpty)
        for animation in animations {
            XCTAssertEqual(animation.preferredFrameRateRange, self.decorative, "\(animation)")
        }
    }
}
