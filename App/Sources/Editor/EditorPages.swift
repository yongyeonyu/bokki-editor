import AVFoundation
import BOKKICore
import SwiftUI
import UIKit

enum EditorPage: String, CaseIterable {
    case cuts, captions, finish, sound, color

    func adjacent(forUpwardTurn upward: Bool) -> Self {
        let pages = Self.allCases
        guard let index = pages.firstIndex(of: self) else { return self }
        return pages[(index + (upward ? 1 : -1) + pages.count) % pages.count]
    }

    var symbol: String {
        switch self {
        case .cuts: "film"
        case .captions: "captions.bubble"
        case .finish: "wand.and.stars"
        case .sound: "waveform"
        case .color: "camera.filters"
        }
    }

    var hint: String {
        switch self {
        case .cuts: tr("Split, remove or restore clips", "클립 분할, 삭제와 복원")
        case .captions: tr("Captions, translation and aspect ratio", "자막, 번역과 화면 비율")
        case .finish: tr("Titles, stickers and overlays", "제목, 스티커와 오버레이")
        case .sound: tr("Clip audio, music and narration", "원본 소리, 음악과 녹음")
        case .color: tr("Filters and color matching", "필터와 색감 맞추기")
        }
    }

    var title: String {
        switch self {
        case .cuts: tr("Cuts", "컷")
        case .captions: tr("Captions", "자막")
        case .finish: tr("Decor", "꾸밈")
        case .sound: tr("Sound", "소리")
        case .color: tr("Color", "색감")
        }
    }
}

// Keep preview controls legible on the editor's dark stage.
enum EditorInk {
    static let dock = Color(white: 0.075)
    static let paper = Color(red: 0.97, green: 0.96, blue: 0.93)
    static let accent = Color(red: 0.55, green: 0.73, blue: 0.96)
    static let muted = Color(white: 0.72)
}

enum GuideFormat: String, CaseIterable {
    case off, reels, threads, shorts
    var name: String {
        switch self {
        case .off: tr("Off", "끄기")
        case .reels: "Instagram Reels"
        case .threads: "Threads"
        case .shorts: "YouTube Shorts"
        }
    }
    // Approximate margins, relative to the visible canvas. Never burned in.
    var margins: (top: CGFloat, bottom: CGFloat, right: CGFloat) {
        switch self {
        case .off: (0, 0, 0)
        case .reels: (0.14, 0.25, 0.16)
        case .threads: (0.1, 0.18, 0.08)
        case .shorts: (0.12, 0.22, 0.18)
        }
    }
}

struct CanvasGuide: View {
    let model: EditorModel
    var body: some View {
        if model.guideFormat != .off, let canvas = model.canvasDisplaySize {
            GeometryReader { geo in
                let r = AVMakeRect(aspectRatio: canvas, insideRect: CGRect(origin: .zero, size: geo.size))
                let m = model.guideFormat.margins
                let safe = CGRect(x: r.minX + r.width * 0.06, y: r.minY + r.height * m.top,
                                  width: r.width * (0.94 - m.right), height: r.height * (1 - m.top - m.bottom))
                Canvas { c, _ in
                    var mask = Path(r)
                    mask.addRect(safe)
                    c.fill(mask, with: .color(.black.opacity(0.38)), style: FillStyle(eoFill: true))
                    c.stroke(Path(safe), with: .color(.white.opacity(0.95)), style: StrokeStyle(lineWidth: 1, dash: [5, 4]))
                }
            }.allowsHitTesting(false).accessibilityHidden(true)
        }
    }
}

// A small part of the wheel is visible at the leading edge of the two tool rows.
// Keep the touch surface stable while the glyphs turn underneath it.
private enum DialGeometry {
    static let width: CGFloat = 48
    static let height: CGFloat = 108
    // The camera wheel sits mostly outside the screen. Retain the entire
    // 48 × 108 touch surface, including the fixed index beside the rim.
    static let radius: CGFloat = 61.5
    static let exposed: CGFloat = 34
    static let orbit: CGFloat = 45
    static let step = 36.0
    static let centreX = exposed - radius
    static let turnThreshold: CGFloat = 12
    static let turnTravel: CGFloat = 36

