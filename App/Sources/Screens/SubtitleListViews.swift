import SwiftUI
import CoreMedia
import BOKKICore

/// "0:03.4" for a time on the timeline (tenths, as the list and the split popup show it).
private func clock(_ seconds: Double) -> String {
    let tenths = max(Int((seconds * 10).rounded()), 0)
    return String(format: "%d:%02d.%d", tenths / 600, tenths / 10 % 60, tenths % 10)
}

/// Every subtitle as a line, the way an SRT file lists them, each edited in place (FINALiER's subtitle editor, kept to
/// what a beginner needs). Tapping a line selects it and puts the playhead on its start; the line under the playhead is
/// highlighted and kept in view; the selected line can be deleted. The sheet stays low so the preview shows above it.
struct SubtitleListSheet: View {
    @Bindable var model: EditorModel
    var onAdd: () -> Void
    var onImportSRT: () -> Void
    var onClose: () -> Void
    @FocusState private var focused: UUID?
    /// The typing cursor of the line being edited (for the split at the cursor).
    @State private var cursor: TextSelection?
    @State private var timeEdit: SubtitleTimeRequest?

    var body: some View {
        let lines = model.project.resolvedSubtitles().filter { !$0.segment.isGap }
        let current = model.subtitleUnderPlayhead
        VStack(spacing: 0) {
            HStack(spacing: BKSpacing.sm) {
                Text(tr("Subtitles", "자막 목록")).font(BKFont.headline).foregroundStyle(BKColor.onMedia)
                Text("\(lines.count)").font(BKFont.caption).foregroundStyle(BKColor.onMediaTertiary)
                Spacer()
                Button(action: onImportSRT) { Label("SRT", systemImage: "captions.bubble").font(BKFont.callout) }
                    .tint(BKColor.onMedia).accessibilityIdentifier("subtitleListImportSRT")
                Button(action: onAdd) { Label(tr("New", "새 자막"), systemImage: "plus").font(BKFont.callout) }
                    .tint(BKColor.onMedia).accessibilityIdentifier("subtitleListAdd")
                Button(tr("Done", "완료"), action: onClose).font(BKFont.callout).tint(BKColor.brand)
                    .accessibilityIdentifier("subtitleListDone")
            }
            .padding(.horizontal, BKSpacing.lg).frame(height: 52)
            Divider().overlay(BKColor.separator)
            if lines.isEmpty {
                Text(tr("No subtitles yet. Add one, or bring in an SRT file.", "아직 자막이 없습니다. 새 자막을 넣거나 SRT 파일을 불러오세요."))
                    .font(BKFont.body).foregroundStyle(BKColor.onMediaSecondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity).padding(BKSpacing.lg)
            } else {
                ScrollViewReader { reader in
                    ScrollView {
                        LazyVStack(spacing: 0) {
                            ForEach(lines) { line in
                                row(line, selected: model.selectedSubtitleID == line.id, playing: current == line.id)
                                    .id(line.id)
                            }
                        }
                    }
                    // the line under the playhead stays in view while playing or scrubbing (not while typing in another one)
                    .onChange(of: current) { _, id in
                        guard let id, focused == nil else { return }
                        withAnimation(.easeOut(duration: 0.2)) { reader.scrollTo(id, anchor: .center) }
                    }
                    .onAppear { if let id = model.selectedSubtitleID ?? current { reader.scrollTo(id, anchor: .center) } }
                }
            }
        }
        .background(BKColor.stage.ignoresSafeArea())
        .preferredColorScheme(.dark)
        .sheet(item: $timeEdit) { request in
            SubtitleTimeSheet(request: request, playhead: model.time.seconds,
                              onApply: { start, end, push in model.setSubtitleTime(id: request.id, start: start, end: end, push: push); timeEdit = nil },
                              onCancel: { timeEdit = nil })
                .bkSheetHeight(360)
        }
    }

