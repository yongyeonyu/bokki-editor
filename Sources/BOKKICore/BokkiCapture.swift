import AVFoundation
import BokkiEncoderCore
import ImageIO
import UniformTypeIdentifiers

/// Read the small subset of CAM/Filter metadata the editor can explain. Never
/// infer pixel processing from the name of a selected look or from the filename.
public struct BokkiCapture: Equatable, Sendable {
    static let capture = "com.taption.shotguide.capture"
    static let reference = "com.bokki.colorreference"
    static let processed = "com.bokki.look.applied"

    public private(set) var fromCamera = false
    public private(set) var calibrationApplied: Bool?
    public private(set) var qrProcessed = false
    public private(set) var lookID: String?
    public private(set) var lookName: String?
    public private(set) var lookIntensity: Double?
    public var lookPercent: Int? { lookIntensity.map { Int(($0 * 100).rounded()) } }
    /// The CAM recipe flag only describes a full-frame look, never an instruction to apply it.
    public private(set) var lookApplied: Bool?
    public private(set) var recipe: CutLook?
    public private(set) var ambiguousLook = false
    public var recognized: Bool { fromCamera || calibrationApplied != nil || qrProcessed }

    private struct Calibration: Decodable {
        let version: Int
        let matrix: [Double]
        let appliedToPixels: Bool
    }

    private static func key(_ item: AVMetadataItem) -> String? {
        if item.identifier == .commonIdentifierSoftware || item.identifier == .quickTimeMetadataSoftware ||
            item.commonKey == .commonKeySoftware { return "software" }
        if let id = item.identifier?.rawValue, id.hasPrefix("mdta/") { return String(id.dropFirst(5)) }
        return item.keySpace == .quickTimeMetadata ? item.key as? String : nil
    }

    private static func calibration(_ text: String) -> Bool? {
        guard text.utf8.count <= 65_536,
              let ref = try? JSONDecoder().decode(Calibration.self, from: Data(text.utf8)),
              ref.version == 1, ref.matrix.count == 9, ref.matrix.allSatisfy(\.isFinite) else { return nil }
        return ref.appliedToPixels
    }

    private mutating func readLook(_ values: [String: String]) {
        fromCamera = true
        guard let rawID = values["lutIdentifier"], rawID.range(of: "^[A-Za-z0-9_-]{1,100}$", options: .regularExpression) != nil else { return }
        let id = CameraLookCatalog.aliases[rawID] ?? rawID
        if id.hasPrefix("shotguide-") { lookID = String(id.dropFirst("shotguide-".count)) }
        lookName = lookID.flatMap { CameraLookCatalog.names[$0] } ?? (lookID ?? id).replacingOccurrences(of: "_", with: " ")
        guard let raw = values["lutIntensity"], raw.utf8.count <= 32,
              let value = Double(raw), value.isFinite, value > 0, value <= 1 else { return }
        lookIntensity = value
        guard values["lutRecipeVersion"] == "1", values["lutScope"] == "full_frame" else { return }
        let role = values["outputRole"]
        switch values["lutApplied"] {
        case "1" where role != "original":
            lookApplied = true
        case "0" where role == nil || role == "original":
            lookApplied = false
            if let lookID, CameraLookCatalog.names[lookID] != nil {
                recipe = CutLook(id: lookID, intensity: value)
            }
        default:
            ambiguousLook = true
        }
    }

    public static func read(_ items: [AVMetadataItem]) async -> Self {
        var result = Self()
        for item in items {
            guard let field = key(item), [capture, reference, processed, "software"].contains(field),
                  let text = try? await item.load(.stringValue), text.utf8.count <= 65_536 else { continue }
            switch field {
            case "software":
                if text.hasPrefix("BOKKI CAM ") { result.fromCamera = true }
            case capture:
                guard let values = VideoEncoding.captureFields(text), !values.isEmpty else { result.ambiguousLook = true; continue }
                result.readLook(values)
            case reference:
                result.calibrationApplied = calibration(text)
            case processed:
                if text == "1" { result.qrProcessed = true }
            default: break
            }
        }
        let duplicate = items.filter { key($0) == capture }.count > 1
        let qrConflict = result.lookApplied == false && items.contains { key($0) == processed }
        if duplicate || qrConflict {
            result.ambiguousLook = true
            result.lookApplied = nil
            result.recipe = nil
            if duplicate {
                result.lookID = nil
                result.lookName = nil
                result.lookIntensity = nil
            }
        }
        return result
    }

