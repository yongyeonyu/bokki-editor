import BOKKICore
import CoreMedia
import SwiftUI

/// What the editor shows over itself: one sheet at a time, one file picker at a time. A feature adds a case here and a
/// row in `EditorToolbox`; `EditorView` draws whatever is asked for and holds no flag per feature.
enum EditorSheet: Identifiable {
    case speechStudio, stickers, removedScenes, cameraInfo, placeCard, addClips, addClipsAtEnd, addOverlay, addVideoSound
    case reviewDeleted(Cut)
    case dissolve(EditorModel.DissolveSpot)
    case subtitle(SubtitleSheet.Part)
    case subtitleList
    case subtitleTime(SubtitleTimeRequest)
    case subtitleSplit(SubtitleSplitRequest)
    case audio, overlay, gap, timelapse, adjust, help
    case look, soundEffects

    var id: String {
        switch self {
        case .speechStudio: "speechStudio"
        case .stickers: "stickers"
        case .removedScenes: "removedScenes"
        case .reviewDeleted(let cut): "review-\(cut.id)"
        case .cameraInfo: "cameraInfo"
        case .placeCard: "placeCard"
        case .addClips: "addClips"
        case .addClipsAtEnd: "addClipsAtEnd"
        case .addOverlay: "addOverlay"
        case .addVideoSound: "addVideoSound"
        case .dissolve(let spot): "dissolve-\(spot.id)"
        case .subtitle: "subtitle"       // text and style are one sheet that changes height
        case .subtitleList: "subtitleList"
        case .subtitleTime(let r): "subtitleTime-\(r.id)"
        case .subtitleSplit(let r): "subtitleSplit-\(r.id)"
        case .audio: "audio"
        case .overlay: "overlay"
        case .gap: "gap"
        case .timelapse: "timelapse"
        case .adjust: "adjust"
        case .help: "help"
        case .look: "look"
        case .soundEffects: "soundEffects"
        }
    }

    /// The sheet edits the selected piece as one undo step (`beginSheetEdit` … `endSheetEdit`).
    var isPropertyEdit: Bool {
        switch self { case .subtitle, .subtitleList, .audio, .overlay, .adjust, .look: true; default: false }
    }
    /// Closing it lets go of the selected piece, and the main tool row is back.
    var leavesSelection: Bool {
        switch self { case .subtitle, .audio, .overlay, .adjust, .timelapse, .look: true; default: false }
    }
}

/// A file asked for from the Files app.
enum EditorFilePick: Identifiable {
    case image, srt, music, soundEffect
    var id: Self { self }
}

struct SubtitleSplitRequest: Identifiable { let id = UUID(); let text: String; let at: Double; let start: Double; let end: Double }

/// The editor screen's own state (not the project's): which sheet, picker and submenu is open.
@MainActor @Observable
final class EditorUI {
    var sheet: EditorSheet? {
        didSet { if let old = oldValue, old.id != sheet?.id { closing.append(old) } }
    }
    /// Sheets that were closed and whose closing work (`EditorView.sheetClosed`) has not run yet: it runs once the sheet
    /// has left the screen, so its content does not go blank while it slides away.
    @ObservationIgnored var closing: [EditorSheet] = []
    var filePick: EditorFilePick?
    var showImagePicker = false
    var chooseScenes = false
    var showAudioMenu = false
    /// The media submenu of the main row (videos, photo, image file, empty space), VLLO-style.
    var mediaMenu = false

    init(sheet: EditorSheet? = nil) { self.sheet = sheet }
}

/// One button of the bottom tool row.
struct EditorTool: Identifiable {
    var id: String
    var symbol: String
    var title: String
    var disabled = false
    /// Said in a toast when the tool is tapped while it is off (`EditorGuide.Why`).
    var why: String?
    /// The spoken name when it differs from the title.
    var label: String?
    /// The accessibility identifier, where a UI test looks the tool up by one.
    var accessibilityID: String?
    var action: @MainActor () -> Void
}

/// Which row of tools the editor shows: the row of what is selected, the media submenu, or the main row.
enum EditorToolContext { case subtitle, audio, overlay, gap, cut, media, main }

/// The tool rows as data. To add a tool: add an `EditorTool` to the row it belongs to here (and an `EditorSheet` case
/// when it opens a sheet). `EditorView.toolbar` draws the row; it does not know the tools.
@MainActor
struct EditorToolbox {
    let model: EditorModel
    let ui: EditorUI

