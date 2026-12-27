import CoreLocation
import MapLibre
import Observation
import PorchlightKit
import SealedMessage
import SwiftUI

/// Somebody on the map.
struct Pin: Equatable {
    enum Who: Hashable { case me, person(DeviceID) }

    let who: Who
    let name: String
    let figure: Figure?
    let lat, lon: Double
    let accuracyM: Double
    let isLit: Bool
    /// Read by VoiceOver.
    let sentence: String

    var coordinate: CLLocationCoordinate2D { CLLocationCoordinate2D(Place(lat: lat, lon: lon)) }

    /// A circle of so many metres around it.
    func circle(_ metres: Double, points: Int) -> [CLLocationCoordinate2D] {
        Place(lat: lat, lon: lon).circle(metres: metres, points: points).map(CLLocationCoordinate2D.init)
    }
}

private extension CLLocationCoordinate2D {
    init(_ place: Place) { self.init(latitude: place.lat, longitude: place.lon) }
}

/// What the map shows. Setting it again brings the map back after it was moved by hand.
struct MapTarget: Equatable {
    var person: DeviceID?
    var request = 0
}

/// Lets the eye ask where somebody is on the screen, at every frame.
@MainActor @Observable
final class MapEyes {
    @ObservationIgnored fileprivate weak var map: MLNMapView?
    /// Grows when the map stops after a move.
    fileprivate(set) var moves = 0

    func point(_ pin: Pin) -> CGPoint? {
        map.map { $0.convert(pin.coordinate, toPointTo: $0) }
    }
}

struct FamilyMap: UIViewRepresentable {
    @Environment(\.theme) private var theme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let server: URL
    let area: MapArea
    let isDetailed: Bool
    let language: Language
    let pins: [Pin]
    let target: MapTarget
    /// The parts covered by the panel and by the buttons.
    let covered: UIEdgeInsets
    let eyes: MapEyes
    let compass: Compass
    let select: (DeviceID) -> Void

    /// The pieces of map kept on this phone say where one has looked.
    static func forgetTiles() { MLNOfflineStorage.shared.clearAmbientCache { _ in } }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> MLNMapView {
        // Its messages can contain the addresses of the tiles, which say where one is looking.
        MLNLoggingConfiguration.shared.loggingLevel = .none
        // The style comes after the delegate, which otherwise would not hear that it is loaded.
        let map = SizedMap(frame: .zero, styleJSON: Self.emptyStyle)
        map.delegate = context.coordinator
        map.styleJSON = style
        map.automaticallyAdjustsContentInset = false
        map.logoView.isHidden = true
        // The credit is always written on the map, by the screen.
        map.attributionButton.isHidden = true
        map.compassView.isHidden = true
        map.isPitchEnabled = false
        map.isRotateEnabled = false
        map.allowsRotating = false
        map.maximumZoomLevel = 18
        if server == Demo.map {
            // There is no more map than this inside the app.
            map.minimumZoomLevel = 12
            map.maximumScreenBounds = MLNCoordinateBounds(
                sw: CLLocationCoordinate2D(latitude: 41.838, longitude: 12.394), ne: CLLocationCoordinate2D(latitude: 41.967, longitude: 12.567)
            )
        }
        context.coordinator.start = start
        context.coordinator.goToStart(map)
        context.coordinator.styleName = styleName
        context.coordinator.area = area
        context.coordinator.eyes = eyes
        context.coordinator.compass = compass
        map.sizeChanged = { [weak coordinator = context.coordinator, unowned map] in coordinator?.sizeChanged(map) }
        eyes.map = map
        return map
    }

    func updateUIView(_ map: MLNMapView, context: Context) {
        let coordinator = context.coordinator
        coordinator.select = select
        coordinator.animates = !reduceMotion
        if coordinator.styleName != styleName || coordinator.area != area {
            coordinator.area = area
            coordinator.start = start
            coordinator.goToStart(map)
            coordinator.styleName = styleName
            map.styleJSON = style
        }
        coordinator.showDetails(isDetailed, map.style)
        coordinator.show(pins, theme, on: map)
        coordinator.look(at: target, covered, on: map)
    }