    static func buttonFrame(_ slot: Int) -> CGRect {
        let side = (height - 44) / 2
        let y: CGFloat = slot == 0 ? 0 : (slot == 1 ? side : side + 44)
        return CGRect(x: 0, y: y, width: width, height: slot == 1 ? 44 : side)
    }
}

// The grooves and scale rotate together. The lighting and the camera body's
// index are stationary. Reuse the paths instead of drawing a view per tooth.
private struct CameraDialRim: View {
    let angle: Angle
    private static let r = DialGeometry.radius

    private static func marks(_ count: Int, from inner: CGFloat, to outer: CGFloat) -> Path {
        Path { path in
            for index in 0..<count {
                let a = 2 * CGFloat.pi * CGFloat(index) / CGFloat(count)
                let x = cos(a), y = sin(a)
                path.move(to: CGPoint(x: r + x * inner, y: r + y * inner))
                path.addLine(to: CGPoint(x: r + x * outer, y: r + y * outer))
            }
        }
    }

    private static let grooves = marks(120, from: 58.2, to: 61)
    private static let ticks = marks(60, from: 55, to: 57)
    private static let stops = marks(10, from: 53.5, to: 57)

    var body: some View {
        ZStack {
            Circle().fill(LinearGradient(
                colors: [Color(white: 0.26), Color(white: 0.14), Color(white: 0.09)],
                startPoint: .top, endPoint: .bottom))
            Circle().strokeBorder(LinearGradient(
                colors: [Color(white: 0.76), Color(white: 0.4), Color(white: 0.22)],
                startPoint: .top, endPoint: .bottom), lineWidth: 3.8)
            Circle().inset(by: 3.8).stroke(.black.opacity(0.9), lineWidth: 0.8)
            ZStack {
                Self.grooves.stroke(.black.opacity(0.86), lineWidth: 1.35)
                Self.grooves.stroke(.white.opacity(0.28), lineWidth: 0.55)
                    .rotationEffect(.degrees(-0.93))
                Self.ticks.stroke(.white.opacity(0.52), lineWidth: 0.7)
                Self.stops.stroke(EditorInk.paper, lineWidth: 1.35)
            }
            .rotationEffect(angle)
            Circle().strokeBorder(.black.opacity(0.8), lineWidth: 0.5)
        }
        .frame(width: 2 * Self.r, height: 2 * Self.r)
        .offset(x: DialGeometry.centreX - DialGeometry.width / 2)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

struct EditorPageDial: View {
    let model: EditorModel
    let ui: EditorUI
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var dragDegrees = 0.0
    @State private var step = 0
    @State private var showModes = false
    private let pages = EditorPage.allCases
    private var locked: Bool {
        model.pictureCropMode || model.addProgress != nil || ui.sheet != nil || model.dragMode != .idle
    }

    private func choose(_ page: EditorPage) {
        guard !locked else { return }
        if page == model.page { showModes = true; return }
        // Browsing tools does not change the edit. Keep the playing item and
        // its clock, even when the next gesture arrives before the UI settles.
        model.switchPage(to: page, preservingPlayback: true)
        ui.mediaMenu = false
    }

    private func slot(_ index: Int) -> some View {
        let page = pages[(index % pages.count + pages.count) % pages.count]
        let active = page == model.page
        let angle = Angle.degrees(Double(index - step) * DialGeometry.step + dragDegrees)
        return Image(systemName: page.symbol)
            .font(.system(size: 14, weight: .semibold))
            .foregroundStyle(active ? EditorInk.accent : EditorInk.muted)
            .scaleEffect(active ? 1 : 0.74)
            .rotationEffect(.degrees(-angle.degrees))
            .offset(x: DialGeometry.orbit)
            .rotationEffect(angle)
            .offset(x: DialGeometry.centreX - DialGeometry.width / 2)
            .accessibilityHidden(true)
            .allowsHitTesting(false)
    }

    // Each accessible button belongs to its mode, including when a side
    // button moves to the selected position. Never recycle it for another mode.
    private var visiblePages: [EditorPage] {
        let index = pages.firstIndex(of: model.page) ?? 0
        return (-1...1).map { pages[(index + $0 + pages.count) % pages.count] }
    }

    var body: some View {
        ZStack {
            CameraDialRim(angle: .degrees(dragDegrees - Double(step) * DialGeometry.step))
            Image(systemName: "arrowtriangle.left.fill")
                .font(.system(size: 7, weight: .bold))
                .foregroundStyle(EditorInk.accent)
                .offset(x: DialGeometry.exposed + 6 - DialGeometry.width / 2)
                .accessibilityHidden(true)
                .allowsHitTesting(false)
            // Keep absolute slot identities through the wrap between Color and Cuts.
            ForEach((step - 2)...(step + 2), id: \.self) { index in slot(index) }
            DialInput(model: model, pages: visiblePages, locked: locked, modeTitle: model.page.title, degrees: $dragDegrees, choose: choose)
                .frame(width: DialGeometry.width, height: DialGeometry.height)
        }
        .frame(width: DialGeometry.width, height: DialGeometry.height)
        .clipped()
        .contentShape(Rectangle())
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
        .disabled(locked)
        .confirmationDialog(tr("Editing mode", "편집 모드"), isPresented: $showModes, titleVisibility: .visible) {
            ForEach(pages, id: \.self) { mode in
                Button(mode.title) { if mode != model.page { choose(mode) } }
                    .accessibilityIdentifier("mode-" + mode.rawValue)
            }
        }
        .onAppear { step = pages.firstIndex(of: model.page) ?? 0 }
        .onChange(of: model.page) { _, page in
            guard let target = pages.firstIndex(of: page) else { return }
            let delta = ((target - step) % pages.count + pages.count) % pages.count
            // Commit and clear the finger offset together, so the dial never
            // jumps to its old position before settling into the next slot.
            withAnimation(reduceMotion ? nil : .easeOut(duration: 0.16)) {
                dragDegrees = 0
                step += delta > pages.count / 2 ? delta - pages.count : delta
            }
        }
    }
}

// Measure from touch-down, including the lift event. A quick flick can end
// before a system pan has delivered a separate translation update.
private final class DialDrag: UIGestureRecognizer {
    private var origin: CGPoint?
    private(set) var delta = CGPoint.zero
    private(set) var initialMode: EditorPage?

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
        guard origin == nil, touches.count == 1, let touch = touches.first else {
            state = state == .possible ? .failed : .cancelled
            return
        }
        origin = touch.location(in: nil)
        initialMode = (view as? DialInput.Surface)?.currentMode
    }

    private func measure(_ touches: Set<UITouch>) -> Bool {
        guard let origin, let point = touches.first?.location(in: nil) else { return false }
        delta = CGPoint(x: point.x - origin.x, y: point.y - origin.y)
        return max(abs(delta.x), abs(delta.y)) >= DialGeometry.turnThreshold
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent) {
        let moved = measure(touches)
        if state == .possible {
            if moved { state = .began }
        } else {
            state = .changed
        }
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent) {
        let moved = measure(touches)
        state = state == .possible && !moved ? .failed : .ended
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent) {
        state = state == .possible ? .failed : .cancelled
    }

    override func reset() {
        super.reset()
        origin = nil
        initialMode = nil
        delta = .zero
    }
}

// Three non-overlapping native buttons own both the touch and VoiceOver
// targets. A pan cancels the button press before it can select a second mode.
private struct DialInput: UIViewRepresentable {
    let model: EditorModel
    let pages: [EditorPage]
    let locked: Bool
    let modeTitle: String
    @Binding var degrees: Double
    let choose: (EditorPage) -> Void