    /// True while a selected piece's row is shown instead of the main one.
    var hasSelection: Bool { model.selectedCutID != nil || model.selectedGapCutID != nil || model.selectedLayer != nil }

    var context: EditorToolContext {
        if hasSelection {
            if model.selectedSubtitleID != nil { return .subtitle }
            if model.selectedAudioID != nil { return .audio }
            if model.selectedOverlayID != nil { return .overlay }
            if model.selectedGapCutID != nil { return .gap }
            return .cut
        }
        return ui.mediaMenu ? .media : .main
    }

    /// Every way into an add flow goes through here — a tab that opens a menu, a + that opens a picker, a sheet — so the
    /// order is the same everywhere: the selected piece is let go **first**, then the screen appears. One wrapper instead
    /// of a `clearSelection()` per call site, because a missing call is invisible until someone sees another segment's
    /// tool row behind a picker. (The empty stretch's + is the one flow that starts in the model: `insertEmptySegment`
    /// clears there, in the same turn as the tap, before it asks for the picker.)
    func addFlow(_ present: () -> Void) {
        model.clearSelection()
        present()
    }

    /// The boundary after the selected cut, when a dissolve can sit there.
    var targetDissolveSpot: EditorModel.DissolveSpot? {
        guard let id = model.targetCut?.id else { return nil }
        return model.dissolveSpots.first { $0.cutID == id }
    }

    /// Why the clip tools that need a kept piece (speed, crop) are off.
    private var offReason: String {
        model.targetCut?.isDeleted == true ? EditorGuide.Why.deletedPiece : EditorGuide.Why.noCutHere
    }

    func openSubtitleTime() {
        guard let id = model.selectedSubtitleID, let line = model.project.resolvedSubtitles().first(where: { $0.id == id }) else { return }
        if model.isPlaying { model.pause() }
        ui.sheet = .subtitleTime(SubtitleTimeRequest(id: id, start: line.start.seconds, end: line.end.seconds))
    }

    /// FINALiER's split for the selected subtitle: the popup proposes where its words are cut.
    func openSubtitleSplit() {
        guard let at = model.subtitleSplitTime(), let id = model.selectedSubtitleID,
              let line = model.project.resolvedSubtitles().first(where: { $0.id == id }) else { return }
        ui.sheet = .subtitleSplit(SubtitleSplitRequest(text: line.segment.text, at: at.seconds, start: line.start.seconds, end: line.end.seconds))
    }

    var tools: [EditorTool] { tools(for: context) }

