import BOKKICore
import CoreLocation
import Photos
import SwiftUI

/// How the home grid is grouped. "None" is one plain grid, newest first.
enum GroupMode: String, CaseIterable, Identifiable {
    case none, date, trip, place, format, orientation
    var id: String { rawValue }
    var title: String {
        switch self {
        case .none: tr("No grouping", "묶지 않음")
        case .date: tr("By date", "날짜별")
        case .trip: tr("Trips", "여행별")
        case .place: tr("By place", "장소별")
        case .format: tr("By format", "포맷별")
        case .orientation: tr("Landscape / portrait", "가로·세로")
        }
    }
}

/// A quick filter above the grid: pick the videos to use without scrolling through all of them.
enum VideoFilter: String, CaseIterable, Identifiable {
    case all, today, landscape, portrait, fourK, slowMotion
    var id: String { rawValue }
    var title: String {
        switch self {
        case .all: tr("All", "전체")
        case .today: tr("Filmed today", "오늘 촬영한 영상")
        case .landscape: tr("Landscape", "가로")
        case .portrait: tr("Portrait", "세로")
        case .fourK: "4K"
        case .slowMotion: tr("Slow-mo", "슬로모")
        }
    }
    @MainActor func matches(_ asset: PHAsset, shapes: ShapeCache, today: DateInterval?) -> Bool {
        switch self {
        case .all: true
        case .today:
            if let date = asset.creationDate, let today { date >= today.start && date < today.end }
            else { false }
        case .landscape: shapes.isLandscape(asset)
        case .portrait: !shapes.isLandscape(asset)
        case .fourK: max(asset.pixelWidth, asset.pixelHeight) >= 3840
        case .slowMotion: asset.mediaSubtypes.contains(.videoHighFrameRate)
        }
    }
}

/// One titled block of the grid. A plain grid is a single untitled section.
struct AssetSection: Identifiable {
    let id: String
    let title: String?
    let assets: [PHAsset]
}

enum AlbumSections {
    /// Filters first, then groups; sections keep the newest-first order of the library.
    @MainActor static func make(_ assets: [PHAsset], group: GroupMode, filter: VideoFilter, places: PlaceNames, shapes: ShapeCache) -> [AssetSection] {
        let today = filter == .today ? Calendar.current.dateInterval(of: .day, for: Date()) : nil
        let shown = filter == .all ? assets : assets.filter { filter.matches($0, shapes: shapes, today: today) }
        switch group {
        case .none:
            return [AssetSection(id: "all", title: nil, assets: shown)]
        case .date:
            let formatter = DateFormatter()
            formatter.locale = AppLanguage.current.locale
            formatter.dateStyle = .long
            formatter.timeStyle = .none
            return bucket(shown, key: { dayKey($0.creationDate) }, title: {
                $0.creationDate.map { formatter.string(from: $0) } ?? tr("Unknown date", "날짜 없음")
            })
        case .trip:
            let formatter = DateIntervalFormatter()
            formatter.locale = AppLanguage.current.locale
            formatter.dateStyle = .medium
            formatter.timeStyle = .none
            return Travel.groups(shown.map(\.creationDate)).compactMap { indices in
                let shots = indices.map { shown[$0] }
                guard let first = shots.first else { return nil }
                let title: String
                if let start = first.creationDate, let end = shots.last?.creationDate {
                    title = formatter.string(from: start, to: end)
                } else { title = tr("Unknown date", "날짜 없음") }
                return AssetSection(id: "trip-" + first.localIdentifier, title: title, assets: shots)
            }
        case .place:
            // Places are looked up once per area; until a name is known the video sits in "Finding place…".
            var order: [String] = [], groups: [String: [PHAsset]] = [:]
            for asset in shown {
                let name = asset.location.flatMap { places.cachedName(for: $0) } ?? (asset.location == nil ? tr("No location", "위치 없음") : tr("Finding place…", "장소 찾는 중"))
                if groups[name] == nil { order.append(name) }
                groups[name, default: []].append(asset)
            }
            // "No location" is the last tab, after the real places
            let noLocation = tr("No location", "위치 없음")
            if let i = order.firstIndex(of: noLocation) { order.append(order.remove(at: i)) }
            return order.map { AssetSection(id: "place-\($0)", title: $0, assets: groups[$0] ?? []) }
        case .format:
            return bucket(shown, key: { formatKey($0) }, title: { formatTitle($0) })
        case .orientation:
            return bucket(shown, key: { shapes.isLandscape($0) ? "landscape" : "portrait" },
                          title: { shapes.isLandscape($0) ? tr("Landscape", "가로") : tr("Portrait", "세로") })
        }
    }

    private static func bucket(_ assets: [PHAsset], key: (PHAsset) -> String, title: (PHAsset) -> String) -> [AssetSection] {
        var order: [String] = [], groups: [String: [PHAsset]] = [:], titles: [String: String] = [:]
        for asset in assets {
            let k = key(asset)
            if groups[k] == nil { order.append(k); titles[k] = title(asset) }
            groups[k, default: []].append(asset)
        }
        return order.map { AssetSection(id: $0, title: titles[$0], assets: groups[$0] ?? []) }
    }