    /// Where the map opens, before there is anybody to look at.
    private var start: (center: Place, zoom: Double) { server == Demo.map ? (Demo.myPlace, 13) : area.start }

    private static let emptyStyle = #"{"version":8,"sources":{},"layers":[]}"#

    private var styleName: String { theme.map + "." + language.rawValue }

    private var style: String {
        guard let file = Bundle.main.url(forResource: theme.map, withExtension: "json"),
              let text = try? String(contentsOf: file, encoding: .utf8) else { return Self.emptyStyle }
        var styled = area.written(in: text).replacingOccurrences(of: "{server}", with: server.absoluteString)
        // The map inside the app stops one level earlier.
        if server == Demo.map { styled = styled.replacingOccurrences(of: #""maxzoom":15"#, with: #""maxzoom":14"#) }
        // Names are chosen in this order: Italian, English, the one of the place. Streets and shops only have the last.
        return language == .italian ? styled : styled.replacingOccurrences(of: #"["get","name:it"],"#, with: "")
    }

    // MARK: Coordinator

    @MainActor
    final class Coordinator: NSObject, @preconcurrency MLNMapViewDelegate {
        var select: (DeviceID) -> Void = { _ in }
        var styleName = ""
        var area = MapArea.italy
        var start = MapArea.italy.start
        var animates = true
        weak var eyes: MapEyes?
        var compass: Compass?

        private var isDetailed = false
        private var theme = Theme.day
        private var pins: [Pin] = []
        private var annotations: [Pin.Who: PinAnnotation] = [:]
        private var target: MapTarget?
        private var covered = UIEdgeInsets.zero
        /// True until the map is moved by hand.
        private var isFollowing = true
        private var hasLooked = false

        /// The server can say late where its map is. Whoever has nobody to look at would stay over another country.
        func goToStart(_ map: MLNMapView) {
            guard !hasLooked, isFollowing else { return }
            map.setCenter(CLLocationCoordinate2D(start.center), zoomLevel: start.zoom, animated: false)
        }

        func showDetails(_ wanted: Bool, _ style: MLNStyle?) {
            guard wanted != isDetailed else { return }
            isDetailed = wanted
            applyDetails(style)
        }

        /// Their layers are in every style, hidden.
        private func applyDetails(_ style: MLNStyle?) {
            for layer in style?.layers ?? [] where layer.identifier.hasPrefix("detail_") { layer.isVisible = isDetailed }
        }

        func show(_ new: [Pin], _ theme: Theme, on map: MLNMapView) {
            guard new != pins || theme != self.theme else { return }
            pins = new
            self.theme = theme
            for (who, annotation) in annotations where !new.contains(where: { $0.who == who }) {
                map.removeAnnotation(annotation)
                annotations[who] = nil
            }
            for pin in new {
                if let annotation = annotations[pin.who] {
                    annotation.pin = pin
                    UIView.animate(withDuration: animates ? 0.4 : 0) { annotation.coordinate = pin.coordinate }
                    (map.view(for: annotation) as? PinView)?.show(pin, theme, compass)
                } else {
                    let annotation = PinAnnotation(pin)
                    annotations[pin.who] = annotation
                    map.addAnnotation(annotation)
                }
            }
            drawAreas(map.style)
            spread(on: map)
            if isFollowing, hasLooked { move(map) }
        }

        func look(at new: MapTarget, _ insets: UIEdgeInsets, on map: MLNMapView) {
            let isNew = new != target
            guard isNew || insets != covered || !hasLooked else { return }
            target = new
            covered = insets
            if isNew { isFollowing = true }
            guard isFollowing, map.bounds.height > 0 else { return }
            move(map)
        }

        /// The people can be known before the map has a size. Nothing else may happen after that, with the phone still.
        func sizeChanged(_ map: MLNMapView) {
            if isFollowing, !hasLooked, target != nil { move(map) }
        }

        private func move(_ map: MLNMapView, animated: Bool = true) {
            let wanted = target?.person.map { id in pins.filter { $0.who == .person(id) } } ?? pins
            guard !wanted.isEmpty else { return }
            var corners = wanted.flatMap { pin in
                // At least 250 m around: closer than that, one street would fill the screen.
                pin.circle(max(pin.accuracyM * 1.2, 250), points: 4)
            }
            // A figure stands above its place, a lamp is around it.
            let above: CGFloat = wanted.contains { $0.figure != nil } ? 62 : 30
            var edges = UIEdgeInsets(top: covered.top + above, left: 46, bottom: covered.bottom + 40, right: 46)
            // With very large text the panel is tall: the pins can then come closer to the buttons.
            let room = map.bounds.height - edges.top - edges.bottom
            edges.top -= min(60, max(0, 110 - room))
            // Before the panel is measured there can be no room left.
            guard map.bounds.height - edges.top - edges.bottom > 40 else { return }
            // The map learns its size from the layout: before that it moves to the right place with the wrong zoom.
            map.layoutIfNeeded()
            map.setVisibleCoordinates(
                &corners, count: UInt(corners.count), edgePadding: edges, direction: 0,
                duration: animated && animates && hasLooked ? 0.5 : 0, animationTimingFunction: CAMediaTimingFunction(name: .easeInEaseOut)
            )
            hasLooked = true
        }

        // MARK: Areas

        /// Where each person can be.
        private func drawAreas(_ style: MLNStyle?) {
            guard let style else { return }
            let areas = pins.filter { $0.isLit && $0.who != .me }.map { pin in
                var corners = pin.circle(pin.accuracyM, points: 72)
                return MLNPolygonFeature(coordinates: &corners, count: UInt(corners.count))
            }
            let shape = MLNShapeCollectionFeature(shapes: areas)
            let color = NSExpression(forConstantValue: UIColor(theme.halo))
            if let source = style.source(withIdentifier: "areas") as? MLNShapeSource {
                source.shape = shape
                // The style can be ready before the theme that comes with it.
                (style.layer(withIdentifier: "areas") as? MLNFillStyleLayer)?.fillColor = color
                (style.layer(withIdentifier: "area-edges") as? MLNLineStyleLayer)?.lineColor = color
                return
            }
            let source = MLNShapeSource(identifier: "areas", shape: shape, options: nil)
            style.addSource(source)
            let fill = MLNFillStyleLayer(identifier: "areas", source: source)
            fill.fillColor = color
            fill.fillOpacity = NSExpression(forConstantValue: 0.28)
            let edge = MLNLineStyleLayer(identifier: "area-edges", source: source)
            edge.lineColor = color
            edge.lineOpacity = NSExpression(forConstantValue: 0.5)
            edge.lineWidth = NSExpression(forConstantValue: 1)
            // Under the names of the streets.
            if let label = style.layers.first(where: { $0 is MLNSymbolStyleLayer }) {
                style.insertLayer(fill, below: label)
                style.insertLayer(edge, above: fill)
            } else {
                style.addLayer(fill)
                style.addLayer(edge)
            }
        }

        // MARK: Pins

        private func spread(on map: MLNMapView) {
            let people = pins.filter { $0.who != .me }
            let points = people.map { map.convert($0.coordinate, toPointTo: map) }
            // A figure rises above its place, and the name of a lamp hangs lower: one over the other needs the most room.
            let figures = people.count { $0.figure != nil }
            let spacing = CGSize(width: 62, height: figures == 0 ? 62 : figures == people.count ? 88 : 101)
            for (index, shift) in PinLayout.shifts(points, spacing: spacing).enumerated() {
                guard let annotation = annotations[people[index].who] else { continue }
                annotation.shift = shift
                annotation.depth = points[index].y + shift.dy
                (map.view(for: annotation) as? PinView)?.stand(annotation)
            }
        }

        // MARK: Delegate

        func mapView(_ map: MLNMapView, didFinishLoading style: MLNStyle) {
            applyDetails(style)
            drawAreas(style)
            // Before the style is there the map does not change its zoom.
            goToStart(map)
            if isFollowing { move(map, animated: false) }
        }

        /// The styles have no drawings of their own: they ask for them by name.
        func mapView(_ map: MLNMapView, didFailToLoadImage name: String) -> UIImage? { MapDrawings.image(name) }

        func mapView(_ map: MLNMapView, viewFor annotation: any MLNAnnotation) -> MLNAnnotationView? {
            guard let annotation = annotation as? PinAnnotation else { return nil }
            let view = PinView(annotation: annotation, reuseIdentifier: nil)
            view.show(annotation.pin, theme, compass)
            view.stand(annotation)
            return view
        }

        func mapView(_ map: MLNMapView, annotationCanShowCallout annotation: any MLNAnnotation) -> Bool { false }

        func mapView(_ map: MLNMapView, didSelect annotation: any MLNAnnotation) {
            map.deselectAnnotation(annotation, animated: false)
            if let pin = (annotation as? PinAnnotation)?.pin, case .person(let id) = pin.who { select(id) }
        }

        func mapView(_ map: MLNMapView, regionIsChangingWith reason: MLNCameraChangeReason) {
            if !reason.isDisjoint(with: [.gesturePan, .gesturePinch, .gestureZoomIn, .gestureZoomOut, .gestureOneFingerZoom]) {
                isFollowing = false
            }
            spread(on: map)
        }

        func mapView(_ map: MLNMapView, regionDidChangeAnimated animated: Bool) {
            spread(on: map)
            eyes?.moves += 1
        }
    }
}

/// Tells when it gets a new size.
private final class SizedMap: MLNMapView {
    var sizeChanged: () -> Void = {}
    private var lastSize = CGSize.zero

    override func layoutSubviews() {
        super.layoutSubviews()
        guard bounds.size != lastSize else { return }
        lastSize = bounds.size
        sizeChanged()
    }
}

private final class PinAnnotation: MLNPointAnnotation {
    var pin: Pin
    var shift = CGVector.zero
    /// How far down the screen it is.
    var depth: CGFloat = 0

    init(_ pin: Pin) {
        self.pin = pin
        super.init()
        coordinate = pin.coordinate
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError("Not used") }
}

/// The lamp or the figure, with its name. The middle of the lamp, or of the base, is on the place.
private final class PinView: MLNAnnotationView {
    private static let size = CGSize(width: 110, height: 92)
    private var content: (any UIView & UIContentView)?
    private var pin: Pin?
    private var shift = CGVector.zero
    private var depth: CGFloat = 0

    func show(_ pin: Pin, _ theme: Theme, _ compass: Compass?) {
        self.pin = pin
        let configuration = UIHostingConfiguration {
            PinLabel(pin: pin)
                // Behind, so that it takes no room and stays under the name.
                .background(alignment: .top) {
                    if pin.who == .me, pin.isLit, let compass { FacingCone(compass: compass, dotSize: PinLabel.dot) }
                }
                .environment(\.theme, theme)
        }.margins(.all, 0)
        if let content {
            content.configuration = configuration
        } else {
            let view = configuration.makeContentView()
            view.isUserInteractionEnabled = false
            view.backgroundColor = .clear
            addSubview(view)
            content = view
        }
        frame.size = Self.size
        content?.frame = bounds
        isEnabled = pin.who != .me
        isAccessibilityElement = true
        accessibilityLabel = if pin.who != .me {
            "\(pin.name). \(pin.sentence)"
        } else if pin.isLit {
            say("La tua posizione", "Your location")
        } else {
            say("La tua ultima posizione", "Your last location")
        }
        accessibilityTraits = pin.who == .me ? .staticText : .button
        place()
    }

    func stand(_ annotation: PinAnnotation) {
        (shift, depth) = (annotation.shift, annotation.depth)
        place()
    }

    private func place() {
        guard let pin else { return }
        centerOffset = CGVector(dx: shift.dx, dy: shift.dy + Self.size.height / 2 - PinLabel.ground(of: pin))
        // Whoever is lower on the screen is in front, as on a table.
        layer.zPosition = pin.who == .me ? 0 : (pin.isLit ? 2 : 1) + min(0.9, max(0, depth / 2_000))
    }

    /// Only the lamp and its name answer to a touch, not the empty corners.
    override func point(inside point: CGPoint, with event: UIEvent?) -> Bool {
        abs(point.x - bounds.midX) <= 32 && point.y >= -4 && point.y <= (pin.map(PinLabel.height) ?? 0) + 26
    }
}

private struct PinLabel: View {
    @Environment(\.theme) private var theme
    static let dot: CGFloat = 24
    private static let lamp: CGFloat = 44
    private static let figure: CGFloat = 59
    let pin: Pin

    /// Without the name.
    static func height(of pin: Pin) -> CGFloat {
        if pin.who == .me { return dot }
        return pin.figure == nil ? lamp : Miniature.height(width: figure)
    }

    /// How far the place is from the top.
    static func ground(of pin: Pin) -> CGFloat {
        pin.who == .me || pin.figure == nil ? height(of: pin) / 2 : Miniature.ground(width: figure)
    }

    var body: some View {
        VStack(spacing: pin.figure == nil ? 4 : 1) {
            if pin.who == .me {
                Circle().fill(pin.isLit ? Color.hex(0x17508F) : theme.off).stroke(.white, lineWidth: 3).frame(width: Self.dot - 3, height: Self.dot - 3).padding(1.5)
            } else if let figure = pin.figure {
                Miniature(figure: figure, isLit: pin.isLit, width: Self.figure)
            } else {
                Lamp(pin.name.initial, isLit: pin.isLit, size: Self.lamp, isOnMap: true)
            }
            Text(pin.name)
                .font(.system(size: 13, weight: .semibold))
                .lineLimit(1)
                .foregroundStyle(theme.ink)
                .padding(.horizontal, 8)
                .padding(.vertical, 2)
                .background(theme.sheet, in: .capsule)
            Spacer(minLength: 0)
        }
        .shadow(color: .black.opacity(0.18), radius: 2, y: 1)
        .frame(width: 110, height: 92)
    }
}

/// A beam of light from the middle of my dot. The map always has the north above.
private struct FacingCone: View {
    @Environment(\.theme) private var theme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private static let reach: CGFloat = 46
    let compass: Compass
    let dotSize: CGFloat

    var body: some View {
        if let facing = compass.facing {
            let color = theme.isDark ? Color.hex(0x9CC7F5) : Color.hex(0x17508F)
            Beam(halfWidth: facing.halfWidth)
                .fill(RadialGradient(
                    colors: [color.opacity(0.75), color.opacity(0)], center: .center, startRadius: dotSize / 2, endRadius: Self.reach
                ))
                .frame(width: Self.reach * 2, height: Self.reach * 2)
                .rotationEffect(.degrees(facing.angle))
                .animation(reduceMotion ? nil : .linear(duration: 0.12), value: facing)
                .offset(y: dotSize / 2 - Self.reach)
                .accessibilityHidden(true)
        }
    }
}

/// A slice of a circle around the top.
private struct Beam: Shape {
    var halfWidth: Double

    var animatableData: Double {
        get { halfWidth }
        set { halfWidth = newValue }
    }

    func path(in rect: CGRect) -> Path {
        var path = Path()
        let center = CGPoint(x: rect.midX, y: rect.midY)
        path.move(to: center)
        path.addArc(
            center: center, radius: rect.width / 2, startAngle: .degrees(-90 - halfWidth), endAngle: .degrees(-90 + halfWidth), clockwise: false
        )
        path.closeSubpath()
        return path
    }
}
