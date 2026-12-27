import BOKKICore
import Foundation

/// What the editor says to someone who has never edited a video (docs/UX-MODEL.md, "안내 체계"): one sentence for the
/// state the edit is in — the hint bar above the tools — and the reason a tool is off, said when it is tapped.
/// A sentence names only what is on screen right now (the white line, the hatched piece, a tool's own label).
@MainActor
enum EditorGuide {
    struct Hint: Equatable {
        /// Names the state, for the tests and so the bar animates only when the state changes.
        var id: String
        var symbol: String
        var text: String
    }

    /// The first state that matches, from the most specific (a mode, a selected piece) to the stage of the whole edit.
    static func hint(for model: EditorModel, mediaMenu: Bool) -> Hint {
        if model.pictureCropMode {
            return Hint(id: "crop", symbol: "crop",
                        text: tr("Drag the corners of the frame to choose what stays.", "틀의 모서리를 끌어 남길 부분을 정하세요."))
        }
        if model.selectedSubtitleID != nil {
            return Hint(id: "subtitle", symbol: "textformat",
                        text: tr("Drag it on the preview to move it; drag its ends to set when it shows.",
                                 "미리보기에서 끌어 옮기고, 양 끝을 끌어 나오는 시간을 맞춥니다."))
        }
        if model.selectedAudioID != nil {
            return Hint(id: "audio", symbol: "music.note",
                        text: tr("Drag its ends to set the length; Volume·Fade sets how loud it is.",
                                 "양 끝을 끌어 길이를 맞추고, 볼륨·페이드로 크기를 조절합니다."))
        }
        if model.selectedOverlayID != nil {
            return Hint(id: "overlay", symbol: "rectangle.on.rectangle",
                        text: tr("Drag it on the preview to move it; pinch to resize.",
                                 "미리보기에서 끌어 옮기고 두 손가락으로 크기를 바꿉니다."))
        }
        if let empty = model.selectedEmpty {
            // the first tap only picks the stretch; say that the next one adds (test.md 2-9 (f))
            let what: String = switch empty.kind {
            case .subtitle: tr("a subtitle", "자막을")
            case .overlay: tr("an overlay", "오버레이를")
            case .audio: tr("a sound", "소리를")
            }
            return Hint(id: "empty-\(empty.kind)", symbol: "plus.circle",
                        text: tr("Tap the yellow box again to add \(what) there.", "노란 칸을 한 번 더 누르면 거기에 \(what) 넣습니다."))
        }
        if model.selectedGapCutID != nil {
            return Hint(id: "gap", symbol: "rectangle.dashed",
                        text: tr("An empty stretch plays as black. Delete removes it.", "빈 구간은 검은 화면으로 나옵니다. 삭제로 없앱니다."))
        }
        let deleted = Hint(id: "deleted", symbol: "arrow.uturn.backward.circle",
                           text: tr("Hatched means deleted. Tap Review to restore just a part.", "빗금은 지운 부분이에요. 보고 복원에서 필요한 만큼 살리세요."))
        if model.selectedCutID != nil {
            if model.targetCut?.isDeleted == true { return deleted }
            return Hint(id: "cut", symbol: "hand.draw",
                        text: tr("Don't need this piece? Tap Delete. Drag a yellow end to shorten it.",
                                 "필요 없는 조각이면 삭제를 누르세요. 노란 끝을 끌면 짧아집니다."))
        }
        if mediaMenu {
            return Hint(id: "media", symbol: "photo.on.rectangle",
                        text: tr("Add more videos or photos, or an empty stretch.", "영상·사진을 더 넣거나 빈 구간을 넣습니다."))
        }
        if model.cutAtPlayhead?.isDeleted == true { return deleted }
        // nothing selected: where the edit stands
        let cuts = model.project.cuts
        if cuts.contains(where: \.isDeleted) {
            return Hint(id: "save", symbol: "square.and.arrow.down",
                        text: tr("Done? Export at the top right saves it to your library.", "다 됐으면 오른쪽 위 내보내기로 앨범에 저장합니다."))
        }
        if cuts.count > model.project.clips.count {
            return Hint(id: "delete", symbol: "trash",
                        text: tr("Tap the piece you don't need, then Delete. It stays, hatched.", "필요 없는 조각을 누르고 삭제하세요. 빗금으로 남습니다."))
        }
        return Hint(id: "split", symbol: "scissors",
                    text: tr("Slide the timeline to put the white line where to cut, then Split.",
                             "타임라인을 밀어 흰 선을 자를 곳에 놓고 분할을 누르세요."))
    }

    /// Why a tool is off. Said in a toast when the dimmed tool is tapped, so no tap ends in silence.
    enum Why {
        static var noCutHere: String { tr("Put the white line on a video first.", "흰 선을 영상 위에 먼저 놓으세요.") }
        static var deletedPiece: String { tr("This piece is deleted. Restore it first.", "지운 조각입니다. 먼저 복원을 누르세요.") }
        static var noNextPiece: String {
            tr("A transition goes where two pieces meet. Choose a piece with another one after it.",
               "전환은 두 조각이 만나는 곳에 넣습니다. 뒤에 조각이 이어지는 조각을 고르세요.")
        }
        static var notOnASplit: String {
            tr("Put the white line where one video was split to join it again.", "흰 선을 영상을 나눈 자리에 놓으면 다시 합칠 수 있습니다.")
        }
        static var subtitleTooShort: String { tr("This subtitle is too short to split.", "자막이 너무 짧아 나눌 수 없습니다.") }
        static var nothingToUndo: String { tr("Nothing to undo yet.", "되돌릴 편집이 아직 없습니다.") }
        static var nothingToRedo: String { tr("Nothing to redo.", "다시 실행할 편집이 없습니다.") }
    }
}
