import Foundation

/// The album lists the most recent trip first. The shots in it play oldest first.
public enum Travel {
    public static func groups(_ dates: [Date?]) -> [[Int]] {
        let known = dates.indices.compactMap { i in dates[i].map { (index: i, date: $0) } }
        let sorted = known.sorted { a, b in
            a.date == b.date ? a.index < b.index : a.date < b.date
        }
        var groups: [[Int]] = []
        var previous: Date?
        for shot in sorted {
            if previous.map({ shot.date.timeIntervalSince($0) > 36 * 3600 }) ?? true { groups.append([]) }
            groups[groups.count - 1].append(shot.index)
            previous = shot.date
        }
        groups.reverse()
        let undated = dates.indices.filter { dates[$0] == nil }
        if !undated.isEmpty { groups.append(undated) }
        return groups
    }
}

/// A single on-screen OpenStreetMap viewport. No surrounding or future tiles.
public struct PlaceMap: Sendable {
    public struct Tile: Sendable {
        public let x, y: Int
        public let left, top: Double
    }
    public let zoom: Int
    public let tiles: [Tile]
    public static let width = 448.0, height = 300.0

    public init?(latitude: Double, longitude: Double, zoom: Int, approximate: Bool) {
        guard (-85...85).contains(latitude), (-180...180).contains(longitude), (5...14).contains(zoom) else { return nil }
        func coordinate(_ value: Double) -> Double {
            approximate ? (value * 20).rounded() / 20 : value
        }
        self.zoom = zoom
        let count = 1 << zoom
        let world = Double(count) * 256
        let x = (coordinate(longitude) + 180) / 360 * world - Self.width / 2
        let radians = coordinate(latitude) * Double.pi / 180
        let y = (1 - asinh(tan(radians)) / .pi) / 2 * world - Self.height / 2
        var visible: [Tile] = []
        for row in Int(floor(y / 256))..<Int(ceil((y + Self.height) / 256)) where (0..<count).contains(row) {
            for col in Int(floor(x / 256))..<Int(ceil((x + Self.width) / 256)) {
                visible.append(Tile(x: (col + count) % count, y: row,
                                    left: Double(col * 256) - x, top: Double(row * 256) - y))
            }
        }
        tiles = visible
    }
}