    func makeUIView(context: Context) -> Surface { Surface(frame: .zero) }
    func updateUIView(_ view: Surface, context: Context) {
        view.update(self)
    }

    final class Surface: UIView {
        private var controls: [EditorPage: UIButton] = [:]
        private var input: DialInput?
        private var startingMode: EditorPage?
        private var verticalTurn: Bool?
        var currentMode: EditorPage? {
            guard let input, !input.locked else { return nil }
            return input.model.page
        }

        override init(frame: CGRect) {
            super.init(frame: frame)
            for page in EditorPage.allCases {
                let button = UIButton(type: .custom)
                button.accessibilityIdentifier = "page-" + page.rawValue
                button.addAction(UIAction { [weak self] _ in
                    guard let input = self?.input, !input.locked, input.pages.contains(page) else { return }
                    input.choose(page)
                }, for: .primaryActionTriggered)
                addSubview(button)
                controls[page] = button
            }
            let drag = DialDrag(target: self, action: #selector(panned(_:)))
            drag.cancelsTouchesInView = true
            addGestureRecognizer(drag)
            // A scroll wheel has no touch-down. Keep it separate from direct drags.
            let scroll = UIPanGestureRecognizer(target: self, action: #selector(panned(_:)))
            scroll.allowedTouchTypes = []
            scroll.allowedScrollTypesMask = .all
            addGestureRecognizer(scroll)
        }
        required init?(coder: NSCoder) { nil }

        func update(_ next: DialInput) {
            let previous = input
            input = next
            // The glyphs move on every pan sample. The tap targets and
            // VoiceOver order change only when the selected mode changes.
            guard previous?.pages != next.pages || previous?.locked != next.locked ||
                    previous?.modeTitle != next.modeTitle else { return }
            for (page, button) in controls {
                guard let i = next.pages.firstIndex(of: page) else {
                    button.isHidden = true
                    continue
                }
                button.isHidden = false
                button.isEnabled = !next.locked
                button.isSelected = i == 1
                button.accessibilityLabel = page.title
                button.accessibilityHint = i == 1 ? tr("Show all five modes", "다섯 가지 모드 모두 보기") : page.hint
                button.frame = DialGeometry.buttonFrame(i)
            }
            accessibilityElements = next.pages.compactMap { controls[$0] }
        }

        @objc private func panned(_ pan: UIGestureRecognizer) {
            guard let input else { return }
            let delta: CGPoint
            if let drag = pan as? DialDrag {
                delta = drag.delta
                startingMode = drag.initialMode
            } else if let scroll = pan as? UIPanGestureRecognizer {
                delta = scroll.translation(in: self)
                if scroll.state == .began { startingMode = currentMode }
            } else { return }
            if pan.state == .began {
                verticalTurn = nil
            }
            // The button frames are a SwiftUI snapshot. For back-to-back
            // turns use the committed page, not the last rendered one.
            let mode = input.model.page
            let active = !input.locked && startingMode == mode
            // A thumb can arc sideways as it lifts. Keep the first deliberate
            // direction, but allow a return to the centre to cancel the turn.
            if verticalTurn == nil, max(abs(delta.x), abs(delta.y)) >= DialGeometry.turnThreshold {
                verticalTurn = abs(delta.y) > abs(delta.x)
            }
            let vertical = verticalTurn ?? (abs(delta.y) > abs(delta.x))
            let rotation = Double(delta.y / DialGeometry.turnTravel) * DialGeometry.step
            if pan.state == .began || pan.state == .changed {
                let turn = active && vertical ? min(DialGeometry.step, max(-DialGeometry.step, rotation)) : 0
                if input.degrees != turn { input.degrees = turn }
                return
            }
            startingMode = nil
            verticalTurn = nil
            guard pan.state == .ended, active, vertical, abs(delta.y) >= DialGeometry.turnThreshold else {
                input.degrees = 0
                return
            }
            input.choose(mode.adjacent(forUpwardTurn: delta.y < 0))
        }
    }
}

extension EditorModel {
    func switchPage(to next: EditorPage, preservingPlayback: Bool = false) {
        guard next != page, !pictureCropMode, addProgress == nil else { return }
        if !preservingPlayback && isPlaying { pause() }
        clearSelection()
        if selectedHandle != nil { selectedHandle = nil }
        pendingEmptyStart = nil
        pendingEmptySeconds = nil
        pendingLaneTap = nil
        laneTouch = nil
        laneScrub = nil
        holdTask?.cancel()
        touch.end()
        // Assigning nil also runs the preview observer, flushing computed
        // subtitle, audio and overlay placements even on a plain dial turn.
        if previewProject != nil { previewProject = nil }
        if dragMode != .idle { dragMode = .idle }
        page = next
    }