    /// Local photo scenes retain only the approved CAM look fields. Never persist
    /// arbitrary EXIF, a location, a RAW pairing key or the camera's whole comment.
    public struct PhotoLook: Codable, Hashable, Sendable {
        fileprivate let id: String
        fileprivate let intensity: Double
        fileprivate let applied: Bool

        public var capture: BokkiCapture {
            var result = BokkiCapture()
            result.readLook(["lutIdentifier": id, "lutIntensity": String(intensity), "lutRecipeVersion": "1",
                             "lutScope": "full_frame", "lutApplied": applied ? "1" : "0"])
            return result
        }
    }

    public static func photoLook(in data: Data) -> PhotoLook? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let type = CGImageSourceGetType(source) as String?,
              [UTType.jpeg.identifier, UTType.heic.identifier].contains(type),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [String: Any],
              let exif = properties[kCGImagePropertyExifDictionary as String] as? [String: Any],
              let comment = exif[kCGImagePropertyExifUserComment as String] as? String else { return nil }
        return photoLook(comment: comment)
    }

    static func photoLook(comment: String) -> PhotoLook? {
        guard comment.hasPrefix("BOKKI CAM;"), comment.utf8.count <= 16_384 else { return nil }
        var fields: [String: String] = [:]
        for entry in comment.split(separator: ";").dropFirst() {
            let pair = entry.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
            guard pair.count == 2 else { continue }
            guard fields.updateValue(String(pair[1]), forKey: String(pair[0])) == nil else { return nil }
        }
        var capture = BokkiCapture()
        capture.readLook(fields)
        guard let applied = capture.lookApplied, let id = capture.lookID, CameraLookCatalog.names[id] != nil,
              let raw = fields["lutIntensity"], let intensity = Double(raw) else { return nil }
        return PhotoLook(id: "shotguide-" + id, intensity: intensity, applied: applied)
    }

    // Only recover the camera fields from a pre-render source. A temporary render
    // must not bring GPS or other unrelated source metadata back into the file.
    static func cameraItems(_ items: [AVMetadataItem]) async -> [AVMetadataItem] {
        var result: [AVMetadataItem] = []
        for item in items {
            switch key(item) {
            case capture, reference, processed: result.append(item)
            case "software":
                if let text = try? await item.load(.stringValue), text.hasPrefix("BOKKI CAM ") { result.append(item) }
            default: break
            }
        }
        return result
    }

    /// Compare the actual values, including unknown capture fields and the full
    /// lens matrix. A summary such as "applied" cannot prove that two matrices match.
    static func verifyMovieMetadata(_ expected: [AVMetadataItem], in movie: AVAsset) async throws {
        func values(_ items: [AVMetadataItem]) async throws -> [String: [String]] {
            var result: [String: [String]] = [:]
            for item in await cameraItems(items) {
                guard let field = key(item), let value = try await item.load(.stringValue) else { continue }
                result[field, default: []].append(value)
            }
            return result.mapValues { $0.sorted() }
        }
        let wanted = try await values(expected)
        let actual = try await values(movie.load(.metadata))
        guard wanted == actual else {
            throw CoreError(tr("Camera or color processing information changed. The movie was not saved.",
                               "촬영 또는 색보정 정보가 달라져 영상을 저장하지 않았어요."))
        }
    }

    /// A clip-level flag must never claim that an entire montage is graded.
    /// Generated overlay/dissolve segments can hide additional original sources.
    static func movieMetadata(_ items: [AVMetadataItem], plan: EditPlan, pictureRendered: Bool = false) async -> [AVMetadataItem] {
        let single = plan.cameraSource != nil
        let graded = plan.cameraLookBaked
        if single {
            guard pictureRendered || plan.cameraPictureRendered else { return items }
            let rendered = await VideoEncoding.renderedCameraMetadata(items)
            guard graded else { return rendered }
            // A pending lens correction must never run on top of a new creative look.
            var protected: [AVMetadataItem] = []
            for item in rendered {
                if key(item) == reference, let value = try? await item.load(.stringValue),
                   calibration(value) == false { continue }
                protected.append(item)
            }
            return protected
        }
        var retained: [AVMetadataItem] = []
        for item in items {
            let field = key(item)
            if field == capture || field == reference || field == processed { continue }
            // A montage does not have the reference take's single location.
            if item.commonKey == .commonKeyLocation || field?.hasPrefix("com.apple.quicktime.location.") == true {
                continue
            }
            if field == "software", let value = try? await item.load(.stringValue), value.hasPrefix("BOKKI CAM ") { continue }
            retained.append(item)
        }
        return retained
    }
}

