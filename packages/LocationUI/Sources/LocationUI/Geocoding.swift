import Foundation
import CoreLocation
import SwiftSignalKit
import MapKit

public func geocodeLocation(address: String) -> Signal<(Double, Double)?, NoError> {
    let query = address.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !query.isEmpty else { return .single(nil) }
    return Signal { subscriber in
        let finish: (CLLocation?) -> Void = { location in
            if let location, CLLocationCoordinate2DIsValid(location.coordinate) {
                subscriber.putNext((location.coordinate.latitude, location.coordinate.longitude))
            } else {
                subscriber.putNext(nil)
            }
            subscriber.putCompletion()
        }
        if #available(macOS 26.0, *) {
            guard let request = MKGeocodingRequest(addressString: query) else {
                finish(nil)
                return EmptyDisposable
            }
            request.getMapItems { items, _ in
                finish(items?.first?.location)
            }
            return ActionDisposable { request.cancel() }
        } else {
            let geocoder = CLGeocoder()
            geocoder.geocodeAddressString(query) { placemarks, _ in
                finish(placemarks?.first?.location)
            }
            return ActionDisposable { geocoder.cancelGeocode() }
        }
    }
}

public struct ReverseGeocodedPlacemark : Equatable {
    public let street: String?
    public let city: String?
    public let country: String?
    public let countryCode: String?
    public let state: String?
    
    public var fullAddress: String {
        var components: [String] = []
        if let street = self.street {
            components.append(street)
        }
        if let city = self.city {
            components.append(city)
        }
        if let country = self.country {
            components.append(country)
        }
        
        return components.joined(separator: ", ")
    }
}

public func reverseGeocodeLocation(latitude: Double, longitude: Double) -> Signal<ReverseGeocodedPlacemark?, NoError> {
    return Signal { subscriber in
        let geocoder = CLGeocoder()
        geocoder.reverseGeocodeLocation(CLLocation(latitude: latitude, longitude: longitude), completionHandler: { placemarks, _ in
            if let placemarks = placemarks, let placemark = placemarks.first {
                let result = ReverseGeocodedPlacemark(street: placemark.thoroughfare, city: placemark.locality, country: placemark.country, countryCode: placemark.isoCountryCode, state: placemark.administrativeArea)
                subscriber.putNext(result)
                subscriber.putCompletion()
            } else {
                subscriber.putNext(nil)
                subscriber.putCompletion()
            }
        })
        return ActionDisposable {
            geocoder.cancelGeocode()
        }
    }
}