    func owns(_ kind: LaneKind, id: UUID? = nil) -> Bool {
        switch kind {
        case .audio: return page == .sound
        case .subtitle: return page == .captions
        case .overlay: return page == .finish
        }
    }

    func allowsHistory(_ stack: EditorHistory) -> Bool {
        guard let entry = stack.last else { return false }
        if let owner = stack.lastPage { return owner == page }
        if entry.cuts != project.cuts { return page == cutOwner(entry) }
        if entry.subtitles != project.subtitles || entry.subtitleStyle != project.subtitleStyle { return page == .captions }
        if entry.overlays != project.overlays { return page == .finish }
        if entry.audioClips != project.audioClips { return page == .sound }
        return page == .cuts
    }

    private func cutOwner(_ edit: EditProject) -> EditorPage {
        guard project.cuts.count == edit.cuts.count else { return .cuts }
        var color = false, sound = false
        for (original, changed) in zip(project.cuts, edit.cuts) where original != changed {
            var copy = original
            copy.effects = changed.effects
            color = color || copy != original
            sound = sound || copy != changed
            copy.volume = changed.volume
            copy.isMuted = changed.isMuted
            copy.fadeIn = changed.fadeIn
            copy.fadeOut = changed.fadeOut
            if copy != changed { return .cuts }
        }
        return color ? .color : (sound ? .sound : .cuts)
    }

