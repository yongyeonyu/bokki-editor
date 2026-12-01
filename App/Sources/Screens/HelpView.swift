import BOKKICore
import SwiftUI

/// The guide (docs/UX-MODEL.md, "사용법"): the job in four steps, a recipe for each thing a first-time editor wants to do,
/// what the marks on the screen mean, and what every tool does. Opened from the start screen, the More menu, the hint
/// bar and Settings. The wording names things as they look on screen and uses the tools' own labels in quotes.
struct HelpView: View {
    var onClose: (() -> Void)?

    var body: some View {
        NavigationStack {
            HelpContent()
                .navigationTitle(tr("How to use", "사용법"))
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    if let onClose {
                        ToolbarItem(placement: .confirmationAction) {
                            Button(tr("Done", "완료"), action: onClose).fontWeight(.semibold).accessibilityIdentifier("closeHelp")
                        }
                    }
                }
        }
    }
}

/// The guide's list, without a navigation stack of its own (Settings pushes it).
struct HelpContent: View {
    var body: some View {
        List {
            Section {
                ForEach(Array(HelpText.overview.enumerated()), id: \.offset) { index, line in
                    HStack(alignment: .firstTextBaseline, spacing: BKSpacing.md) {
                        Text("\(index + 1)").font(BKFont.micro).foregroundStyle(BKColor.onBrand)
                            .frame(width: 20, height: 20).background(BKColor.brandFill, in: Circle())
                        VStack(alignment: .leading, spacing: BKSpacing.xxs) {
                            Text(line.title).font(BKFont.headline)
                            Text(line.detail).font(BKFont.body).foregroundStyle(BKColor.labelSecondary)
                        }
                    }
                    .accessibilityElement(children: .combine)
                }
            } header: {
                Text(tr("The whole job, in order (step 3 only if you like)", "편집 순서 (3번은 원할 때만)"))
            } footer: {
                BKSectionFooter(text: tr("Your original video is never changed, a deleted part stays (hatched) and can be restored, and every step can be undone.",
                                         "원본 영상은 바뀌지 않고, 지운 부분은 빗금으로 남아 언제든 되살릴 수 있으며, 모든 동작은 되돌릴 수 있습니다."))
            }

            Section(tr("How do I…", "이럴 땐 이렇게")) {
                ForEach(HelpText.recipes) { recipe in
                    DisclosureGroup {
                        VStack(alignment: .leading, spacing: BKSpacing.sm) {
                            ForEach(Array(recipe.steps.enumerated()), id: \.offset) { index, step in
                                HStack(alignment: .firstTextBaseline, spacing: BKSpacing.sm) {
                                    Text("\(index + 1).").font(BKFont.body.monospacedDigit()).foregroundStyle(BKColor.labelSecondary)
                                    Text(step).font(BKFont.body)
                                }
                            }
                            if let note = recipe.note {
                                Text(note).font(BKFont.caption).foregroundStyle(BKColor.labelSecondary).padding(.top, BKSpacing.xxs)
                            }
                        }
                        .padding(.vertical, BKSpacing.xs)
                    } label: {
                        Label(recipe.title, systemImage: recipe.symbol)
                    }
                    .accessibilityIdentifier("helpRecipe-\(recipe.id)")
                }
            }

            Section(tr("What you see on the screen", "화면에 보이는 것")) {
                ForEach(HelpText.marks) { entry($0) }
            }

            Section(tr("The tools at the bottom", "아래 메뉴")) {
                ForEach(HelpText.mainTools) { entry($0) }
            }
            Section(tr("With a piece selected", "조각을 골랐을 때")) {
                ForEach(HelpText.clipTools) { entry($0) }
            }
            Section(tr("At the top", "위쪽 버튼")) {
                ForEach(HelpText.topBar) { entry($0) }
            }
        }
        .accessibilityIdentifier("helpList")
    }

