import MapKit
import PorchlightKit
import SwiftUI

extension Navigator {
    @MainActor var title: String {
        switch self {
        case .appleMaps: say("Mappe di Apple", "Apple Maps")
        case .googleMaps: "Google Maps"
        case .waze: "Waze"
        case .hereWeGo: "HERE WeGo"
        }
    }

    @MainActor static var installed: [Navigator] {
        allCases.filter { $0.probe.map(UIApplication.shared.canOpenURL) ?? true }
    }

    /// False when no app takes the link.
    @MainActor func go(latE7: Int32, lonE7: Int32) async -> Bool {
        guard let link = directions(latE7: latE7, lonE7: lonE7) else {
            let place = CLLocationCoordinate2D(latitude: Double(latE7) / 1e7, longitude: Double(lonE7) / 1e7)
            let item = MKMapItem(placemark: MKPlacemark(coordinate: place))
            // The name of the person would reach Apple.
            item.name = say("Posizione", "Location")
            return item.openInMaps(launchOptions: [MKLaunchOptionsDirectionsModeKey: MKLaunchOptionsDirectionsModeDefault])
        }
        // Never in the browser: the place would reach a site.
        if link.scheme == "https" { return await UIApplication.shared.open(link, options: [.universalLinksOnly: true]) }
        // The app is there. A no is an answer to iOS, which asks before leaving Lanternkin the first time.
        _ = await UIApplication.shared.open(link)
        return true
    }
}

/// Opens the chosen app, or asks which one when there is a choice to make.
@MainActor @Observable
final class Directions {
    fileprivate var isChoosing = false
    fileprivate private(set) var failed: Navigator?
    fileprivate private(set) var others: [Navigator] = []
    private var place: (latE7: Int32, lonE7: Int32) = (0, 0)

    func start(latE7: Int32, lonE7: Int32, with chosen: Navigator?) {
        place = (latE7, lonE7)
        let installed = Navigator.installed
        if let only = installed.count == 1 ? installed.first : chosen, installed.contains(only) {
            go(only)
        } else {
            ask(instead: nil)
        }
    }

    fileprivate func go(_ app: Navigator) {
        Task { if await !app.go(latE7: place.latE7, lonE7: place.lonE7) { ask(instead: app) } }
    }

    private func ask(instead app: Navigator?) {
        failed = app
        others = Navigator.installed.filter { $0 != app }
        isChoosing = true
    }

    fileprivate var question: String {
        guard let failed else { return say("Con quale app?", "With which app?") }
        let failure = say("\(failed.title) non si apre.", "\(failed.title) does not open.")
        return others.isEmpty ? failure : failure + " " + say("Quale app vuoi usare?", "Which app do you want to use?")
    }
}

extension View {
    /// Goes outside of what changes shape with the text, or the question closes with it.
    func question(of directions: Directions) -> some View {
        @Bindable var directions = directions
        return confirmationDialog(directions.question, isPresented: $directions.isChoosing, titleVisibility: .visible) {
            ForEach(directions.others, id: \.self) { app in Button(app.title) { directions.go(app) } }
            Button(say("Annulla", "Cancel"), role: .cancel) {}
        }
    }
}
