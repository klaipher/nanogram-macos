import Cocoa
import Foundation
import AVFoundation
import LoomNative
import SwiftSignalKit


private final class SampleBufferLayerImplNullAction: NSObject, CAAction {
    @objc func run(forKey event: String, object anObject: Any, arguments dict: [AnyHashable : Any]?) {
    }
}

private final class SampleBufferLayerImpl: AVSampleBufferDisplayLayer {
    override func action(forKey event: String) -> CAAction? {
        return SampleBufferLayerImplNullAction()
    }
}

public final class SampleBufferLayer {
    public let layer: AVSampleBufferDisplayLayer
    private let enqueue: (AVSampleBufferDisplayLayer) -> Void
    
    public init(layer: AVSampleBufferDisplayLayer, enqueue: @escaping (AVSampleBufferDisplayLayer) -> Void) {
        self.layer = layer
        self.enqueue = enqueue
    }
    
    deinit {
        self.enqueue(self.layer)
    }
}

public func takeSampleBufferLayer() -> SampleBufferLayer {
    return SampleBufferLayer(layer: SampleBufferLayerImpl(), enqueue: { layer in
        Queue.mainQueue().async {
            layer.discardDisplayedFrame()
            layer.setAffineTransform(CGAffineTransform.identity)
        }
    })
}