    func tools(for context: EditorToolContext) -> [EditorTool] {
        let model = model, ui = ui
        let empty = model.project.cuts.isEmpty
        let target = model.targetCut
        let targetDeleted = target?.isDeleted == true
        let deleteOrRestore = EditorTool(id: "delete", symbol: targetDeleted ? "arrow.uturn.backward.circle" : "trash",
                                         title: targetDeleted ? tr("Restore", "복원") : tr("Delete", "삭제"), disabled: target == nil,
                                         why: EditorGuide.Why.noCutHere) { model.toggleDeleteOfTarget() }
        let review = EditorTool(id: "review", symbol: "play.rectangle", title: tr("Review", "보고 복원"),
                                accessibilityID: "reviewTarget") {
            guard let cut = model.targetCut, cut.isDeleted else { return }
            model.pause()
            ui.sheet = .reviewDeleted(cut)
        }
        switch context {
        case .subtitle:
            // a selected subtitle, sound or overlay gets a row of its own kind: edit it, split it at the playhead,
            // add another of the same kind (for subtitles also from an SRT file), delete it
            return [
                EditorTool(id: "subtitleText", symbol: "character.cursor.ibeam", title: tr("Text", "텍스트"), label: tr("Subtitle", "자막")) { ui.sheet = .subtitle(.text) },
                EditorTool(id: "subtitleStyle", symbol: "paintbrush", title: tr("Style", "스타일"), label: tr("Subtitle style", "자막 스타일"), accessibilityID: "subtitleStyleTool") { ui.sheet = .subtitle(.style) },
                EditorTool(id: "subtitleTime", symbol: "clock", title: tr("Time", "시간"), label: tr("Subtitle time", "자막 시간"), accessibilityID: "subtitleTimeTool") { openSubtitleTime() },
                EditorTool(id: "subtitleSplit", symbol: "scissors", title: tr("Split", "분할"), disabled: model.subtitleSplitTime() == nil, why: EditorGuide.Why.subtitleTooShort) { openSubtitleSplit() },
                EditorTool(id: "subtitleList", symbol: "list.bullet.rectangle", title: tr("List", "목록"), label: tr("Subtitle list", "자막 목록"), accessibilityID: "subtitleListTool") { ui.sheet = .subtitleList },
                EditorTool(id: "subtitleNew", symbol: "plus.bubble", title: tr("New", "새 자막"), label: tr("New subtitle", "새 자막"), accessibilityID: "newSubtitleTool") { addFlow { _ = model.addSubtitle() } },
                EditorTool(id: "subtitleFile", symbol: "captions.bubble", title: tr("Subtitle file", "자막 파일"), label: tr("Import SRT subtitles", "SRT 자막 불러오기"), accessibilityID: "importSRTTool") { addFlow { ui.filePick = .srt } },
                EditorTool(id: "subtitleDelete", symbol: "trash", title: tr("Delete", "삭제")) { model.removeSelectedSubtitle() },
            ]
        case .audio:
            return [
                EditorTool(id: "audioLook", symbol: "slider.horizontal.3", title: tr("Volume·Fade", "볼륨·페이드"), label: tr("Sound", "소리")) { ui.sheet = .audio },
                EditorTool(id: "audioSplit", symbol: "scissors", title: tr("Split", "분할")) { model.split() },
                EditorTool(id: "audioAdd", symbol: "music.note", title: tr("Add music", "음악 추가"), accessibilityID: "addMusicTool") { addFlow { ui.showAudioMenu = true } },
                EditorTool(id: "audioAddEffect", symbol: "sparkles", title: tr("Effects", "효과음"), label: tr("Sound effects", "효과음")) { addFlow { ui.sheet = .soundEffects } },
                EditorTool(id: "audioDelete", symbol: "trash", title: tr("Delete", "삭제")) { model.removeSelectedAudio() },
            ]
        case .overlay:
            return [
                EditorTool(id: "overlayLook", symbol: "slider.horizontal.3", title: tr("Overlay", "오버레이")) { ui.sheet = .overlay },
                EditorTool(id: "overlaySplit", symbol: "scissors", title: tr("Split", "분할")) { model.split() },
                EditorTool(id: "overlayDelete", symbol: "trash", title: tr("Delete", "삭제")) { model.removeSelectedOverlay() },
            ]
        case .gap:
            return [EditorTool(id: "gapDelete", symbol: "trash", title: tr("Delete", "삭제")) { model.removeSelectedGap() }]
        case .cut:
            // the most used first; the rare ones (join, to overlay, detach sound) are further along the row and only
            // show when they can do something
            if targetDeleted {
                return [review, deleteOrRestore,
                        EditorTool(id: "split", symbol: "scissors", title: tr("Split", "분할")) { model.split() }]
            }
            let spot = targetDissolveSpot
            var row = [
                EditorTool(id: "split", symbol: "scissors", title: tr("Split", "분할")) { model.split() },
                // right after Split: split, then delete is the whole job, and the hint for a picked cut says "Tap Delete"
                deleteOrRestore,
                // Speed, volume and mute live in their own sheet (labelled Clip for the tests and VoiceOver)
                EditorTool(id: "adjust", symbol: "gauge.with.needle", title: tr("Speed/Volume", "속도·볼륨"),
                           disabled: target == nil || targetDeleted || target?.timelapse != nil,
                           why: target?.timelapse != nil ? tr("A timelapse has its own speed: change it in Timelapse.", "타임랩스 컷의 속도는 타임랩스에서 바꿉니다.") : offReason,
                           label: tr("Clip", "클립")) { ui.sheet = .adjust },
                // Filter before Timelapse: it is used more, and the first four tools are the ones seen without scrolling
                EditorTool(id: "look", symbol: "camera.filters", title: tr("Filter", "필터"), disabled: target == nil || targetDeleted,
                           why: offReason, accessibilityID: "lookTool") { ui.sheet = .look },
                EditorTool(id: "timelapse", symbol: "timelapse", title: tr("Timelapse", "타임랩스"), disabled: target == nil || targetDeleted,
                           why: offReason, accessibilityID: "timelapseTool") { ui.sheet = .timelapse },
                // the dissolve into the next cut: the same sheet the bow tie above the strip opens
                EditorTool(id: "transition", symbol: "square.righthalf.filled", title: tr("Transition", "전환"), disabled: spot == nil,
                           why: targetDeleted ? EditorGuide.Why.deletedPiece : EditorGuide.Why.noNextPiece) { if let spot { ui.sheet = .dissolve(spot) } },
                // crop, turn, mirror, fit/fill on the preview itself (two fingers there turn and zoom the picture)
                EditorTool(id: "crop", symbol: "crop.rotate", title: tr("Crop", "자르기"), disabled: target == nil || targetDeleted, why: offReason, accessibilityID: "cropTool") { model.beginCrop() },
                // a copy right after the cut (repeat a moment, or try another speed or filter on the copy)
                EditorTool(id: "duplicate", symbol: "plus.square.on.square", title: tr("Duplicate", "복제"), disabled: !model.canDuplicateTarget,
                           why: target == nil ? EditorGuide.Why.noCutHere : targetDeleted ? EditorGuide.Why.deletedPiece
                               : tr("A speed curve or a timelapse can't be duplicated. Split it first, or remove the curve.", "속도 곡선이나 타임랩스 컷은 복제할 수 없습니다. 먼저 나누거나 곡선을 지워 주세요."),
                           accessibilityID: "duplicateTool") { model.duplicateTargetCut() },
                EditorTool(id: "join", symbol: "arrow.triangle.merge", title: tr("Join", "합치기"), disabled: !model.canJoinAtPlayhead, why: EditorGuide.Why.notOnASplit) { model.joinAtPlayhead() },
            ]
            if let target, target.timelapse == nil, target.speedGroup == nil {
                let canTrim = model.canRemoveSide
                let why = tr("Move the white line inside this scene.", "흰 선을 이 장면 안쪽으로 옮겨 주세요.")
                row.append(EditorTool(id: "removeLeft", symbol: "rectangle.lefthalf.inset.filled",
                                      title: tr("Trim left", "왼쪽 지우기"), disabled: !canTrim, why: why,
                                      label: tr("Remove this scene before the playhead", "이 장면에서 흰 선 앞부분 지우기"),
                                      accessibilityID: "removeLeft") { model.removeSide(before: true) })
                row.append(EditorTool(id: "removeRight", symbol: "rectangle.righthalf.inset.filled",
                                      title: tr("Trim right", "오른쪽 지우기"), disabled: !canTrim, why: why,
                                      label: tr("Remove this scene after the playhead", "이 장면에서 흰 선 뒷부분 지우기"),
                                      accessibilityID: "removeRight") { model.removeSide(before: false) })
                row.append(EditorTool(id: "mute", symbol: target.isMuted ? "speaker.wave.2" : "speaker.slash",
                                      title: target.isMuted ? tr("Unmute", "음소거 해제") : tr("Mute", "음소거"),
                                      accessibilityID: "toggleClipMute") {
                    guard model.targetCut == target else { return }
                    model.perform { _ = try $0.setMuted(!target.isMuted, cutID: target.id) }
                })
            }
            if model.selectedCutID != nil && model.project.cuts.filter({ !$0.isDeleted }).count >= 2 {
                row.append(EditorTool(id: "toOverlay", symbol: "arrow.up.square", title: tr("To overlay", "오버레이로")) { model.moveTargetCutToOverlay() })
            }
            if model.selectedCutID != nil && target?.isMuted != true {
                row.append(EditorTool(id: "detachSound", symbol: "speaker.wave.2.circle", title: tr("Detach sound", "소리 분리")) { model.detachTargetCutSound() })
            }
            return row
        case .media:
            // VLLO's media tab: everything that goes onto the picture track
            return [
                EditorTool(id: "mixed", symbol: "photo.on.rectangle.angled", title: tr("Scenes", "영상·사진")) { ui.mediaMenu = false; addFlow { ui.chooseScenes = true } },
                EditorTool(id: "placeCard", symbol: "map", title: tr("Map", "지도"), disabled: empty, accessibilityID: "insertPlaceCard") {
                    ui.mediaMenu = false
                    addFlow { model.pause(); ui.sheet = .placeCard }
                },
                EditorTool(id: "freeze", symbol: "pause.rectangle", title: tr("Freeze 3s", "3초 멈춤"), disabled: empty,
                           label: tr("Freeze this frame for 3 seconds", "현재 화면을 3초간 멈추기"), accessibilityID: "insertFreeze") {
                    ui.mediaMenu = false
                    addFlow { model.freezeFrame() }
                },
                EditorTool(id: "mediaVideos", symbol: "video.badge.plus", title: tr("Videos", "영상"), label: tr("Add videos", "영상 추가"), accessibilityID: "mediaAddVideos") { ui.mediaMenu = false; addFlow { ui.sheet = .addClips } },
                EditorTool(id: "mediaPhoto", symbol: "photo", title: tr("Photo overlay", "사진 겹치기"), disabled: empty) { ui.mediaMenu = false; addFlow { ui.showImagePicker = true } },
                EditorTool(id: "mediaImageFile", symbol: "doc.richtext", title: tr("Image file", "이미지 파일"), disabled: empty, label: tr("Add picture from Files", "파일 앱 이미지 추가")) { ui.mediaMenu = false; addFlow { ui.filePick = .image } },
                EditorTool(id: "mediaEmpty", symbol: "rectangle.dashed", title: tr("Empty", "빈 구간"), disabled: empty, label: tr("Add empty space", "빈 구간 추가")) { ui.mediaMenu = false; addFlow { ui.sheet = .gap } },
            ]
        case .main:
            // VLLO's order, cut editing first: split and delete act on the cut under the playhead (a deleted cut
            // stays in place, hatched, and comes back with Restore), then media, music, subtitles and overlay
            var row = [
                EditorTool(id: "split", symbol: "scissors", title: tr("Split", "분할"), disabled: empty) { model.split() },
                deleteOrRestore,
                EditorTool(id: "media", symbol: "photo.on.rectangle", title: tr("Add", "추가"), accessibilityID: "mediaTool") { model.clearSelection(); ui.mediaMenu = true },
                EditorTool(id: "speech", symbol: "waveform.badge.mic", title: tr("Voice & AI", "음성·AI"), accessibilityID: "speechStudio") { addFlow { model.pause(); ui.sheet = .speechStudio } },
                EditorTool(id: "stickers", symbol: "face.smiling", title: tr("Stickers", "꾸미기"), disabled: empty,
                           accessibilityID: "stickersTool") { addFlow { model.pause(); ui.sheet = .stickers } },
                EditorTool(id: "music", symbol: "music.note", title: tr("Music", "음악"), disabled: empty) { addFlow { ui.showAudioMenu = true } },
                EditorTool(id: "soundEffects", symbol: "sparkles", title: tr("Effects", "효과음"), disabled: empty, label: tr("Sound effects", "효과음"),
                           accessibilityID: "soundEffectsTool") { addFlow { ui.sheet = .soundEffects } },
                // Text goes in at the playhead and takes the selection (EditorModel.insertSubtitle); the old piece is let go first.
                EditorTool(id: "text", symbol: "textformat", title: tr("Text", "자막"), disabled: empty, label: tr("Text", "자막 추가")) { addFlow { _ = model.addSubtitle() } },
                EditorTool(id: "subtitleFile", symbol: "captions.bubble", title: tr("Subtitle file", "자막 파일"), disabled: empty, label: tr("Import subtitles", "자막 가져오기")) { addFlow { ui.filePick = .srt } },
            ]
            if targetDeleted { row.insert(review, at: 0) }
            if !model.project.subtitleList.isEmpty {
                row.append(EditorTool(id: "subtitleListMain", symbol: "list.bullet.rectangle", title: tr("Subtitles", "자막 목록"), label: tr("Subtitle list", "자막 목록"), accessibilityID: "subtitleListMainTool") { ui.sheet = .subtitleList })
            }
            row.append(EditorTool(id: "overlayAdd", symbol: "rectangle.on.rectangle", title: tr("Overlay", "오버레이"), disabled: empty, accessibilityID: "addOverlayTool") {
                addFlow { model.pendingEmptySeconds = nil; model.pendingEmptyStart = nil; ui.sheet = .addOverlay }
            })
            return row
        }
    }
}