    private func row(_ line: ResolvedSubtitle, selected: Bool, playing: Bool) -> some View {
        HStack(alignment: .top, spacing: BKSpacing.sm) {
            // the time tag: start | end; tapping it opens the time popup
            Button {
                model.selectSubtitleFromList(line.id)
                timeEdit = SubtitleTimeRequest(id: line.id, start: line.start.seconds, end: line.end.seconds)
            } label: {
                Text("\(clock(line.start.seconds)) | \(clock(line.end.seconds))")
                    .font(BKFont.mono).foregroundStyle(playing ? BKColor.selection : BKColor.onMediaSecondary)
                    .padding(.horizontal, 6).padding(.vertical, 4)
                    .background(BKColor.stageControl, in: RoundedRectangle(cornerRadius: BKRadius.sm, style: .continuous))
                    .fixedSize()
            }
            .buttonStyle(.plain)
            .accessibilityLabel(tr("Subtitle time", "자막 시간"))
            .accessibilityIdentifier("subtitleLineTime")
            let words = Binding(
                get: { model.project.subtitleList.first { $0.id == line.id }?.text ?? "" },
                set: { model.setSubtitleText(id: line.id, text: $0) })
            TextField(tr("Subtitle", "자막"), text: words, selection: focused == line.id ? $cursor : .constant(nil), axis: .vertical)
                .font(BKFont.body).foregroundStyle(BKColor.onMedia)
                .focused($focused, equals: line.id)
                .onChange(of: focused) { _, id in if id == line.id { model.selectSubtitleFromList(line.id) } }
                .accessibilityIdentifier("subtitleLine")
            if focused == line.id, let at = cursorIndex(cursor, in: words.wrappedValue), at > 0, at < words.wrappedValue.count {
                // split where the cursor is: the words there, the time at the same fraction
                Button { focused = nil; model.splitSubtitleAtCursor(id: line.id, textAt: at) } label: {
                    Image(systemName: "scissors").font(.system(size: 18)).foregroundStyle(BKColor.onMedia)
                }
                .accessibilityLabel(tr("Split at cursor", "커서에서 나누기"))
                .accessibilityIdentifier("subtitleLineSplit")
            }
            if selected {
                // delete only on the selected line, so a stray tap never removes one
                Button { model.removeSubtitleFromList(line.id) } label: {
                    Image(systemName: "xmark.circle.fill").font(.system(size: 20)).foregroundStyle(BKColor.danger)
                }
                .accessibilityLabel(tr("Delete subtitle", "자막 삭제"))
            }
        }
        .padding(.vertical, BKSpacing.sm).padding(.horizontal, BKSpacing.lg)
        .background(selected ? BKColor.stageControl : Color.clear)
        .overlay(alignment: .leading) { if selected { Rectangle().fill(BKColor.selection).frame(width: 3) } }
        .contentShape(Rectangle())
        .onTapGesture { model.selectSubtitleFromList(line.id) }
    }
}

/// FINALiER's split, made small: the subtitle is cut in time at the playhead (or its middle) and its words where the
/// yellow mark is. The mark starts at the same place in the text as the cut is in time and is moved with ‹ › or the slider.
struct SubtitleSplitSheet: View {
    let text: String
    let at: Double
    let start: Double
    let end: Double
    var onSplit: (Int) -> Void
    var onCancel: () -> Void
    @State private var cut: Int

    init(text: String, at: Double, start: Double, end: Double, onSplit: @escaping (Int) -> Void, onCancel: @escaping () -> Void) {
        self.text = text; self.at = at; self.start = start; self.end = end; self.onSplit = onSplit; self.onCancel = onCancel
        let fraction = end > start ? (at - start) / (end - start) : 0.5
        _cut = State(initialValue: Int((Double(text.count) * fraction).rounded()))
    }

    var body: some View {
        let count = text.count
        let index = text.index(text.startIndex, offsetBy: min(max(cut, 0), count))
        VStack(spacing: BKSpacing.md) {
            BKSheetBar(title: tr("Split subtitle", "자막 나누기"), doneTitle: tr("Split", "나누기"), doneID: "confirmSubtitleSplit",
                       onCancel: onCancel, onDone: { onSplit(cut) })
            // the two halves with the cut between them
            (Text(text[..<index]).foregroundColor(BKColor.onMedia)
             + Text(" ┃ ").foregroundColor(BKColor.selection).bold()
             + Text(text[index...]).foregroundColor(BKColor.onMediaSecondary))
                .font(BKFont.input)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(BKSpacing.md)
                .background(BKColor.stageField, in: RoundedRectangle(cornerRadius: BKRadius.lg, style: .continuous))
                .accessibilityIdentifier("subtitleSplitPreview")
            HStack(spacing: BKSpacing.md) {
                Button { cut = max(cut - 1, 0) } label: { Image(systemName: "chevron.left").frame(width: 44, height: 44) }
                    .accessibilityLabel(tr("Move the cut left", "자르는 곳 왼쪽으로"))
                Slider(value: Binding(get: { Double(cut) }, set: { cut = Int($0.rounded()) }), in: 0...Double(max(count, 1)), step: 1)
                    .tint(BKColor.selection)
                Button { cut = min(cut + 1, count) } label: { Image(systemName: "chevron.right").frame(width: 44, height: 44) }
                    .accessibilityLabel(tr("Move the cut right", "자르는 곳 오른쪽으로"))
            }
            .tint(BKColor.onMedia)
            Text(tr("Splits at \(clock(at)). The first part keeps \(clock(start))–\(clock(at)), the second \(clock(at))–\(clock(end)).",
                    "\(clock(at))에서 나눕니다. 앞부분 \(clock(start))–\(clock(at)), 뒷부분 \(clock(at))–\(clock(end))."))
                .font(BKFont.caption).foregroundStyle(BKColor.onMediaTertiary)
                .frame(maxWidth: .infinity, alignment: .leading)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, BKSpacing.lg)
        .background(BKColor.stage.ignoresSafeArea())
        .preferredColorScheme(.dark)
    }
}