    private func entry(_ item: HelpText.Entry) -> some View {
        HStack(alignment: .top, spacing: BKSpacing.md) {
            Image(systemName: item.symbol).font(.system(size: 17)).foregroundStyle(item.tint ?? BKColor.label)
                .frame(width: 28)
            VStack(alignment: .leading, spacing: BKSpacing.xxs) {
                Text(item.name).font(BKFont.headline)
                Text(item.meaning).font(BKFont.body).foregroundStyle(BKColor.labelSecondary)
            }
        }
        .accessibilityElement(children: .combine)
    }
}

/// The guide's words. Kept apart from the views so a change in a tool's name or behaviour is one place to follow.
@MainActor
enum HelpText {
    struct Line { var title: String; var detail: String }
    struct Recipe: Identifiable { var id: String; var symbol: String; var title: String; var steps: [String]; var note: String? }
    struct Entry: Identifiable { var id: String { name }; var symbol: String; var name: String; var meaning: String; var tint: Color? }

    static var overview: [Line] {
        [
            Line(title: tr("Choose", "고르기"),
                 detail: tr("Pick one or more videos from your library. They are joined in the order you pick them.",
                            "앨범에서 영상을 하나 이상 고릅니다. 고른 순서대로 이어집니다.")),
            Line(title: tr("Delete what you don't need", "필요 없는 부분 지우기"),
                 detail: tr("Split where the unwanted part begins and ends, then delete that piece.",
                            "빼고 싶은 부분의 시작과 끝에서 분할하고, 그 조각을 삭제합니다.")),
            Line(title: tr("Add a subtitle or music (if you like)", "자막·음악 넣기 (원할 때만)"),
                 detail: tr("Subtitle and Music are in the tools at the bottom.", "아래 메뉴의 자막, 음악으로 넣습니다.")),
            Line(title: tr("Save", "저장"),
                 detail: tr("Export at the top right saves a new video to your library.", "오른쪽 위 내보내기를 누르면 새 영상이 앨범에 저장됩니다.")),
        ]
    }

