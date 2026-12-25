import Foundation

/// An app that can lead to a person. None of them ever gets the name.
public enum Navigator: String, CaseIterable, Sendable {
    case appleMaps, googleMaps, waze, hereWeGo

    /// iOS answers whether an app opens it only for the schemes in LSApplicationQueriesSchemes.
    /// Nil for Apple Maps: without it, iOS offers to get it back.
    public var probe: URL? {
        switch self {
        case .appleMaps: nil
        case .googleMaps: URL(string: "comgooglemaps://")
        case .waze: URL(string: "waze://")
        case .hereWeGo: URL(string: "here-location://")
        }
    }

    /// From where the phone is. Nil for Apple Maps, which is opened with MapKit.
    public func directions(latE7: Int32, lonE7: Int32) -> URL? {
        let place = String(format: "%.7f,%.7f", Double(latE7) / 1e7, Double(lonE7) / 1e7)
        return switch self {
        case .appleMaps: nil
        case .googleMaps: URL(string: "comgooglemaps://?daddr=\(place)")
        case .waze: URL(string: "waze://?ll=\(place)&navigate=yes")
        // The only link HERE documents. It is also a web page: open it only as a universal link.
        case .hereWeGo: URL(string: "https://share.here.com/r/mylocation/\(place)?m=d")
        }
    }
}
