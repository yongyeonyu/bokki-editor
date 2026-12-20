import CoreMedia
import CryptoKit
import Foundation

/// Read-only BOKKI Creator v1 handoff. No external URLs, media or location fields.
public struct CreatorProject: Decodable, Sendable, Identifiable {
    public struct Asset: Decodable, Sendable {
        public enum Kind: String, Decodable, Sendable { case video, photo }
        public enum Role: String, Decodable, Sendable { case original, processed, primary }
        public let localIdentifier: String
        public let kind: Kind
        public let capturedAt: Double
        public let duration: Double
        public let role: Role
    }
    public let version: Int
    public let id: UUID
    public let name: String
    public let updatedAt: Double
    public private(set) var assets: [Asset]
    public static let byteLimit = 16 * 1024 * 1024
    public enum Problem: Error { case invalid, empty, missing }

    public static func read(_ data: Data, expected: UUID? = nil) throws -> Self {
        guard data.count <= byteLimit, var doc = try? JSONDecoder().decode(Self.self, from: data),
              doc.version == 1, expected == nil || expected == doc.id, abs(doc.updatedAt) < 253_402_300_800,
              !doc.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, doc.name.count <= 100,
              doc.assets.count <= 50_000 else { throw Problem.invalid }
        var unique: [String: Asset] = [:]
        for item in doc.assets {
            let key = item.localIdentifier
            guard !key.isEmpty, key.utf8.count <= 512, !key.hasPrefix("bokki-"),
                  !key.contains(":"), !key.contains(where: { $0.isWhitespace }), key.rangeOfCharacter(from: .controlCharacters) == nil,
                  item.capturedAt.isFinite, abs(item.capturedAt) < 253_402_300_800,
                  item.duration.isFinite, item.duration >= 0, item.duration < 864_000 else { throw Problem.invalid }
            if let first = unique[key] {
                guard first.kind == item.kind, first.role == item.role, first.capturedAt == item.capturedAt,
                      first.duration == item.duration else { throw Problem.invalid }
            } else { unique[key] = item }
        }
        var seen = Set<String>()
        doc.assets = doc.assets.filter { seen.insert($0.localIdentifier).inserted }.sorted { $0.capturedAt < $1.capturedAt }
        return doc
    }

    /// A single original/processed pair represents one capture. Never collapse
    /// a burst, several simultaneous cameras, or a group containing a primary.
    public func selected(photos: Bool, available: Set<String>? = nil) -> [Asset] {
        let values = assets.filter { photos || $0.kind == .video }
        let groups = Dictionary(grouping: values) { item in
            item.kind.rawValue + "-" + String(Int64((item.capturedAt * 1000).rounded()))
        }
        var skip = Set<String>()
        for pair in groups.values where pair.count == 2 {
            if let raw = pair.first(where: { $0.role == .original }), let processed = pair.first(where: { $0.role == .processed }) {
                if let available, !available.contains(processed.localIdentifier), available.contains(raw.localIdentifier) {
                    skip.insert(processed.localIdentifier)
                } else { skip.insert(raw.localIdentifier) }
            }
        }
        return values.filter { !skip.contains($0.localIdentifier) }
    }

    public static func linkedID(_ url: URL) -> UUID? {
        guard let id = UUID(uuidString: url.lastPathComponent),
              url.absoluteString.lowercased() == "bokkieditor://creator/" + id.uuidString.lowercased() else { return nil }
        return id
    }