    static var recipes: [Recipe] {
        [
            Recipe(id: "trim", symbol: "arrow.left.and.right.square", title: tr("Cut off the beginning or the end", "앞부분이나 뒷부분 잘라내기"),
                   steps: [
                    tr("Tap the video on the timeline. It gets a yellow frame.", "타임라인에서 영상을 누릅니다. 노란 테두리가 생깁니다."),
                    tr("Drag the front or back end of the yellow frame inwards.", "노란 테두리의 앞쪽 끝이나 뒤쪽 끝을 안쪽으로 끕니다."),
                    tr("What you cut off stays as a hatched piece and is left out of the saved video.", "줄인 만큼은 빗금 조각으로 남고, 저장한 영상에는 들어가지 않습니다."),
                   ]),
            Recipe(id: "middle", symbol: "scissors", title: tr("Remove a part from the middle", "중간의 필요 없는 부분 빼기"),
                   steps: [
                    tr("Slide the timeline until the white line is where the part begins, and tap Split.", "타임라인을 밀어 흰 선을 빼고 싶은 부분의 시작에 놓고 '분할'을 누릅니다."),
                    tr("Put the white line where the part ends and tap Split again.", "흰 선을 그 부분의 끝에 놓고 다시 '분할'을 누릅니다."),
                    tr("Tap the piece in between, then Delete. It turns hatched.", "가운데 조각을 누르고 '삭제'를 누릅니다. 빗금으로 바뀝니다."),
                   ]),
            Recipe(id: "restore", symbol: "arrow.uturn.backward.circle", title: tr("Bring back a deleted part", "지운 부분 되살리기"),
                   steps: [
                    tr("Tap the hatched piece.", "빗금 조각을 누릅니다."),
                    tr("Tap Restore.", "'복원'을 누릅니다."),
                   ],
                   note: tr("Undo also takes back what you just did.", "방금 한 일이라면 '되돌리기'로도 돌아갑니다.")),
            Recipe(id: "videos", symbol: "rectangle.stack.badge.plus", title: tr("Add, reorder or remove videos", "영상 더 넣기, 순서 바꾸기, 빼기"),
                   steps: [
                    tr("Add: tap the + at the end of the timeline, or Media, then Videos.", "더 넣기: 타임라인 끝의 +, 또는 '미디어'에서 '영상'을 누릅니다."),
                    tr("Reorder: drag one of the small numbered pictures under the preview to its new place.", "순서 바꾸기: 미리보기 아래의 번호가 붙은 작은 그림을 끌어 옮깁니다."),
                    tr("Remove: tap the ✕ on that small picture. The video stays in your library.", "빼기: 그 작은 그림의 ✕를 누릅니다. 영상은 앨범에 그대로 있습니다."),
                   ]),
            Recipe(id: "subtitle", symbol: "textformat", title: tr("Add a subtitle", "자막 넣기"),
                   steps: [
                    tr("Put the white line where the words should appear and tap Text.", "흰 선을 글자가 나올 곳에 놓고 '자막'을 누릅니다."),
                    tr("Tap Text to write the words and Style to change how they look.", "'텍스트'로 글을 쓰고 '스타일'로 모양을 바꿉니다."),
                    tr("Drag the subtitle on the preview to move it; drag its ends on the timeline to set when it shows.", "미리보기에서 자막을 끌어 위치를 옮기고, 타임라인에서 양 끝을 끌어 나오는 시간을 맞춥니다."),
                   ],
                   note: tr("When you export, \"Burn into the video\" puts the words into the picture.", "내보낼 때 '영상에 입히기'가 켜져 있으면 글자가 영상에 들어갑니다.")),
            Recipe(id: "music", symbol: "music.note", title: tr("Add music", "음악 넣기"),
                   steps: [
                    tr("Tap Music and choose \"Add music from Files\". The music file has to be in the Files app.", "'음악'을 누르고 '파일 앱에서 음악 추가'를 고릅니다. 음악 파일이 파일 앱에 있어야 합니다."),
                    tr("Tap the music, then Volume·Fade to set how loud it is and how it fades in and out.", "음악을 누르고 '볼륨·페이드'로 크기와 서서히 커지고 작아지는 길이를 맞춥니다."),
                    tr("To turn the video's own sound down, tap the video, then Speed/Volume.", "영상의 원래 소리를 줄이려면 영상을 누르고 '속도·볼륨'에서 볼륨을 내립니다."),
                   ]),
            Recipe(id: "speed", symbol: "gauge.with.needle", title: tr("Make it faster or slower", "빠르게, 느리게"),
                   steps: [
                    tr("Tap the piece, then Speed/Volume.", "조각을 누르고 '속도·볼륨'을 누릅니다."),
                    tr("Pick a speed under Constant, or a shape under Curve.", "'일정'에서 배속을 고르거나 '곡선'에서 모양을 고릅니다."),
                    tr("Tap Done.", "'완료'를 누릅니다."),
                   ]),
            Recipe(id: "transition", symbol: "square.righthalf.filled", title: tr("Put an effect between two scenes", "장면 사이에 전환 효과 넣기"),
                   steps: [
                    tr("Tap the piece before the join, then Transition.", "이어지는 곳의 앞 조각을 누르고 '전환'을 누릅니다."),
                    tr("Choose an effect and a length, and tap Apply.", "효과와 길이를 고르고 '적용'을 누릅니다."),
                   ]),
            Recipe(id: "crop", symbol: "crop.rotate", title: tr("Crop or turn the picture", "화면 자르기, 돌리기"),
                   steps: [
                    tr("Tap the piece, then Crop.", "조각을 누르고 '자르기'를 누릅니다."),
                    tr("Drag the corners of the frame to choose what stays. Turn and Mirror are below it.", "틀의 모서리를 끌어 남길 부분을 정합니다. 아래에 '90° 회전'과 '좌우 반전'이 있습니다."),
                    tr("Tap Done.", "'완료'를 누릅니다."),
                   ],
                   note: tr("With a piece selected, two fingers on the preview also turn and zoom the picture.", "조각을 고른 채 미리보기를 두 손가락으로 돌리거나 벌려도 됩니다.")),
            Recipe(id: "save", symbol: "tv", title: tr("Save it, and watch it on a TV", "저장하고 TV에서 보기"),
                   steps: [
                    tr("Tap Export at the top right.", "오른쪽 위 '내보내기'를 누릅니다."),
                    tr("Choose \"For a TV or another device\".", "'TV·다른 기기용'을 고릅니다."),
                    tr("Tap Export and keep the app open until it says it is saved.", "'내보내기'를 누르고, 저장했다는 말이 나올 때까지 앱을 열어 둡니다."),
                   ],
                   note: tr("The new video is in the Photos app. Your original is untouched.", "새 영상은 사진 앱에 있습니다. 원본은 그대로입니다.")),
        ]
    }

