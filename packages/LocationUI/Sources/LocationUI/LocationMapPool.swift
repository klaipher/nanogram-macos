import Foundation
import MapKit

@MainActor
final class LocationMapPool {
    static let shared = LocationMapPool()
    private var parked: MKMapView?

    func take() -> MKMapView {
        if let mapView = parked {
            parked = nil
            return mapView
        }
        return MKMapView()
    }

    func recycle(_ mapView: MKMapView) {
        mapView.delegate = nil
        mapView.showsUserLocation = false
        mapView.removeFromSuperview()
        mapView.removeAnnotations(mapView.annotations)
        mapView.removeOverlays(mapView.overlays)
        mapView.setVisibleMapRect(MKMapRect.world, animated: false)
        parked = mapView
    }

    nonisolated static func recycleFromAnyThread(_ mapView: MKMapView) {
        guard Thread.isMainThread else {
            return
        }
        MainActor.assumeIsolated {
            shared.recycle(mapView)
        }
    }

    nonisolated static func takeFromAnyThread() -> MKMapView {
        guard Thread.isMainThread else {
            return MKMapView()
        }
        return MainActor.assumeIsolated {
            shared.take()
        }
    }
}