extension EditProject {
    /// Only untouched, explicitly ungraded CAM takes may join a color match.
    public func lookTargets(captures: [UUID: BokkiCapture], supported: Set<String>) -> [Cut] {
        cuts.filter { cut in
            guard !cut.isDeleted, cut.look == nil, cut.timelapse == nil, let capture = captures[cut.clipID],
                  !capture.qrProcessed, capture.lookApplied == false, let recipe = capture.recipe else { return false }
            return supported.contains(recipe.id)
        }
    }

    /// Offer one-tap ordering only for untouched takes. Keep the selection order for tied timestamps.
    public func captureOrder(cameraIDs: Set<UUID>) -> [Cut]? {
        guard cuts.count > 1, Set(cuts.map(\.clipID)).count == cuts.count,
              !hasExplicitPlacement, overlayList.isEmpty, audioList.isEmpty, subtitles?.isEmpty != false else { return nil }
        var dated: [(Int, Cut, Date)] = []
        for (i, cut) in cuts.enumerated() {
            guard cameraIDs.contains(cut.clipID), let source = clip(cut.clipID), let date = source.creationDate,
                  !cut.isDeleted, cut.start.cmTime == .zero, cut.end == source.duration,
                  cut.trackID == cuts.first?.trackID, !cut.needsRender, cut.transitionOut == nil,
                  cut.timelapse == nil, cut.look == nil else { return nil }
            dated.append((i, cut, date))
        }
        let sorted = dated.sorted { $0.2 == $1.2 ? $0.0 < $1.0 : $0.2 < $1.2 }.map { $0.1 }
        return sorted == cuts ? nil : sorted
    }
    public mutating func orderCaptures(cameraIDs: Set<UUID>) {
        guard let order = captureOrder(cameraIDs: cameraIDs) else { return }
        cuts = order
        touchModified()
    }
}

extension EditProject {
    /// A replacement is only offered when the whole shot is covered by the other camera.
    public func alternateShot(for cut: Cut, camera: ClipRef, audioOffset: Double? = nil, snap: (ClipRef, CMTime) -> CMTime) -> Cut? {
        guard cut.clipID != camera.id, !cut.isDeleted, cut.timelapse == nil, cut.speedGroup == nil,
              !camera.isImage, let source = clip(cut.clipID), !source.isImage else { return nil }
        let offset = audioOffset ?? source.creationDate.flatMap { base in camera.creationDate.map { base.timeIntervalSince($0) } }
        guard let offset, offset.isFinite else { return nil }
        let time = cut.start.seconds + offset
        guard time >= 0, time + cut.duration.seconds <= camera.duration.seconds + 0.00001 else { return nil }
        let start = snap(camera, CMTime(seconds: time, preferredTimescale: 60000))
        let end = start + cut.duration
        guard start >= .zero, end <= camera.duration.cmTime,
              abs((snap(camera, end) - end).seconds) < 0.00001 else { return nil }
        var replacement = cut
        replacement.clipID = camera.id
        replacement.start = RationalTime(start)
        replacement.end = RationalTime(end)
        return replacement
    }
}
