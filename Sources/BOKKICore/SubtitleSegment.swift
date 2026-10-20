import Foundation

/// One subtitle of an edit. Times are on the OUTPUT timeline (the kept cuts one after another, dissolves taken out), the
/// same timeline FINALiER's subtitles use, so a project can go to FINALiER and back without losing them. Editing cuts does not
/// move subtitles by itself yet. There is no automatic captioning; segments are typed or imported.
public struct SubtitleSegment: Codable, Hashable, Identifiable, Sendable {
    public var id: UUID
    public var start: RationalTime
    public var end: RationalTime
    public var text: String
    public var speaker: String?
    /// FINALiER's "gap" marker: a stretch with no subtitle, kept so the structure survives a round trip.
    public var isGap: Bool

    public init(id: UUID = UUID(), start: RationalTime, end: RationalTime, text: String, speaker: String? = nil, isGap: Bool = false) {
        self.id = id; self.start = start; self.end = end; self.text = text; self.speaker = speaker; self.isGap = isGap
    }

    public var duration: Double { max(end.seconds - start.seconds, 0) }
}