    func allowsEdit(_ edit: EditProject) -> Bool {
        let sameText = project.subtitles == edit.subtitles && project.subtitleStyle == edit.subtitleStyle
        let sameFrame = project.clipAdjusts == edit.clipAdjusts && project.clipFills == edit.clipFills
        let sameAudio = project.audioClips == edit.audioClips
        let sameVisuals = project.overlays == edit.overlays
        switch page {
        case .cuts:
            if edit.cuts != project.cuts { return cutOwner(edit) == .cuts }
            return sameText && sameAudio && sameVisuals
        case .captions:
            return project.cuts == edit.cuts && project.clips == edit.clips && sameVisuals && sameAudio && sameFrame
        case .finish:
            // A sticker and its optional sound are inserted as a single undo step.
            return project.cuts == edit.cuts && sameText && sameFrame && (sameAudio || !sameVisuals)
        case .sound:
            return sameText && sameFrame && sameVisuals && (project.cuts == edit.cuts || cutOwner(edit) == .sound)
        case .color:
            return sameText && sameFrame && sameAudio && sameVisuals && project.clips == edit.clips &&
                zip(project.cuts, edit.cuts).allSatisfy { original, changed in
                    var copy = original
                    guard (original.effects ?? []).filter({ $0.kind != CutEffect.lookKind }) ==
                        (changed.effects ?? []).filter({ $0.kind != CutEffect.lookKind }) else { return false }
                    copy.effects = changed.effects
                    return copy == changed
                } && project.cuts.count == edit.cuts.count
        }
    }
}

enum PagePanel: String, Identifiable {
    case workshop, overlayVideo, matchCamera, safeArea, ratio, title, analyze, transcript, proofread, translate, angle, tracking, photoEffects, audioAnalysis, silence
    var id: String { rawValue }
}

struct PagePanelView: View {
    let model: EditorModel
    let panel: PagePanel
    @Environment(\.dismiss) private var dismiss
    @State private var title = ""
    @State private var working = false
    @State private var offsets: [UUID: Double] = [:]
    @State private var synced = false
    @State private var titleColor = Color.white

