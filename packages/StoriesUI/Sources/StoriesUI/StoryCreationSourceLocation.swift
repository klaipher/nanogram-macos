import ImageDecodeXPC
import AVFoundation
import CoreLocation
import ImageIO

struct StoryCreationSourceLocation: Codable, Equatable {
    let latitude: Double
    let longitude: Double

    init?(latitude: Double, longitude: Double) {
        let coordinate = CLLocationCoordinate2D(latitude: latitude, longitude: longitude)
        guard latitude.isFinite, longitude.isFinite, CLLocationCoordinate2DIsValid(coordinate) else { return nil }
        self.latitude = latitude
        self.longitude = longitude
    }

    var coordinate: CLLocationCoordinate2D? {
        let coordinate = CLLocationCoordinate2D(latitude: latitude, longitude: longitude)
        return CLLocationCoordinate2DIsValid(coordinate) ? coordinate : nil
    }

    static func photo(at url: URL, client: ImageDecodeClient = .shared) -> Self? {
        guard let data = isolatedImageData(contentsOf: url),
              let properties = client.decodeSynchronously(data, options: ImageDecodeOptions(thumbnail: false, transform: false, probeOnly: true))?.properties,
              let gps = properties[kCGImagePropertyGPSDictionary as String] as? [String: Any],
              let latitude = gps[kCGImagePropertyGPSLatitude as String] as? Double,
              let longitude = gps[kCGImagePropertyGPSLongitude as String] as? Double else { return nil }
        let latitudeRef = gps[kCGImagePropertyGPSLatitudeRef as String] as? String
        let longitudeRef = gps[kCGImagePropertyGPSLongitudeRef as String] as? String
        return Self(latitude: latitudeRef?.uppercased() == "S" ? -abs(latitude) : latitude,
                    longitude: longitudeRef?.uppercased() == "W" ? -abs(longitude) : longitude)
    }

    static func isVideoLocation(_ item: AVMetadataItem) -> Bool {
        return isVideoLocation(identifier: item.identifier, commonKey: item.commonKey)
    }

    static func isVideoLocation(identifier: AVMetadataIdentifier?, commonKey: AVMetadataKey?) -> Bool {
        return commonKey == .commonKeyLocation || identifier == .quickTimeMetadataLocationISO6709
            || identifier == .quickTimeUserDataLocationISO6709
    }

    @available(macOS 12.0, *)
    static func video(_ asset: AVAsset) async -> Self? {
        guard let formats = try? await asset.load(.availableMetadataFormats) else { return nil }
        for format in formats {
            guard !Task.isCancelled else { return nil }
            guard let items = try? await asset.loadMetadata(for: format) else { continue }
            for item in items where isVideoLocation(item) {
                guard let value = try? await item.load(.stringValue), let location = Self(iso6709: value) else { continue }
                return location
            }
        }
        return nil
    }

    init?(iso6709: String) {
        let value = iso6709.trimmingCharacters(in: .whitespacesAndNewlines)
        guard value.first == "+" || value.first == "-",
              let longitudeStart = value.dropFirst().firstIndex(where: { $0 == "+" || $0 == "-" }),
              let latitude = Double(value[..<longitudeStart]) else { return nil }
        let longitudeEnd = value[value.index(after: longitudeStart)...].firstIndex { $0 == "+" || $0 == "-" || $0 == "/" } ?? value.endIndex
        guard let longitude = Double(value[longitudeStart..<longitudeEnd]) else { return nil }
        self.init(latitude: latitude, longitude: longitude)
    }
}