struct SubtitleTimeRequest: Identifiable { let id: UUID; let start: Double; let end: Double }

/// FINALiER's time popup: a subtitle's start, end and length, each nudged by a tenth or set to the playhead, and
/// "push the later subtitles too", which moves every later one by as much as this one's end moved.
struct SubtitleTimeSheet: View {
    let request: SubtitleTimeRequest
    let playhead: Double
    var onApply: (Double, Double, Bool) -> Void
    var onCancel: () -> Void
    @State private var start: Double
    @State private var end: Double
    @AppStorage("subtitlePushFollowing") private var push = false

    init(request: SubtitleTimeRequest, playhead: Double, onApply: @escaping (Double, Double, Bool) -> Void, onCancel: @escaping () -> Void) {
        self.request = request; self.playhead = playhead; self.onApply = onApply; self.onCancel = onCancel
        _start = State(initialValue: request.start); _end = State(initialValue: request.end)
    }

    var body: some View {
        VStack(spacing: BKSpacing.md) {
            BKSheetBar(title: tr("Subtitle time", "자막 시간"), doneTitle: tr("Apply", "적용"), doneID: "applySubtitleTime",
                       onCancel: onCancel, onDone: { onApply(start, end, push) })
            timeRow(tr("Start", "시작"), value: start, id: "subtitleStart",
                    set: { v in let length = end - start; start = max(v, 0); if end - start < 0.2 { end = start + max(length, 0.2) } },
                    toPlayhead: true)
            timeRow(tr("End", "끝"), value: end, id: "subtitleEnd", set: { v in end = max(v, start + 0.2) }, toPlayhead: true)
            timeRow(tr("Length", "길이"), value: end - start, id: "subtitleLength", set: { v in end = start + max(v, 0.2) }, toPlayhead: false)
            Toggle(isOn: $push) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(tr("Push the later subtitles too", "뒤 자막도 같이 밀기")).font(BKFont.body).foregroundStyle(BKColor.onMedia)
                    Text(tr("They move by as much as the end moves.", "끝이 움직인 만큼 뒤 자막이 모두 움직입니다."))
                        .font(BKFont.caption).foregroundStyle(BKColor.onMediaTertiary)
                }
            }
            .tint(BKColor.brand)
            .accessibilityIdentifier("subtitlePushFollowing")
            Spacer(minLength: 0)
        }
        .padding(.horizontal, BKSpacing.lg)
        .background(BKColor.stage.ignoresSafeArea())
        .preferredColorScheme(.dark)
    }

    private func timeRow(_ title: String, value: Double, id: String, set: @escaping (Double) -> Void, toPlayhead: Bool) -> some View {
        HStack(spacing: BKSpacing.sm) {
            Text(title).font(BKFont.subhead).foregroundStyle(BKColor.onMediaSecondary).frame(width: 44, alignment: .leading)
            Button { set(value - 0.1) } label: { Image(systemName: "minus").frame(width: 40, height: 40) }
                .accessibilityLabel(tr("\(title) minus a tenth", "\(title) 0.1초 빼기"))
                .accessibilityIdentifier(id + "Minus")
            Text(String(format: "%d:%05.2f", Int(value) / 60, value.truncatingRemainder(dividingBy: 60)))
                .font(BKFont.mono).foregroundStyle(BKColor.onMedia).frame(minWidth: 72)
                .accessibilityIdentifier(id)
            Button { set(value + 0.1) } label: { Image(systemName: "plus").frame(width: 40, height: 40) }
                .accessibilityLabel(tr("\(title) plus a tenth", "\(title) 0.1초 더하기"))
                .accessibilityIdentifier(id + "Plus")
            Spacer(minLength: 0)
            if toPlayhead {
                Button { set(playhead) } label: { BKStagePill(title: tr("Playhead", "재생 위치"), systemImage: "arrow.down.to.line") }
                    .accessibilityIdentifier(id + "ToPlayhead")
            }
        }
        .tint(BKColor.onMedia)
    }
}