    var body: some View {
        NavigationStack {
            Group {
                switch panel {
                case .workshop, .overlayVideo:
                    VideoWorkshop(model: model, overlay: panel == .overlayVideo)
                case .matchCamera:
                    MatchCamera(model: model)
                case .angle:
                    List {
                        Section {
                            if let target = model.targetCut {
                                Button(tr("Sync by audio", "소리 파형으로 맞추기")) { synced.toggle() }
                                    .accessibilityIdentifier("matchAudio")
                                if synced {
                                    if working { ProgressView() }
                                    else if offsets.isEmpty { Text(tr("No unique match. Check the audio.", "일치하는 소리를 찾지 못했어요.")) }
                                    else { Text(tr("Matched by sound", "소리 기준으로 맞춘 앵글")) }
                                }
                                let angles = model.project.clips.compactMap { camera -> Cut? in
                                    guard model.videoTracks[camera.id] != nil, let grid = model.grids[camera.id] else { return nil }
                                    if synced && offsets[camera.id] == nil { return nil }
                                    return model.project.alternateShot(for: target, camera: camera, audioOffset: synced ? offsets[camera.id] : nil) { _, t in grid.nearest(t) }
                                }
                                if angles.isEmpty { Text(tr("No overlapping camera clip", "시간이 겹치는 카메라 영상이 없어요")) }
                                ForEach(angles, id: \.clipID) { shot in
                                    Button {
                                        guard model.page == .cuts, let i = model.project.cuts.firstIndex(of: target) else { return }
                                        if model.perform(followLayers: false, { p in
                                            p.preserveCaptionsBeforeReplacing(target)
                                            p.cuts[i] = shot
                                            p.touchNow()
                                        }) {
                                            model.sceneNotes.removeAll()
                                            model.recognizedCaptions.removeAll()
                                            dismiss()
                                        }
                                    } label: {
                                        VStack(alignment: .leading) {
                                            Text(model.project.clip(shot.clipID)?.filename ?? "")
                                            Text(String(format: "%.2f – %.2f s", shot.start.seconds, shot.end.seconds))
                                                .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                                        }
                                    }
                                }
                            }
                        } footer: {
                            if synced {
                                Text(tr("Searches within 15 seconds of the clock offset. Check lip sync before exporting.",
                                        "촬영 시각 차이에서 앞뒤 15초를 검색합니다. 내보내기 전에 입 모양과 소리가 맞는지 확인하세요."))
                            } else {
                            Text(tr("Switch picture and sound by recording date. Check camera clocks and sync. Cuts and attached layers keep their timing.",
                                    "촬영 시각을 기준으로 화면과 원본 소리를 바꿉니다. 기기 시계와 싱크를 확인하세요. 컷 길이와 연결한 요소의 위치는 유지됩니다."))
                            }
                        }
                    }.navigationTitle(tr("Camera angle", "카메라 앵글"))
                    .task(id: synced) {
                        offsets = [:]
                        working = synced
                        guard synced, let cut = model.targetCut, let video = model.videos[cut.clipID] else { working = false; return }
                        defer { if !Task.isCancelled { working = false } }
                        let reference = await Waveform.peaks(of: video)
                        for camera in model.project.clips where !camera.isImage && camera.id != cut.clipID {
                            guard !Task.isCancelled, let other = model.videos[camera.id] else { continue }
                            let samples = await Waveform.peaks(of: other)
                            let delta = model.project.clip(cut.clipID)?.creationDate.flatMap { date in camera.creationDate.map { date.timeIntervalSince($0) } } ?? 0
                            let guess = abs(delta) < 86400 ? Int((delta * 100).rounded()) : 0
                            let start = Int(cut.start.seconds * 100)
                            let lag = await Task.detached {
                                StudioAnalysis.lag(reference: reference, camera: samples, start: start, guess: guess)
                            }.value
                            if let lag, !Task.isCancelled { offsets[camera.id] = Double(lag) / 100 }
                        }
                    }
                case .audioAnalysis:
                    AudioStudy(model: model)
                case .silence:
                    QuietRanges(model: model)
                case .photoEffects:
                    PhotoEffectsPanel(model: model)
                case .tracking:
                    TrackOverlayPanel(model: model)
                case .ratio:
                    List {
                        Section {
                            ForEach(OutputSpec.Canvas.allCases, id: \.rawValue) { shape in
                                Button {
                                    model.outputCanvas = shape
                                    dismiss()
                                } label: {
                                    HStack {
                                        Image(systemName: shape == .landscape ? "rectangle" : shape == .square ? "square" : "rectangle.portrait")
                                            .frame(width: 28)
                                        Text(shape.pageName)
                                        Spacer()
                                        if model.outputCanvas == shape { Image(systemName: "checkmark") }
                                    }
                                }.accessibilityIdentifier("ratio-" + shape.rawValue)
                            }
                        } footer: {
                            Text(tr("Captions keep their relative position in the new frame.", "비율을 바꿔도 자막은 화면 안에서 같은 상대 위치에 유지됩니다."))
                        }
                    }.navigationTitle(tr("Frame shape", "화면 비율"))
                case .safeArea:
                    List {
                        Section {
                            ForEach(GuideFormat.allCases, id: \.self) { guide in
                                Button {
                                    model.guideFormat = guide
                                    dismiss()
                                } label: {
                                    HStack {
                                        Text(guide.name)
                                        Spacer()
                                        if guide == model.guideFormat { Image(systemName: "checkmark") }
                                    }
                                }
                            }
                        } footer: {
                            Text(tr("Approximate guide for buttons and captions. It won't appear in the saved video.",
                                    "버튼과 글이 가릴 수 있는 범위를 대략 보여 줍니다. 저장 영상에는 표시되지 않아요."))
                        }
                    }.navigationTitle(tr("Safe area", "안전영역"))
                case .title:
                    Form {
                        Section {
                            TextField(tr("Your title", "제목 입력"), text: $title, axis: .vertical)
                                .accessibilityIdentifier("decorationTitle")
                            ColorPicker(tr("Color", "글자 색"), selection: $titleColor, supportsOpacity: false)
                            titleCard.frame(maxWidth: .infinity, minHeight: 70).background(Color.black)
                        } footer: {
                            Text(tr("Added as a graphic. Drag to position and pinch to resize.", "그림으로 추가돼요. 끌어서 옮기고 두 손가락으로 크기를 바꿔 보세요."))
                        }
                        Button(tr("Add title", "제목 넣기")) {
                            let display = ImageRenderer(content: titleCard.frame(width: 480).fixedSize(horizontal: false, vertical: true))
                            display.scale = 3
                            guard let image = display.cgImage else { return }
                            working = true
                            Task {
                                let added = await model.addImageOverlay(image: image, name: "BOKKI-Title-" + UUID().uuidString, sticker: true, sound: nil)
                                working = false
                                if added { dismiss() }
                            }
                        }.disabled(working || title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || title.count > 80)
                    }.navigationTitle(tr("Title", "제목"))
                default: CaptionAssistant(model: model, panel: panel)
                }
            }
            .navigationBarTitleDisplayMode(.inline)
            .interactiveDismissDisabled(working)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(tr("Close", "닫기")) { dismiss() }.disabled(working) }
            }
        }
    }
    private var titleCard: some View {
        Text(String(title.prefix(80))).font(.system(size: 48, weight: .heavy, design: .rounded))
            .multilineTextAlignment(.center).foregroundStyle(titleColor)
            .shadow(color: .black, radius: 3, y: 2).padding(10)
    }
}

private extension OutputSpec.Canvas {
    var pageName: String {
        switch self {
        case .original: tr("Original", "원본")
        case .portrait: tr("Vertical 9:16", "세로 9:16")
        case .square: tr("Square 1:1", "정사각 1:1")
        case .landscape: tr("Horizontal 16:9", "가로 16:9")
        case .fourFive: "4:5"
        case .threeFour: "3:4"
        }
    }
}