    static var marks: [Entry] {
        [
            Entry(symbol: "poweron", name: tr("The white line", "흰 세로선"),
                  meaning: tr("Where you are in the video. It stays in the middle; slide the timeline to move the video under it.",
                              "지금 보고 있는 자리입니다. 선은 가운데에 있고, 타임라인을 밀면 영상이 그 아래로 지나갑니다.")),
            Entry(symbol: "square", name: tr("The yellow frame", "노란 테두리"),
                  meaning: tr("What you selected. The tools at the bottom change to its tools; the arrow on the left goes back.",
                              "고른 것입니다. 아래 메뉴가 그것의 메뉴로 바뀌고, 왼쪽 화살표로 돌아갑니다."), tint: .yellow),
            Entry(symbol: "square.slash", name: tr("Hatched", "빗금"),
                  meaning: tr("A deleted part. It is left out of the saved video; tap it and Restore to bring it back.",
                              "지운 부분입니다. 저장한 영상에는 들어가지 않고, 누른 뒤 '복원'하면 돌아옵니다.")),
            Entry(symbol: "minus", name: tr("The coloured line under a piece", "조각 아래의 색 줄"),
                  meaning: tr("Green: copied exactly from the original. Blue: only the sound is made again. Orange: that part is made again (after a speed change, a transition, a crop).",
                              "초록: 원본을 그대로 복사합니다. 파랑: 소리만 다시 만듭니다. 주황: 그 부분을 다시 만듭니다(속도, 전환, 자르기를 쓴 곳).")),
            Entry(symbol: "rectangle.stack", name: tr("The small numbered pictures", "번호가 붙은 작은 그림"),
                  meaning: tr("The videos in this edit. Drag one to reorder, ✕ to take it out.", "이 편집에 넣은 영상들입니다. 끌어서 순서를 바꾸고 ✕로 뺍니다.")),
            Entry(symbol: "plus.rectangle", name: tr("The dashed + rows", "점선 + 줄"),
                  meaning: tr("Empty rows of the timeline: a tap adds an overlay, a sound or a subtitle there.", "타임라인의 빈 줄입니다. 누르면 그 자리에 오버레이, 소리, 자막을 넣습니다.")),
        ]
    }