    /// Always use the duration resolved by Photos. A manifest must not trim a
    /// source, or fabricate extra time at the end of the edit.
    public func assemble(_ resolved: [String: ClipRef], photos: Bool) throws -> EditProject {
        let items = selected(photos: photos, available: Set(resolved.keys))
        let videos = items.filter { $0.kind == .video }
        let pictures = items.filter { $0.kind == .photo }
        guard !videos.isEmpty || !pictures.isEmpty else { throw Problem.empty }
        var project = EditProject(id: id, name: name)
        var windows: [(start: Double, end: Double, at: CMTime, length: CMTime)] = []
        var cursor = CMTime.zero
        for item in videos {
            guard let clip = resolved[item.localIdentifier], !clip.isImage, clip.assetIdentifier == item.localIdentifier,
                  clip.duration.cmTime.isNumeric, clip.duration.seconds > 0 else { throw Problem.missing }
            project.addClip(clip)
            windows.append((item.capturedAt, item.capturedAt + clip.duration.seconds, cursor, clip.duration.cmTime))
            cursor = cursor + clip.duration.cmTime
        }
        var groups: [Int: [(Double, ClipRef)]] = [:]
        var upcoming = 0, farthest = 0
        for picture in pictures {
            guard let clip = resolved[picture.localIdentifier], clip.creatorPhotoID == picture.localIdentifier else {
                throw Problem.missing
            }
            if windows.isEmpty { project.addClip(clip); continue }
            let t = picture.capturedAt
            // Both lists are sorted. Track the farthest end among earlier
            // takes, including long recordings that overlap shorter ones.
            while upcoming < windows.count, windows[upcoming].start <= t {
                if windows[upcoming].end > windows[farthest].end { farthest = upcoming }
                upcoming += 1
            }
            let i: Int
            if upcoming == 0 { i = 0 }
            else if windows[upcoming - 1].end > t { i = upcoming - 1 }
            else if upcoming == windows.count || t - windows[farthest].end <= windows[upcoming].start - t { i = farthest }
            else { i = upcoming }
            groups[i, default: []].append((t - windows[i].start, clip))
        }
        for i in windows.indices {
            guard let group = groups[i] else { continue }
            let shot = windows[i]
            let ticks = CMTimeScale(60_000)
            let length = CMTimeConvertScale(shot.length, timescale: ticks, method: .roundTowardZero).value
            let span = min(Int64(ticks), length / Int64(group.count))
            guard span > 0 else { throw Problem.invalid }
            var next: Int64 = 0
            for (n, pair) in group.enumerated() {
                // Reserve enough space for every remaining picture, including
                // bursts at exactly the same time. Never extend the video.
                let target = Int64(max(0, min(shot.length.seconds, pair.0)) * Double(ticks))
                let latest = length - span * Int64(group.count - n)
                let offset = max(next, min(target, latest))
                let time = shot.at + CMTime(value: offset, timescale: ticks)
                let range = CMTimeRange(start: .zero, duration: CMTime(value: span, timescale: ticks))
                project.clips.append(pair.1)
                if project.overlays == nil { project.overlays = [] }
                project.overlays?.append(OverlayClip(clipID: pair.1.id, start: RationalTime(.zero),
                    end: RationalTime(range.duration), timelineStart: RationalTime(time)))
                next = offset + span
            }
        }
        project.extra = ["bokkiCreator": .string(id.uuidString), "creatorRevision": .double(updatedAt),
                         "creatorPhotos": .bool(photos)]
        let digest = try project.creatorDigest()
        project.extra?["creatorDigest"] = .string(digest)
        return project
    }
}

extension ClipRef {
    public static let creatorPhotoPrefix = imagePrefix + "photos:"
    public var creatorPhotoID: String? {
        assetIdentifier.hasPrefix(Self.creatorPhotoPrefix) ? String(assetIdentifier.dropFirst(Self.creatorPhotoPrefix.count)) : nil
    }
}

extension EditProject {
    public var isCreatorProject: Bool { extra?["bokkiCreator"] != nil }
    fileprivate func creatorDigest() throws -> String {
        var clean = self
        clean.extra?.removeValue(forKey: "creatorDigest")
        clean.playhead = nil
        return Data(SHA256.hash(data: try clean.jsonData())).base64EncodedString()
    }

    /// Preserve local changes, duplicates, older handoffs and unrelated ID collisions.
    public func canRefreshCreator(from doc: CreatorProject, photos: Bool) -> Bool {
        guard id == doc.id, extra?["bokkiCreator"] == .string(id.uuidString),
              let last = extra?["creatorRevision"]?.doubleValue, doc.updatedAt >= last,
              doc.updatedAt > last || extra?["creatorPhotos"] != .bool(photos),
              let digest = try? creatorDigest() else { return false }
        return extra?["creatorDigest"] == .string(digest)
    }
}