/// Show the same actions as the contextual rows, grouped by what the editor wants to do.
struct EditorToolDirectory: View {
    let toolbox: EditorToolbox
    let choose: (EditorTool) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""
    @State private var category: String?

    private struct Grouping: Identifiable {
        let id: String
        let items: [EditorTool]
        init(_ title: String, _ tools: [EditorTool]) { id = title; items = tools }
    }

    private var groups: [Grouping] {
        let main = toolbox.tools(for: .main)
        let sound = ["speech", "music", "soundEffects"]
        let captions = ["text", "subtitleFile", "subtitleListMain", "stickers", "overlayAdd"]
        var result: [Grouping] = []
        switch toolbox.context {
        case .audio, .subtitle, .overlay, .gap:
            result.append(Grouping(tr("Edit selection", "선택한 항목 편집"), toolbox.tools))
        default:
            if toolbox.model.targetCut != nil {
                let scene = toolbox.tools(for: .cut)
                let primary = ["review", "split", "removeLeft", "removeRight", "delete", "mute"]
                result.append(Grouping(tr("Edit this scene", "현재 장면 편집"), primary.compactMap { id in
                    scene.first { $0.id == id }
                }))
                result.append(Grouping(tr("More clip tools", "효과·속도·기타"), scene.filter { !primary.contains($0.id) }))
            }
        }
        if toolbox.model.project.cuts.contains(where: \.isDeleted) {
            result.append(Grouping(tr("Recovery", "복원"), [
                EditorTool(id: "removed", symbol: "clock.arrow.circlepath", title: tr("Removed scenes", "지운 장면")) {
                    toolbox.ui.sheet = .removedScenes
                }
            ]))
        }
        result.append(Grouping(tr("Add video or photo", "영상·사진 추가"), toolbox.tools(for: .media)))
        result.append(Grouping(tr("Text and decoration", "자막·꾸미기"), main.filter { captions.contains($0.id) }))
        result.append(Grouping(tr("Voice, music and effects", "음성·음악·효과음"), main.filter { sound.contains($0.id) }))
        return result.compactMap { group in
            let tools = group.items.filter {
                query.isEmpty || [group.id, $0.title, $0.label ?? "", $0.id].contains { $0.localizedCaseInsensitiveContains(query) }
            }
            return tools.isEmpty ? nil : Grouping(group.id, tools)
        }
    }

