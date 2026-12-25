import UIKit

/// The drawings that the map styles ask for by name.
@MainActor
enum MapDrawings {
    /// "peak", or a drawing in the colours of one style: "porchlight-dark/place_food".
    static func image(_ name: String) -> UIImage? {
        switch name {
        case "peak": return peak
        case "trees": return trees
        default:
            let parts = name.split(separator: "/")
            guard parts.count == 2, let theme = Theme.all.first(where: { $0.map == parts[0] }) else { return nil }
            return detail(String(parts[1]), theme)
        }
    }

    private static func detail(_ name: String, _ theme: Theme) -> UIImage? {
        switch name {
        case "one_way": symbol("arrow.right", 9, .bold, UIColor(theme.soft))
        case "place_transport": place("tram.fill", theme)
        case "place_health": place("cross.fill", theme)
        case "place_culture": place("building.columns.fill", theme)
        case "place_services": place("info", theme)
        case "place_green": place("tree.fill", theme)
        case "place_food": place("fork.knife", theme)
        case "place_shops": place("bag.fill", theme)
        default: nil
        }
    }

    /// One quiet colour for every place: the bright ones are for the people.
    private static func place(_ name: String, _ theme: Theme) -> UIImage {
        let glyph = symbol(name, 9.5, .semibold, UIColor(theme.sheet))
        return UIGraphicsImageRenderer(size: CGSize(width: 20, height: 20)).image { _ in
            UIColor(theme.sheet).setFill()
            UIBezierPath(ovalIn: CGRect(x: 0, y: 0, width: 20, height: 20)).fill()
            // Paler than anybody on the map, also without a signal.
            UIColor(theme.soft).withAlphaComponent(theme.isDark ? 0.55 : 0.72).setFill()
            UIBezierPath(ovalIn: CGRect(x: 1, y: 1, width: 18, height: 18)).fill()
            glyph.draw(at: CGPoint(x: 10 - glyph.size.width / 2, y: 10 - glyph.size.height / 2))
        }
    }

    /// Drawn into a plain image: the map does not know about tints.
    private static func symbol(_ name: String, _ size: CGFloat, _ weight: UIImage.SymbolWeight, _ color: UIColor) -> UIImage {
        let configuration = UIImage.SymbolConfiguration(pointSize: size, weight: weight)
        let image = UIImage(systemName: name, withConfiguration: configuration)!.withTintColor(color, renderingMode: .alwaysOriginal)
        return UIGraphicsImageRenderer(size: image.size).image { _ in image.draw(at: .zero) }
    }

    // MARK: Eye theme

    private static let ink = UIColor(red: 0x8A / 255, green: 0x7A / 255, blue: 0x70 / 255, alpha: 1)

    private static let peak = UIGraphicsImageRenderer(size: CGSize(width: 40, height: 28)).image { _ in
        ink.setStroke()
        let outline = UIBezierPath()
        outline.move(to: CGPoint(x: 2, y: 26))
        for point in [CGPoint(x: 18, y: 2), CGPoint(x: 23, y: 11), CGPoint(x: 26, y: 8), CGPoint(x: 38, y: 26)] { outline.addLine(to: point) }
        let shade = UIBezierPath()
        shade.move(to: CGPoint(x: 19, y: 8))
        shade.addLine(to: CGPoint(x: 15, y: 19))
        shade.move(to: CGPoint(x: 22, y: 13))
        shade.addLine(to: CGPoint(x: 20, y: 22))
        for (path, width) in [(outline, 1.6), (shade, 1.1)] {
            path.lineWidth = width
            path.lineCapStyle = .round
            path.lineJoinStyle = .round
            path.stroke()
        }
    }

    /// Repeated over the woods. The trees stay inside the tile, so that no edge shows.
    private static let trees = UIGraphicsImageRenderer(size: CGSize(width: 64, height: 64)).image { _ in
        ink.setStroke()
        for foot in [CGPoint(x: 14, y: 26), CGPoint(x: 46, y: 36), CGPoint(x: 22, y: 58)] {
            let tree = UIBezierPath()
            tree.move(to: foot)
            tree.addLine(to: CGPoint(x: foot.x, y: foot.y - 5))
            tree.move(to: CGPoint(x: foot.x - 5, y: foot.y - 5))
            tree.addCurve(
                to: CGPoint(x: foot.x, y: foot.y - 17), controlPoint1: CGPoint(x: foot.x - 8, y: foot.y - 11),
                controlPoint2: CGPoint(x: foot.x - 3, y: foot.y - 14)
            )
            tree.addCurve(
                to: CGPoint(x: foot.x + 5, y: foot.y - 5), controlPoint1: CGPoint(x: foot.x + 3, y: foot.y - 14),
                controlPoint2: CGPoint(x: foot.x + 8, y: foot.y - 11)
            )
            tree.close()
            tree.lineWidth = 1.2
            tree.stroke()
        }
    }
}
