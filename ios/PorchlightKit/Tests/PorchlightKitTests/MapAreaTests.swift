import Foundation
import Synchronization
import Testing

@testable import PorchlightKit

@Suite struct MapAreaTests {
    private func area(_ text: String) -> MapArea? { MapArea(Data(text.utf8)) }

    @Test func readsTheBoxesOfTheServer() throws {
        let read = try #require(area(#"{"boxes":[[-5.2,41.3,9.6,51.1],[8.4,41.3,9.7,43.1]]}"#))
        #expect(read.boxes == [.init(west: -5.2, south: 41.3, east: 9.6, north: 51.1), .init(west: 8.4, south: 41.3, east: 9.7, north: 43.1)])
    }

    /// Whatever is accepted here is written inside the style of the map.
    @Test(arguments: [
        "", "[]", "{}", #"{"boxes":[]}"#, #"{"boxes":[[1,2,3]]}"#, #"{"boxes":[[1,2,3,4,5]]}"#, #"{"boxes":[["1",2,3,4]]}"#,
        #"{"boxes":[[9,41,8,43]]}"#, #"{"boxes":[[8,43,9,41]]}"#, #"{"boxes":[[8,41,8,43]]}"#,
        #"{"boxes":[[-181,41,9,43]]}"#, #"{"boxes":[[8,41,181,43]]}"#, #"{"boxes":[[8,-91,9,43]]}"#, #"{"boxes":[[8,41,9,91]]}"#,
        #"{"boxes":[[8,41,9,43],[9,41,8,43]]}"#,
    ])
    func refusesWhatIsNotAnArea(_ text: String) { #expect(area(text) == nil) }

    @Test func refusesTooManyBoxes() {
        let box = "[8,41,9,43]"
        #expect(area(#"{"boxes":[\#(Array(repeating: box, count: 20).joined(separator: ","))]}"#) != nil)
        #expect(area(#"{"boxes":[\#(Array(repeating: box, count: 21).joined(separator: ","))]}"#) == nil)
    }

    @Test func isWrittenInTheStyle() throws {
        let read = try #require(area(#"{"boxes":[[-5,41,9,51],[8,40,10,43.5]]}"#))
        let style = read.written(in: #"{"bounds":"{bounds}","a":{"type":"MultiPolygon","coordinates":"{area}"},"b":"{area}"}"#)
        struct Style: Decodable {
            struct Shape: Decodable { let coordinates: [[[[Double]]]] }
            let bounds: [Double]
            let a: Shape
            let b: [[[[Double]]]]
        }
        let made = try JSONDecoder().decode(Style.self, from: Data(style.utf8))
        #expect(made.bounds == [-5, 40, 10, 51])
        #expect(made.a.coordinates == [
            [[[-5, 41], [9, 41], [9, 51], [-5, 51], [-5, 41]]], [[[8, 40], [10, 40], [10, 43.5], [8, 43.5], [8, 40]]],
        ])
        #expect(made.b == made.a.coordinates)
    }

    /// Before anybody is on the map, the first box fills the screen of a phone.
    @Test func opensOnTheFirstBox() throws {
        let italy = MapArea.italy.start
        #expect(abs(italy.center.lon - 12.6) < 0.01)
        #expect((41...42.5).contains(italy.center.lat))
        #expect((4.2...5).contains(italy.zoom))
        let man = try #require(area(#"{"boxes":[[-4.9,54,-4.2,54.5],[-180,-85,180,85]]}"#)).start
        #expect(abs(man.center.lon + 4.55) < 0.01)
        #expect((8...9.5).contains(man.zoom))
        let world = try #require(area(#"{"boxes":[[-180,-85,180,85]]}"#)).start
        #expect((0...1).contains(world.zoom))
        // A narrow and tall one is seen whole too.
        let chile = try #require(area(#"{"boxes":[[-76,-56,-66,-17]]}"#)).start
        #expect((2...3.6).contains(chile.zoom))
    }

    // MARK: Asking the server

    private func asked(_ status: Int, _ body: String = "") async -> MapArea? {
        await MapArea.asked(of: testServer) { request in
            #expect(request.url?.absoluteString == "https://example.org/maps/area.json")
            // The maps are open: the token has nothing to do there.
            #expect(request.allHTTPHeaderFields?["Authorization"] == nil)
            return (Data(body.utf8), HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: nil)!)
        }
    }

    @Test func asksTheServer() async {
        #expect(await asked(200, #"{"boxes":[[8.4,41.3,9.7,43.1]]}"#)?.boxes.first?.west == 8.4)
    }

    /// Servers installed before there was a choice only have Italy.
    @Test func anOlderServerHasItaly() async { #expect(await asked(404) == .italy) }

    @Test func withoutAnAnswerNothingChanges() async {
        #expect(await asked(502) == nil)
        #expect(await asked(200, "<html>") == nil)
        let silent = await MapArea.asked(of: testServer) { _ in throw URLError(.notConnectedToInternet) }
        #expect(silent == nil)
    }

    // MARK: Kept

    @Test func isRememberedForItsServerOnly() throws {
        let phone = Phone()
        let store = MapAreaStore(folder: phone.folder)
        #expect(store.area(of: testServer) == nil)
        let read = try #require(area(#"{"boxes":[[8.4,41.3,9.7,43.1]]}"#))
        store.keep(read, of: testServer)
        #expect(MapAreaStore(folder: phone.folder).area(of: testServer) == read)
        #expect(store.area(of: ServerAddress("https://example.com")!) == nil)
        store.erase()
        #expect(store.area(of: testServer) == nil)
    }
}
