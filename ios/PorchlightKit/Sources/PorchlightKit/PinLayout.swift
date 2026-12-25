import CoreGraphics

/// Keeps the pins of people in the same place apart from each other.
public enum PinLayout {
    private static let perRow = 4

    /// How far to move each pin, in the order given. The caller keeps the order
    /// fixed, so that people do not swap places while the map moves. `spacing` is
    /// the room each one takes: beside, and above or below.
    public static func shifts(_ points: [CGPoint], spacing: CGSize) -> [CGVector] {
        var shifts = Array(repeating: CGVector.zero, count: points.count)
        var left = Array(points.indices)
        while let first = left.first {
            left.removeFirst()
            var group = [first]
            var next = 0
            while next < group.count {
                let from = points[group[next]]
                let near = left.filter { hypot((points[$0].x - from.x) / spacing.width, (points[$0].y - from.y) / spacing.height) < 1 }
                group += near
                left.removeAll(where: near.contains)
                next += 1
            }
            guard group.count > 1 else { continue }
            group.sort()
            place(group, points, spacing, &shifts)
        }
        return shifts
    }

    private static func place(_ group: [Int], _ points: [CGPoint], _ spacing: CGSize, _ shifts: inout [CGVector]) {
        let count = CGFloat(group.count)
        let middle = CGPoint(x: group.map { points[$0].x }.reduce(0, +) / count, y: group.map { points[$0].y }.reduce(0, +) / count)
        let rows = (group.count + perRow - 1) / perRow
        for (place, index) in group.enumerated() {
            let (row, column) = place.quotientAndRemainder(dividingBy: perRow)
            let inRow = min(perRow, group.count - row * perRow)
            let x = middle.x + (CGFloat(column) - CGFloat(inRow - 1) / 2) * spacing.width
            let y = middle.y + (CGFloat(row) - CGFloat(rows - 1) / 2) * spacing.height
            shifts[index] = CGVector(dx: x - points[index].x, dy: y - points[index].y)
        }
    }
}
