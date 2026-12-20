import CoreMedia
import Foundation

extension EditProject {
    /// Imported FINALiER captions can follow a source frame even when no layer was
    /// moved explicitly. Pin only visible cues whose old anchor now moves them.
    /// A hidden caption must retain its anchor for later restoration.
    mutating func keepCaptionTimes(_ captions: [ResolvedSubtitle]) {
        let before = Dictionary(captions.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        guard var rows = subtitles else { return }
        for i in rows.indices where rows[i].anchorClipID != nil {
            guard let cue = before[rows[i].id], fullTimelineStart(of: rows[i]) != cue.start else { continue }
            rows[i].start = RationalTime(cue.start)
            rows[i].end = RationalTime(cue.end)
            rows[i].anchorClipID = nil
            rows[i].anchorSource = nil
        }
        subtitles = rows
    }

    /// The opening is on the full timeline, including removed footage. A layer
    /// spanning the edit resumes from the next source sample after the new scene.
    mutating func makeRoomForScene(at point: CMTime, duration: CMTime, captions: [ResolvedSubtitle]) {
        guard duration.isNumeric, duration > .zero else { return }
        if let layers = overlays {
            var result = [OverlayClip]()
            for var item in layers {
                if item.timelineEnd <= point { result.append(item); continue }
                if item.timelineStart.cmTime < point {
                    var left = item
                    left.end = RationalTime(item.start.cmTime + (point - item.timelineStart.cmTime))
                    result.append(left)
                    item.id = UUID()
                    item.start = left.end
                    item.timelineStart = RationalTime(point)
                }
                item.timelineStart = RationalTime(item.timelineStart.cmTime + duration)
                result.append(item)
            }
            overlays = result
        }
        if let sounds = audioClips {
            var result = [AudioClip]()
            for var item in sounds {
                if item.timelineEnd <= point { result.append(item); continue }
                if item.timelineStart.cmTime < point {
                    var left = item
                    left.end = RationalTime(item.start.cmTime + (point - item.timelineStart.cmTime))
                    left.fadeOut = 0
                    result.append(left)
                    item.id = UUID()
                    item.start = left.end
                    item.fadeIn = 0
                    item.timelineStart = RationalTime(point)
                }
                item.timelineStart = RationalTime(item.timelineStart.cmTime + duration)
                result.append(item)
            }
            audioClips = result
        }
        if let rows = subtitles {
            let byID = Dictionary(captions.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
            var result = [SubtitleSegment]()
            for var row in rows {
                guard let cue = byID[row.id], cue.end > point else { result.append(row); continue }
                if cue.start < point {
                    var left = row
                    left.end = RationalTime(row.start.cmTime + (point - cue.start))
                    result.append(left)
                    row.id = UUID()
                    if row.anchorClipID != nil, let anchor = footage(atTimeline: point + duration) {
                        row.anchorClipID = anchor.clipID
                        row.anchorSource = RationalTime(anchor.source)
                    } else {
                        row.anchorClipID = nil
                        row.anchorSource = nil
                    }
                }
                // Existing source anchors already move with their footage. Keep
                // their fallback timestamps in sync without moving them twice.
                row.start = RationalTime(max(point, cue.start) + duration)
                row.end = RationalTime(cue.end + duration)
                result.append(row)
            }
            subtitles = result
        }
    }
}