    private static func dayKey(_ date: Date?) -> String {
        guard let date else { return "none" }
        let c = Calendar.current.dateComponents([.year, .month, .day], from: date)
        return "\(c.year ?? 0)-\(c.month ?? 0)-\(c.day ?? 0)"
    }

    /// 4K / 1080p / 720p (by the longer side) and slow-motion.
    private static func formatKey(_ asset: PHAsset) -> String {
        let r = max(asset.pixelWidth, asset.pixelHeight)
        let slow = asset.mediaSubtypes.contains(.videoHighFrameRate) ? "slow" : "normal"
        return "\(r >= 3840 ? "4k" : r >= 1920 ? "1080" : "720")-\(slow)"
    }

    private static func formatTitle(_ asset: PHAsset) -> String {
        let r = max(asset.pixelWidth, asset.pixelHeight)
        let size = r >= 3840 ? "4K" : r >= 1920 ? "1080p" : "720p"
        return asset.mediaSubtypes.contains(.videoHighFrameRate) ? "\(size) · " + tr("Slow-mo", "슬로모") : size
    }
}

/// Whether each video is landscape as it is shown (rotation applied). Until Photos answers, the stored
/// pixel size is used; the answer then arrives and the grid is redrawn.
@MainActor @Observable
final class ShapeCache {
    private let library: PhotoLibrary
    private var landscape: [String: Bool] = [:]
    @ObservationIgnored private var pending: Set<String> = []
    @ObservationIgnored private var queue: ArraySlice<PHAsset> = []
    @ObservationIgnored private var workers = 0
    @ObservationIgnored private var revision = -1
    /// Only a change from the initial pixel-based estimate needs regrouping.
    private(set) var version = 0

    init(library: PhotoLibrary) { self.library = library }

    func refreshIfNeeded() {
        guard revision != library.revision else { return }
        revision = library.revision
        queue = []
        landscape.removeAll()
        pending.removeAll()
    }

    func isLandscape(_ asset: PHAsset) -> Bool {
        if let known = landscape[asset.localIdentifier] { return known }
        request(asset)
        return asset.pixelWidth >= asset.pixelHeight
    }

    private func request(_ asset: PHAsset) {
        let id = asset.localIdentifier
        guard pending.insert(id).inserted else { return }
        queue.append(asset)
        guard workers < 4 else { return }
        workers += 1
        Task {
            defer { workers -= 1 }
            while let next = queue.popFirst() {
                if queue.isEmpty { queue = [] }
                let requestedRevision = revision
                let size = await library.displaySize(for: next)
                guard requestedRevision == revision else { continue }
                guard let size else { continue } // Avoid retrying cloud-only assets on each redraw.
                let actual = size.width >= size.height
                landscape[next.localIdentifier] = actual
                pending.remove(next.localIdentifier)
                if actual != (next.pixelWidth >= next.pixelHeight) { version += 1 }
            }
        }
    }

    func stopQueuedRequests() {
        for asset in queue { pending.remove(asset.localIdentifier) }
        queue = []
    }
}

/// Place names for the "by place" grouping. Reverse geocoding is slow and rate-limited, so each area
/// (about 1 km) is looked up once and kept for the session.
@MainActor @Observable
final class PlaceNames {
    /// Observed on purpose: when a name arrives, the grid that read it is redrawn.
    private var names: [String: String] = [:]
    @ObservationIgnored private var pending: Set<String> = []
    @ObservationIgnored private var queue: ArraySlice<(String, CLLocation)> = []
    @ObservationIgnored private var resolving = false
    private(set) var version = 0

    func cachedName(for location: CLLocation) -> String? {
        let key = Self.key(location)
        if let name = names[key] { return name }
        guard pending.insert(key).inserted else { return nil }
        queue.append((key, location))
        guard !resolving else { return nil }
        resolving = true
        Task {
            defer { resolving = false }
            while let (key, location) = queue.popFirst() {
                if queue.isEmpty { queue = [] }
                await lookUp(location, key: key)
                try? await Task.sleep(for: .milliseconds(1200))
            }
        }
        return nil
    }

    func stopQueuedRequests() {
        for (key, _) in queue { pending.remove(key) }
        queue = []
    }

    private func lookUp(_ location: CLLocation, key: String) async {
        let placemarks = try? await CLGeocoder().reverseGeocodeLocation(location)
        guard let p = placemarks?.first else {
            // offline or rate-limited: not remembered as a place; asked again later
            Task { try? await Task.sleep(nanoseconds: 30_000_000_000); pending.remove(key) }
            return
        }
        let name = [p.subLocality ?? p.locality, p.locality == p.subLocality ? nil : p.administrativeArea].compactMap { $0 }.first
            ?? p.name ?? tr("Unknown place", "알 수 없는 장소")
        names[key] = name
        pending.remove(key)
        version += 1
    }

    /// Rounded to about 0.01° (≈1 km), so nearby videos share one lookup.
    private static func key(_ location: CLLocation) -> String {
        String(format: "%.2f,%.2f", location.coordinate.latitude, location.coordinate.longitude)
    }
}