    static var mainTools: [Entry] {
        [
            Entry(symbol: "scissors", name: tr("Split", "분할"), meaning: tr("Divides the piece in two at the white line.", "흰 선 자리에서 조각을 둘로 나눕니다.")),
            Entry(symbol: "trash", name: tr("Delete / Restore", "삭제 / 복원"),
                  meaning: tr("Deletes the piece under the white line, or brings a hatched piece back.", "흰 선 아래의 조각을 지우거나, 빗금 조각을 되살립니다.")),
            Entry(symbol: "photo.on.rectangle", name: tr("Media", "미디어"), meaning: tr("Adds more videos, a photo or an empty stretch.", "영상, 사진, 빈 구간을 더 넣습니다.")),
            Entry(symbol: "music.note", name: tr("Music", "음악"), meaning: tr("Adds a music file, or the sound of another video.", "음악 파일이나 다른 영상의 소리를 넣습니다.")),
            Entry(symbol: "textformat", name: tr("Text", "자막"), meaning: tr("Adds a subtitle at the white line.", "흰 선 자리에 자막을 넣습니다.")),
            Entry(symbol: "captions.bubble", name: tr("Subtitle file", "자막 파일"), meaning: tr("Brings in subtitles from an SRT file.", "SRT 자막 파일에서 자막을 불러옵니다.")),
            Entry(symbol: "rectangle.on.rectangle", name: tr("Overlay", "오버레이"),
                  meaning: tr("Puts another video or photo on top of the picture.", "영상 위에 다른 영상이나 사진을 겹쳐 놓습니다.")),
            Entry(symbol: "arrow.uturn.backward", name: tr("Undo / Redo", "되돌리기 / 다시 실행"),
                  meaning: tr("Takes back the last step, or does it again.", "방금 한 일을 취소하거나 다시 합니다.")),
        ]
    }

    static var clipTools: [Entry] {
        [
            Entry(symbol: "gauge.with.needle", name: tr("Speed/Volume", "속도·볼륨"),
                  meaning: tr("How fast it plays, how loud it is, and fades at its ends.", "빠르기, 소리 크기, 처음과 끝의 페이드를 정합니다.")),
            Entry(symbol: "square.righthalf.filled", name: tr("Transition", "전환"),
                  meaning: tr("The effect that leads into the next piece.", "다음 조각으로 넘어갈 때의 효과입니다.")),
            Entry(symbol: "crop.rotate", name: tr("Crop", "자르기"),
                  meaning: tr("Keeps only part of the picture, turns it or mirrors it.", "화면의 일부만 남기거나, 돌리거나, 좌우를 뒤집습니다.")),
            Entry(symbol: "arrow.triangle.merge", name: tr("Join", "합치기"),
                  meaning: tr("Puts two pieces of one video back together where they were split.", "한 영상을 나눴던 자리를 다시 붙입니다.")),
            Entry(symbol: "arrow.up.square", name: tr("To overlay", "오버레이로"),
                  meaning: tr("Moves this piece onto a row above, so it plays on top of the others.", "이 조각을 위쪽 줄로 올려 다른 영상 위에 겹쳐 나오게 합니다.")),
            Entry(symbol: "speaker.wave.2.circle", name: tr("Detach sound", "소리 분리"),
                  meaning: tr("Takes the piece's sound out into a row of its own.", "이 조각의 소리를 따로 떼어 소리 줄로 내립니다.")),
        ]
    }

    static var topBar: [Entry] {
        [
            Entry(symbol: "xmark", name: tr("Close", "닫기"),
                  meaning: tr("Leaves this edit. It is saved by itself and waits under Projects.", "이 편집에서 나갑니다. 편집은 자동으로 저장되어 프로젝트에 남습니다.")),
            Entry(symbol: "aspectratio", name: tr("The size chip (1080P…)", "크기 표시 (1080P 등)"),
                  meaning: tr("The shape and size of the video you will save.", "저장할 영상의 화면 비율과 크기입니다.")),
            Entry(symbol: "grid", name: tr("Grid", "그리드"), meaning: tr("Guide lines over the preview. They are not saved.", "미리보기 위의 구도선입니다. 저장되지 않습니다.")),
            Entry(symbol: "ellipsis.circle", name: tr("More", "더 보기"),
                  meaning: tr("Add videos, save the current frame as a photo, projects, settings and this guide.", "영상 추가, 현재 화면을 사진으로 저장, 프로젝트, 설정, 이 사용법.")),
            Entry(symbol: "square.and.arrow.down", name: tr("Export", "내보내기"),
                  meaning: tr("Saves the edit as a new video in your library.", "편집한 결과를 새 영상으로 앨범에 저장합니다.")),
        ]
    }
}