    var body: some View {
        let sections = groups
        let results = sections.filter { category == nil || !query.isEmpty || category == $0.id }
        NavigationStack {
            List {
                ForEach(results) { group in
                    Section(group.id) {
                        ForEach(group.items) { item in
                            Button {
                                choose(item)
                                dismiss()
                            } label: {
                                Label {
                                    VStack(alignment: .leading, spacing: 3) {
                                        Text(item.title).foregroundStyle(item.disabled ? Color.secondary : .primary)
                                        if item.disabled, let why = item.why {
                                            Text(why).font(.footnote).foregroundStyle(.secondary)
                                        } else if item.id == "removeLeft" || item.id == "removeRight", let detail = item.label {
                                            Text(detail).font(.footnote).foregroundStyle(.secondary)
                                        }
                                    }
                                } icon: {
                                    Image(systemName: item.symbol)
                                        .foregroundStyle(item.disabled ? Color.secondary : Color.accentColor)
                                }
                                .frame(maxWidth: .infinity, minHeight: 36, alignment: .leading)
                                .contentShape(Rectangle())
                            }.buttonStyle(.plain).disabled(item.disabled)
                                .accessibilityIdentifier("directory-" + item.id)
                        }
                    }
                }
            }
            .safeAreaInset(edge: .top) {
                if query.isEmpty {
                    ScrollView(.horizontal) {
                        HStack(spacing: 8) {
                            categoryButton(tr("All", "전체"), id: nil)
                            ForEach(sections) { group in categoryButton(group.id, id: group.id) }
                        }.padding(.horizontal)
                    }.scrollIndicators(.hidden).background(.bar)
                }
            }
            .onChange(of: query) { category = nil }
            .overlay { if results.isEmpty { ContentUnavailableView.search(text: query) } }
            .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always),
                        prompt: tr("Try Text, Music or Crop", "자막, 음악, 자르기 등 검색"))
            .navigationTitle(tr("Editing tools", "편집 도구"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { Button(tr("Close", "닫기")) { dismiss() } }
        }.preferredColorScheme(.dark)
    }

    private func categoryButton(_ title: String, id: String?) -> some View {
        Button { category = id } label: {
            Text(title).font(.subheadline.weight(.medium)).lineLimit(1)
                .padding(.horizontal, 12).padding(.vertical, 7)
                .background(category == id ? Color.accentColor : .secondary.opacity(0.15), in: Capsule())
                .frame(minHeight: 44).contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityAddTraits(category == id ? .isSelected : [])
    }
}
