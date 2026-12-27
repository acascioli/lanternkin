import Foundation

/// Where the map of a server is detailed. Whoever installs a server chooses it.
public struct MapArea: Equatable, Sendable {
    /// In degrees.
    public struct Box: Equatable, Sendable {
        public let west, south, east, north: Double
    }

    /// At least one. The first is where the map opens.
    public let boxes: [Box]

    /// What every server had before there was a choice.
    public static let italy = MapArea(boxes: [Box(west: 6.5, south: 35.3, east: 18.7, north: 47.2)])
    private static let most = 20

    private init(boxes: [Box]) { self.boxes = boxes }

    /// Nil unless every box is good: the numbers come from a server, and end up inside the style of the map.
    public init?(_ data: Data) {
        struct Answer: Decodable { let boxes: [[Double]] }
        guard let answer = try? JSONDecoder().decode(Answer.self, from: data), (1...Self.most).contains(answer.boxes.count) else { return nil }
        let good = answer.boxes.compactMap { box -> Box? in
            guard box.count == 4, box[0] >= -180, box[2] <= 180, box[0] < box[2], box[1] >= -90, box[3] <= 90, box[1] < box[3] else { return nil }
            return Box(west: box[0], south: box[1], east: box[2], north: box[3])
        }
        guard good.count == answer.boxes.count else { return nil }
        boxes = good
    }

    var data: Data { Data(#"{"boxes":[\#(boxes.map { "[\($0.west),\($0.south),\($0.east),\($0.north)]" }.joined(separator: ","))]}"#.utf8) }

    /// The styles have two empty places: the box that holds everything, and the shape of the area.
    public func written(in style: String) -> String {
        let bounds = [boxes.map(\.west).min()!, boxes.map(\.south).min()!, boxes.map(\.east).max()!, boxes.map(\.north).max()!]
        let shapes = boxes.map { box in
            let corners = [(box.west, box.south), (box.east, box.south), (box.east, box.north), (box.west, box.north), (box.west, box.south)]
            return "[[" + corners.map { "[\($0.0),\($0.1)]" }.joined(separator: ",") + "]]"
        }
        return style
            .replacingOccurrences(of: #""{bounds}""#, with: "\(bounds)")
            .replacingOccurrences(of: #""{area}""#, with: "[" + shapes.joined(separator: ",") + "]")
    }

    /// The first box, as large as it can be on a phone.
    public var start: (center: Place, zoom: Double) {
        let box = boxes[0]
        // On the square map of the world, from 0 to 1.
        func height(_ lat: Double) -> Double { asinh(tan(min(85, max(-85, lat)) * .pi / 180)) / (2 * .pi) }
        let (bottom, top) = (height(box.south), height(box.north))
        let zoom = min(log2(390 / 512 / ((box.east - box.west) / 360)), log2(500 / 512 / max(top - bottom, 1e-9)))
        let middle = atan(sinh((bottom + top) * .pi)) * 180 / .pi
        return (Place(lat: middle, lon: (box.west + box.east) / 2), min(14, max(0, zoom)))
    }

    /// Asks a server for its area. Nil when nothing certain is known, so that what was known stays.
    public static func asked(of server: ServerAddress, transport: Transport = ServerClient.network) async -> MapArea? {
        guard let (data, response) = try? await transport(URLRequest(url: server.url.appending(path: "/maps/area.json"))) else { return nil }
        return switch (response as? HTTPURLResponse)?.statusCode {
        case 200: MapArea(data)
        case 404: .italy
        default: nil
        }
    }
}

/// The area of the last answer, for when the app opens without a network.
public struct MapAreaStore: Sendable {
    private struct Record: Codable {
        let server: String
        let area: Data
    }

    private let file: URL

    public init(folder: URL) { file = folder.appending(path: "map-area.json") }

    public func area(of server: ServerAddress) -> MapArea? {
        guard let data = try? Data(contentsOf: file), let record = try? JSONDecoder().decode(Record.self, from: data),
              record.server == server.text else { return nil }
        return MapArea(record.area)
    }

    public func keep(_ area: MapArea, of server: ServerAddress) {
        try? JSONEncoder().encode(Record(server: server.text, area: area.data)).write(to: file, options: .atomic)
    }

    public func erase() { try? FileManager.default.removeItem(at: file) }
}
