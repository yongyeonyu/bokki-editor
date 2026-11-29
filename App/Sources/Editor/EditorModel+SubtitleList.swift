import CoreMedia
import Foundation
import SwiftUI
import BOKKICore

/// The subtitle list (every subtitle as a line of an SRT file, edited one by one) and FINALiER's split, where the words are
/// cut together with the time. Owner, after build 85.
extension EditorModel {
    /// Where the selected subtitle is split: at the playhead when it is inside the subtitle (a tenth of a second from either
    /// end), otherwise in its middle. nil when no subtitle is selected or it is too short to split.
    func subtitleSplitTime() -> CMTime? {
        guard let id = selectedSubtitleID, let s = project.resolvedSubtitles().first(where: { $0.id == id }) else { return nil }
        let start = s.start.seconds, end = s.end.seconds
        guard end - start >= 0.2 else { return nil }
        let t = time.seconds
        let at = (t >= start + 0.1 && t <= end - 0.1) ? t : (start + end) / 2
        return CMTime(seconds: at, preferredTimescale: 600)
    }

    /// Splits the selected subtitle at `t`, cutting its words at character `textAt`; the second half stays selected.
    func splitSelectedSubtitle(at t: CMTime, textAt: Int) {
        guard let id = selectedSubtitleID else { return }
        var halves: (left: UUID, right: UUID)?
        if perform({ p in halves = try p.splitSubtitle(id: id, atTimeline: t, textAt: textAt) }), let halves {
            selectLayer(.subtitle, halves.right)
        }
    }

    /// The time popup: sets one subtitle's start and end; with `push` every later subtitle moves by as much as its end did.
    func setSubtitleTime(id: UUID, start: Double, end: Double, push: Bool) {
        var got: (start: Double, end: Double)?
        if perform(rebuild: false, { p in got = try p.setSubtitleTime(id: id, start: start, end: end, pushFollowing: push) }), let got {
            if abs(got.start - start) > 0.01 || abs(got.end - end) > 0.01 {
                flash(tr("Kept clear of the subtitles next to it", "옆 자막과 겹치지 않게 맞췄습니다"))
            }
        }
    }

    /// Splits a subtitle where the typing cursor is: the words at the cursor, the time at the same fraction of the subtitle.
    func splitSubtitleAtCursor(id: UUID, textAt: Int) {
        guard let at = project.subtitleSplitTime(id: id, textAt: textAt) else {
            flash(tr("Too short to split", "너무 짧아 나눌 수 없습니다"), error: true); return
        }
        var halves: (left: UUID, right: UUID)?
        if perform(rebuild: false, { p in halves = try p.splitSubtitle(id: id, atTimeline: at, textAt: textAt) }), let halves {
            selectLayer(.subtitle, halves.right)
        }
    }

    /// A line of the list was tapped: select that subtitle and put the playhead on its start.
    func selectSubtitleFromList(_ id: UUID) {
        guard let s = project.resolvedSubtitles().first(where: { $0.id == id }) else { return }
        if isPlaying { pause() }
        selectLayer(.subtitle, id)
        time = s.start
        seekFull(s.start)
    }

    /// The words of one line, typed in the list (part of the list's one undo step; see `beginSheetEdit`).
    func setSubtitleText(id: UUID, text: String) {
        liveEdit(rebuild: false) { p in try p.setSubtitleText(id: id, text: text) }
    }

    func removeSubtitleFromList(_ id: UUID) {
        liveEdit(rebuild: false) { p in try p.removeSubtitle(id: id) }
        if selectedSubtitleID == id { selectedSubtitleID = nil }
    }

    /// The subtitle being played or under the playhead (the list keeps it in view).
    var subtitleUnderPlayhead: UUID? {
        let t = time.seconds
        return project.resolvedSubtitles().first { $0.start.seconds <= t + 0.0005 && t < $0.end.seconds }?.id
    }
}

/// The character the typing cursor is before, from a text field's selection (nil when nothing is selected or it is stale).
func cursorIndex(_ selection: TextSelection?, in text: String) -> Int? {
    guard let selection, case .selection(let range) = selection.indices else { return nil }
    // a selection the field made for other words (an empty field opened over a new subtitle reports one past its end)
    // traps in `utf16Offset`: it is stale, not a cursor in this text (2026-11-29)
    guard range.lowerBound <= text.endIndex, range.lowerBound >= text.startIndex else { return nil }
    let offset = range.lowerBound.utf16Offset(in: text)
    // whole characters only: a cursor inside an emoji counts as before it
    var count = 0, units = 0
    for character in text {
        let n = character.utf16.count
        if units + n > offset { break }
        units += n; count += 1
    }
    return count
}
