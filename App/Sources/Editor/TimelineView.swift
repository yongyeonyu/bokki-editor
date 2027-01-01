import BOKKICore
import CoreMedia
import SwiftUI
import UIKit
import UIKit.UIGestureRecognizerSubclass

/// Where the drawing puts things. The timeline can be drawn whole (deleted cuts dimmed in place) or closed up
/// over the deleted stretches; every x in the timeline goes through here, so both come out of the same code.
struct TimelineProjection {
    let mapping: TimelineMapping
    /// Drawn seconds that sit under the playhead.
    let playhead: Double
    let width: Double
    let pps: Double

    init(mapping: TimelineMapping, playhead: Double, width: Double, pps: Double) {
        self.mapping = mapping
        self.playhead = playhead
        self.width = width
        self.pps = pps
    }

    var center: Double { width / 2 }

    /// x of a full-timeline second.
    func x(_ seconds: Double) -> Double { center + (mapping.display(seconds) - playhead) * pps }

    /// x of a second that is already on the drawn timeline (the ruler counts the edit, not the footage).
    func xDrawn(_ seconds: Double) -> Double { center + (seconds - playhead) * pps }

    /// How wide a stretch of the full timeline is drawn.
    func span(_ from: Double, to: Double) -> Double { (mapping.display(to) - mapping.display(from)) * pps }
}

/// Reused across playhead updates. Transitions and manual track placement can
/// overlap, so only a simple, ordered strip can be culled by its start times.
struct StripGeometry {
    let starts: [CMTime]
    let groups: [(lo: Double, hi: Double)]
    let sequential: Bool

    init(_ project: EditProject, starts: [CMTime]) {
        self.starts = starts
        sequential = !project.hasExplicitPlacement && project.cuts.allSatisfy { $0.transitionOut == nil }
        var spans: [UUID: (lo: Double, hi: Double, count: Int)] = [:]
        for (i, cut) in project.cuts.enumerated() {
            let lo = starts[i].seconds
            let hi = lo + cut.timelineDuration.seconds
            if let g = spans[cut.clipID] { spans[cut.clipID] = (min(g.lo, lo), max(g.hi, hi), g.count + 1) }
            else { spans[cut.clipID] = (lo, hi, 1) }
        }
        groups = spans.values.compactMap { $0.count > 1 ? ($0.lo, $0.hi) : nil }
    }

    func visible(_ p: TimelineProjection) -> Range<Int> {
        guard sequential, !starts.isEmpty, p.pps > 0 else { return starts.indices }
        func after(_ x: Double) -> Int {
            var lo = 0, hi = starts.count
            while lo < hi {
                let mid = (lo + hi) / 2
                if p.x(starts[mid].seconds) <= x { lo = mid + 1 } else { hi = mid }
            }
            return lo
        }
        // Include the preceding cut and one point of overscan at either edge.
        return max(0, after(-1) - 1)..<after(p.width + 1)
    }
}

/// One continuous strip of all cuts. The playhead stays in the middle; dragging moves the film under it.
/// Deleted cuts stay visible but dimmed — unless the timeline is set to close up over them, and then they take no room.
/// A waveform is drawn inside each cut.
struct TimelineView: View {
    let model: EditorModel
    /// The strip's height comes from the layout tokens, so the chrome above and below it stays in one scale; a wide
    /// window (iPad) uses the larger set (`BKMetrics.regular`).
    @Environment(\.bkMetrics) private var metrics
    var stripHeight: CGFloat { metrics.strip }
    /// Tapping a bow tie opens the dissolve sheet for that boundary.
    var onDissolve: ((EditorModel.DissolveSpot) -> Void)?

    @State private var touching = false
    /// Where the finger was last seen on the strip, and whether the drag is still alive: a drag the system cancels
    /// (a pinch taking over, a call, a sheet) never reports an end, so the touch is ended when this turns false.
    @State private var lastTouchX: Double = 0
    @GestureState private var stripDragAlive = false
    /// True after a cancelled drag was ended from `stripDragAlive`: an `onEnded` that still follows it is not a new tap.
    @State private var stripEndedByCancel = false
    /// What the raw touch probe needs to make a tap of a touch the strip's drag gesture never reported (not observed:
    /// writing to it must not redraw the timeline).
    @State private var rawStrip = RawStripTouch()
    /// The same for the lanes (subtitle, overlay, sound): their frames on screen and whether their drag gesture spoke.
    @State private var rawLanes = RawLaneTouch()
    @GestureState private var pressing = false
    @State private var zoomStart: Double?
    @State private var laneTouching = false
    @State private var laneEndedByCancel = false

    // Changes in tool ownership and empty lanes move the picture track.
    // Keep its drawing independent of those controls. SwiftUI still updates
    // the canvas when its size or any of the drawing inputs change.
    private struct PictureTrack: View {
        let model: EditorModel
        let preview: StripGeometry?

        var body: some View {
            let mapping = model.timelineMapping
            let playhead = mapping.display(model.time.seconds)
            let pps = model.pointsPerSecond
            let project = model.displayProject
            let strip = preview ?? model.stripGeometry
            let selected = model.selectedCutID
            let selectedGap = model.selectedGapCutID
            let dragMode = model.dragMode
            let armedEdge = model.armedHandle
            let thumbnails = model.thumbnails
            let peaks = model.peaks
            let kinds = model.cutKinds
            Canvas { context, size in
                let p = TimelineProjection(mapping: mapping, playhead: playhead, width: size.width, pps: pps)
                TimelineView.draw(&context, size: size, p: p, project: project, strip: strip,
                                  selected: selected, selectedGap: selectedGap, dragMode: dragMode,
                                  armedEdge: armedEdge, thumbnails: thumbnails, peaks: peaks, kinds: kinds)
            }
        }
    }

    var body: some View {
        let time = model.time
        let pps = model.pointsPerSecond
        let project = model.displayProject
        let preview = model.previewProject.map { StripGeometry($0, starts: $0.timelineStarts()) }
        let selected = model.selectedCutID
        let helpers = selected != nil
        // how the timeline is drawn: the deleted cuts in place, or closed up over them
        let mapping = model.timelineMapping

        GeometryReader { geo in
          let p = TimelineProjection(mapping: mapping, playhead: mapping.display(time.seconds), width: geo.size.width, pps: pps)
          VStack(spacing: 0) {
            ruler(p)
            // the dissolve and speed rows are only for a selected cut: the timeline stays plain until you need them
            // the rows keep their space when hidden, so selecting a cut does not shift the timeline and shrink the preview
            if helpers {
                bowTieRow(p)
                speedLane(p, project: project, strip: preview ?? model.stripGeometry, selected: selected)
            } else {
                Color.clear.frame(width: geo.size.width, height: Self.bowTieRowHeight + Self.speedLaneHeight)
            }
            // the + row of empty stretches sits on top of the overlay lanes
            if model.emptyRowCount(.overlay) > 0 { emptyPills(kind: .overlay, p) }
            ForEach((0..<model.laneCount(.overlay)).reversed(), id: \.self) { lane in
                ZStack(alignment: .topLeading) {
                    laneRow(kind: .overlay, lane: lane, p, project: project)
                    if lane == model.laneCount(.overlay) - 1 { emptyPills(kind: .overlay, p) }
                }
            }
            ZStack {
                PictureTrack(model: model, preview: preview)
                    .frame(width: geo.size.width, height: stripHeight)
            }
            .contentShape(Rectangle())
            .onAppear {
                model.viewportWidth = Double(geo.size.width)
                let raw = rawStrip
                let lanes = rawLanes
                RawTouchProbe.install(region: { lanes.frames.values.reduce(raw.frame) { $0.union($1.frame) } }, onDown: { [weak model] in
                    raw.pressSeen = false; raw.dragSeen = false; raw.madeTap = false; raw.serial &+= 1
                    lanes.seen = false; lanes.madeTap = false; lanes.serial &+= 1
                    model?.fingerDown()
                }, onUp: { [weak model] down, up, seconds in
                    // A tap on a lane piece its drag gesture never reported at all (test.md 2-13: `touches=D`, no `Lb`/`Le`;
                    // the finger was on the piece): made from the finger's own record, like the strip's below.
                    if let hit = lanes.frames.values.first(where: { $0.frame.contains(down) }), !raw.frame.contains(down) {
                        let serial = lanes.serial
                        guard seconds < 0.45, hypot(up.x - down.x, up.y - down.y) < TimelineInteraction.dragThreshold else { return }
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) {
                            guard let model, lanes.serial == serial, !lanes.seen else { return }
                            // only on a piece (an empty pill has its own gesture), and never through a sheet or alert on top
                            let x = Double(down.x - hit.frame.minX), at = model.geometry.seconds(forX: x)
                            guard model.laneItems(hit.kind).contains(where: { $0.lane == hit.lane && at >= $0.start && at <= $0.end }),
                                  UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }).flatMap(\.windows)
                                    .allSatisfy({ $0.rootViewController?.presentedViewController == nil }) else { return }
                            lanes.madeTap = true
                            model.touchLogMark("rawL")
                            model.laneTouchBegan(kind: hit.kind, lane: hit.lane, x: x)
                            model.laneTouchEnded()
                        }
                        return
                    }
                    // A tap the strip's long-press recognizer saw start but its drag gesture never reported, began or
                    // ended (test.md 2-2: `touches=D LPend`, no `B`, no `late`): the finger's own record is all there
                    // is, so the tap is made from it. Only on the film itself, and only once SwiftUI has had its turn.
                    let serial = raw.serial
                    guard raw.frame.contains(down), seconds < 0.45,
                          hypot(up.x - down.x, up.y - down.y) < TimelineInteraction.dragThreshold else { return }
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) {
                        guard let model, raw.serial == serial, raw.pressSeen, !raw.dragSeen else { return }
                        let x = Double(down.x - raw.frame.minX)
                        guard model.project.cutSpans(model.geometry).contains(where: { $0.contains(x) }) else { return }
                        raw.madeTap = true
                        model.touchLogMark("raw")
                        model.touchBegan(x: x)
                        model.touchEnded(x: x)
                    }
                })
            }
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { rawStrip.frame = $0 }
            .onChange(of: geo.size.width) { _, width in model.viewportWidth = Double(width) }
            .gesture(
                // One drag gesture feeds the touch state machine: scrub, trim a boundary, long-press to reorder, tap to select.
                DragGesture(minimumDistance: 0)
                    .updating($stripDragAlive) { _, alive, _ in alive = true }
                    .onChanged { value in
                        rawStrip.dragSeen = true
                        // the raw probe already made this touch a tap (SwiftUI reported it more than 0.12 s late): a
                        // second begin here would act on the cut the first tap just picked
                        guard !rawStrip.madeTap else { return }
                        if !touching { touching = true; stripEndedByCancel = false; model.touchBegan(x: Double(value.startLocation.x)) }
                        lastTouchX = Double(value.location.x)
                        model.touchMoved(x: lastTouchX)
                    }
                    .onEnded { value in
                        rawStrip.dragSeen = true
                        if !touching {
                            // The finger came and went before SwiftUI reported a change (a quick tap on a busy main
                            // thread): the end is all there is. It is still a tap, so begin and end it here; before
                            // this such a tap was dropped and the cut was not selected (test.md 2-2).
                            guard !stripEndedByCancel else { stripEndedByCancel = false; return }
                            guard !rawStrip.madeTap else { return }   // the raw probe already made this tap
                            model.touchLogMark("late")
                            model.touchBegan(x: Double(value.startLocation.x))
                        }
                        touching = false
                        model.touchEnded(x: Double(value.location.x))
                    }
            )
            .onChange(of: stripDragAlive) { _, alive in
                if !alive, touching { touching = false; stripEndedByCancel = true; model.touchEnded(x: lastTouchX) }
            }
            .simultaneousGesture(
                // Notices a resting finger even before it moves (the drag gesture above only starts with movement on a real screen).
                LongPressGesture(minimumDuration: 0.45, maximumDistance: TimelineInteraction.dragThreshold)
                    .updating($pressing) { _, state, _ in state = true }
                    .onEnded { _ in model.noteLongPress(true) }
            )
            .onChange(of: pressing) { _, isDown in if isDown { rawStrip.pressSeen = true; model.noteLongPress(false) } }   // every new touch starts unarmed; the recognizer's own state ends when it fires
            .accessibilityElement()
            .accessibilityIdentifier("timeline")
            .accessibilityLabel(tr("Timeline", "타임라인"))
            .accessibilityValue(model.accessibilitySummary)
            .accessibilityAdjustableAction { direction in model.stepFrame(direction == .increment ? 1 : -1) }
            .accessibilityAction(named: tr("Split", "분할")) { model.split() }
            .accessibilityAction(named: tr("Delete or restore cut", "컷 삭제/복원")) { model.toggleDeleteOfTarget() }
            ForEach(0..<model.laneCount(.audio), id: \.self) { lane in
                ZStack(alignment: .topLeading) {
                    laneRow(kind: .audio, lane: lane, p, project: project)
                    if lane == 0 { emptyPills(kind: .audio, p) }
                }
            }
            if model.emptyRowCount(.audio) > 0 { emptyPills(kind: .audio, p) }
            if model.laneCount(.subtitle) > 0 {
                ZStack(alignment: .topLeading) {
                    laneRow(kind: .subtitle, lane: 0, p, project: project)
                    emptyPills(kind: .subtitle, p)
                }
            }
            if model.emptyRowCount(.subtitle) > 0 { emptyPills(kind: .subtitle, p) }
          }
          .overlay(alignment: .top) {
              // the playhead runs through every row, ruler to the last lane
              Capsule().fill(Color.white).frame(width: 3)
                  .overlay(Capsule().stroke(Color.black.opacity(0.35), lineWidth: 0.5))
                  .shadow(color: .black.opacity(0.25), radius: 1.5)
                  .allowsHitTesting(false)
          }
          .overlay(alignment: .topLeading) {
              // the line a dragged piece sticks to
              if let stick = model.snapIndicator {
                  Rectangle().fill(EditorInk.paper).frame(width: 1.5)
                      .offset(x: p.x(stick) - 0.75)
                      .allowsHitTesting(false)
              }
          }
        }
        .frame(height: totalHeight())
        // pinch anywhere on the timeline zooms it
        .simultaneousGesture(
            MagnifyGesture()
                .onChanged { value in
                    if zoomStart == nil { zoomStart = model.pointsPerSecond }
                    model.zoom(to: zoomStart! * Double(value.magnification))
                }
                .onEnded { _ in zoomStart = nil }
        )
    }

    static let rulerHeight: CGFloat = BKLayout.ruler

    /// Time ruler: ticks and m:ss labels that follow the zoom (about 60 points between labels). The ticks stand on the
    /// drawn timeline and the labels count the edit, so with the deleted cuts closed up they simply count the drawn
    /// seconds — and with them in place the deleted stretch carries dimmed ticks but no label.
    private func ruler(_ p: TimelineProjection) -> some View {
        let project = model.project
        let strip = model.stripGeometry
        let kept = model.rulerRanges
        let clock = model.playbackIndex
        func isKept(_ t: Double) -> Bool {
            var lo = 0, hi = kept.count
            while lo < hi {
                let mid = (lo + hi) / 2
                if kept[mid].upperBound < t - 0.0005 { lo = mid + 1 } else { hi = mid }
            }
            return lo < kept.count && kept[lo].lowerBound <= t + 0.0005
        }
        let grids = model.grids
        return Canvas { context, size in
            // One short line per real frame of the footage under the ruler, once frames are at least 8 pt apart
            // (FINALiER's TimelineRulerTickPolicy). The frames come from each video's own frame grid, so every cut
            // shows its own rate (24/30/60, variable) and the lines sit exactly where the playhead and handles snap.
            let frameTicks = Self.drawFrameTicks(&context, size: size, p: p, project: project, strip: strip, grids: grids)
            let steps: [Double] = [0.1, 0.2, 0.5, 1, 2, 5, 10, 15, 30, 60, 120, 300, 600]
            let major = steps.first { $0 * p.pps >= 60 } ?? 600
            let minor = major / 5
            let center = size.width / 2
            let first = max(0, ((p.playhead - Double(center) / p.pps) / minor).rounded(.down))
            var drawn = first * minor
            let end = p.playhead + Double(center) / p.pps
            while drawn <= end {
                let x = p.xDrawn(drawn)
                let t = p.mapping.timeline(drawn)
                let isMajor = abs(drawn / major - (drawn / major).rounded()) < 0.001
                let shown = isKept(t)
                // with frame lines on, the in-between ticks would only crowd them
                if frameTicks && !isMajor { drawn += minor; continue }
                context.fill(Path(CGRect(x: x - 0.4, y: size.height - (isMajor ? 8 : 4), width: 0.8, height: isMajor ? 8 : 4)),
                             with: .color(.secondary.opacity((isMajor ? 0.8 : 0.45) * (shown ? 1 : 0.35))))
                if isMajor && shown {
                    let edit = clock.keptTime(forTimeline: CMTime(seconds: t, preferredTimescale: 600)).seconds
                    let whole = Int(edit.rounded()), label = major < 1 ? String(format: "%d:%04.1f", Int(edit) / 60, edit.truncatingRemainder(dividingBy: 60)) : String(format: "%d:%02d", whole / 60, whole % 60)
                    context.draw(Text(label).font(.system(size: 10, design: .monospaced)).foregroundColor(.secondary), at: CGPoint(x: x + 3, y: 6), anchor: .leading)
                }
                drawn += minor
            }
        }
        .frame(width: p.width, height: Self.rulerHeight)
        .contentShape(Rectangle())
        .gesture(
            DragGesture(minimumDistance: 0)
                .updating($rulerDragAlive) { _, alive, _ in alive = true }
                .onChanged { value in
                    if !rulerTouching { rulerTouching = true; model.rulerTouchBegan(x: Double(value.startLocation.x)) }
                    model.laneTouchMoved(x: Double(value.location.x))
                }
                .onEnded { _ in guard rulerTouching else { return }; rulerTouching = false; model.laneTouchEnded() }
        )
        // a cancelled drag never reports an end (see `stripDragAlive`)
        .onChange(of: rulerDragAlive) { _, alive in if !alive, rulerTouching { rulerTouching = false; model.laneTouchEnded() } }
    }
    /// Draws the frame lines at the bottom of the ruler; true when any were drawn.
    static func drawFrameTicks(_ context: inout GraphicsContext, size: CGSize, p: TimelineProjection, project: EditProject,
                               strip: StripGeometry, grids: [UUID: FrameGrid]) -> Bool {
        let starts = strip.starts
        var drew = false
        for i in strip.visible(p) {
            let cut = project.cuts[i]
            guard let grid = grids[cut.clipID], grid.times.count > 1, cut.speed > 0 else { continue }
            let span = cut.end.seconds - cut.start.seconds
            let frame = (grid.times.last!.seconds - grid.times.first!.seconds) / Double(grid.times.count - 1)
            guard span > 0, frame > 0, frame / cut.playbackRatio * p.pps >= 8 else { continue }
            let t0 = starts[i].seconds
            let x0 = p.x(t0), x1 = p.x(t0 + cut.timelineDuration.seconds)
            guard x1 >= 0, x0 <= Double(size.width), x1 - x0 > 0.5 else { continue }
            // the first frame on screen: binary search the grid for the source time at the left edge
            let firstSource = CMTime(seconds: cut.start.seconds + max(0, -x0) / (x1 - x0) * span, preferredTimescale: 600)
            var lo = 0, hi = grid.times.count
            while lo < hi { let mid = (lo + hi) / 2; if grid.times[mid] < firstSource { lo = mid + 1 } else { hi = mid } }
            let shade = Color.secondary.opacity(cut.isDeleted ? 0.2 : 0.55)
            var path = Path()
            for k in lo..<grid.times.count {
                let source = grid.times[k].seconds
                guard source < cut.end.seconds else { break }
                let x = x0 + (source - cut.start.seconds) / span * (x1 - x0)
                guard x <= Double(size.width) else { break }
                path.addRect(CGRect(x: x - 0.3, y: Double(size.height) - 3, width: 0.6, height: 3))
            }
            context.fill(path, with: .color(shade))
            drew = true
        }
        return drew
    }

    @State private var rulerTouching = false
    @GestureState private var rulerDragAlive = false
    @GestureState private var laneDragAlive = false
    @State private var emptyMoving = false

    var overlayLaneHeight: CGFloat { metrics.laneOverlay }
    var audioLaneHeight: CGFloat { metrics.laneSound }
    var subtitleLaneHeight: CGFloat { metrics.laneText }

    func laneHeight(_ kind: LaneKind) -> CGFloat {
        switch kind { case .overlay: overlayLaneHeight; case .audio: audioLaneHeight; case .subtitle: subtitleLaneHeight }
    }

    /// Everything the timeline stacks: the helper rows (only for a selected cut), up to 3 lanes of overlays above the strip,
    /// the strip, and below it up to 3 lanes of sound and 1 of subtitles.
    private func totalHeight() -> CGFloat {
        var h = stripHeight + 12 + Self.rulerHeight + Self.bowTieRowHeight + Self.speedLaneHeight
        h += CGFloat(model.laneCount(.overlay) + model.emptyRowCount(.overlay)) * overlayLaneHeight
        h += CGFloat(model.laneCount(.audio) + model.emptyRowCount(.audio)) * audioLaneHeight
        h += CGFloat(model.laneCount(.subtitle) + model.emptyRowCount(.subtitle)) * subtitleLaneHeight
        return h
    }

    /// The + pills of a kind: one for each empty stretch, left-aligned where it starts. They sit on the kind's lane (or on
    /// their own line while the kind has no lane). Each pill takes its own touches: a tap inserts that stretch, a sideways drag
    /// moves the timeline first, as the strip does.
    private func emptyPills(kind: LaneKind, _ p: TimelineProjection) -> some View {
        let height = laneHeight(kind)
        let symbol: String = switch kind { case .overlay: "square.on.square"; case .audio: "music.note"; case .subtitle: "textformat" }
        let rowLabel: String = switch kind { case .overlay: tr("Overlay", "오버레이"); case .audio: tr("Music", "음악"); case .subtitle: tr("Subtitle", "자막") }
        let name: String = switch kind {
        case .overlay: tr("Add overlay here", "여기에 오버레이 추가")
        case .audio: tr("Add sound here", "여기에 소리 추가")
        case .subtitle: tr("Add subtitle here", "여기에 자막 추가")
        }
        let held = model.selectedHandles(kind)
        return ZStack(alignment: .topLeading) {
            ForEach(model.owns(kind) ? model.emptyGaps(kind) : []) { gap in
                let chosen = model.selectedEmpty.map { $0.kind == kind && abs($0.start - gap.start) < 0.0005 } ?? false
                let x0 = p.x(gap.start)
                let w = p.span(gap.start, to: gap.start + gap.length)
                if x0 + w >= 0, x0 <= p.width, w >= 6 {
                    HStack(spacing: 5) {
                        Image(systemName: "plus").font(.system(size: 10, weight: .bold))
                        if w > 60 { Image(systemName: symbol).font(.system(size: 10, weight: .semibold)) }
                        // wide enough: the row says what it takes, in the tool's own word
                        if w > 130 {
                            // picked: the pill itself says the next tap adds (test.md 2-9 (f))
                            Text(chosen ? tr("Tap again to add", "한 번 더 누르면 추가") : rowLabel)
                                .font(.system(size: 10, weight: .semibold)).lineLimit(1).fixedSize()
                        }
                    }
                    .foregroundStyle(.white.opacity(chosen ? 1 : 0.8))
                    .padding(.leading, 6)
                    .frame(width: max(w - 1.5, 4), height: height - 6, alignment: .leading)
                    .background(Color.white.opacity(chosen ? 0.16 : 0.08), in: RoundedRectangle(cornerRadius: BKRadius.sm))
                    .overlay(RoundedRectangle(cornerRadius: BKRadius.sm).strokeBorder(chosen ? EditorInk.accent : Color.white.opacity(0.35),
                                                                            style: StrokeStyle(lineWidth: chosen ? 2 : 1, dash: chosen ? [] : [4, 3])))
                    // the outer half of a selected piece's handle lies on the pill beside it: that part is the handle's
                    .contentShape(SideInset(left: held.map { abs($0.end - gap.start) < 0.01 ? min($0.grab, w / 2) : 0 } ?? 0,
                                            right: held.map { abs($0.start - gap.start - gap.length) < 0.01 ? min($0.grab, w / 2) : 0 } ?? 0))
                    .gesture(
                        DragGesture(minimumDistance: 0)
                            .onChanged { value in
                                rawLanes.seen = true
                                // a short press is a tap; only a sideways move begins a timeline move
                                if !emptyMoving && abs(value.translation.width) > 6 {
                                    emptyMoving = true
                                    model.touchBegan(x: Double(x0 + value.startLocation.x))
                                }
                                if emptyMoving { model.touchMoved(x: Double(x0 + value.location.x)) }
                            }
                            .onEnded { value in
                                rawLanes.seen = true
                                if emptyMoving { model.touchEnded(x: Double(x0 + value.location.x)) }
                                else { model.tapEmptySegment(kind, gap: gap) }
                                emptyMoving = false
                            }
                    )
                    .offset(x: x0, y: 3)
                    // One element with a name and an action of its own: the pill is the only way into an empty stretch, and
                    // the drag that scrubs the timeline is nothing VoiceOver can drive. (Without this the pill is a bare
                    // shape — no label, no activation — so both VoiceOver and the UI tests were blind to it.)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(name)
                    .accessibilityAddTraits(chosen ? [.isButton, .isSelected] : .isButton)
                    .accessibilityHint(chosen ? tr("Tap again to add", "한 번 더 탭하면 추가합니다") : tr("Select empty section", "빈 구간 선택"))
                    .accessibilityAction { model.tapEmptySegment(kind, gap: gap) }
                    .accessibilityIdentifier("emptySegment-\(kind)")
                }
            }
        }
        .frame(width: p.width, height: height, alignment: .topLeading)
    }

    /// One lane of a kind of layer: blocks at their place on the timeline. Tap to select, drag to move, drag an end of the selected one to trim.
    private func laneRow(kind: LaneKind, lane: Int, _ p: TimelineProjection, project: EditProject) -> some View {
        let items = model.laneItems(kind).filter { $0.lane == lane }
        let selected = model.selectedLayer
        let peaks = model.peaks
        let thumbnails = model.thumbnails
        // deleted footage: the part of a layer over it is skipped in the output, so it is drawn hatched
        let deleted = model.deletedRanges
        return Canvas { context, size in
            for item in items {
                let x0 = p.x(item.start)
                let w = p.span(item.start, to: item.end)
                guard x0 + w >= 0, x0 <= size.width, w > 0.5 else { continue }
                let rect = CGRect(x: x0, y: 3, width: w, height: size.height - 6).insetBy(dx: 0.75, dy: 0)
                let path = Path(roundedRect: rect, cornerRadius: 5)
                let isSelected = selected?.kind == kind && selected?.id == item.id
                let isImage = kind == .overlay && (project.overlayList.first { $0.id == item.id }.flatMap { project.clip($0.clipID) }?.isImage ?? false)
                let isEffect = kind == .audio && project.audioList.first { $0.id == item.id }?.resolvedKind == .effect
                let base = Color(white: kind == .audio ? 0.32 : 0.46)
                context.fill(path, with: .color(base.opacity(kind == .audio ? 0.9 : (isSelected ? 0.6 : 0.42))))
                if kind == .overlay, !isImage, let overlay = project.overlayList.first(where: { $0.id == item.id }), let clip = project.clip(overlay.clipID),
                   let set = thumbnails[clip.id], !set.images.isEmpty {
                    context.drawLayer { layer in
                        layer.clip(to: path)
                        let aspect = clip.pixelHeight > 0 ? CGFloat(clip.pixelWidth) / CGFloat(clip.pixelHeight) : 0.6
                        let tileWidth = max(rect.height * min(max(aspect, 0.4), 2.0), 12)
                        let first = max(0, Int(floor((0 - rect.minX) / tileWidth)))
                        let last = min(Int(ceil(rect.width / tileWidth)), Int(ceil((size.width - rect.minX) / tileWidth)))
                        if first < last {
                            for k in first..<last {
                                let tile = CGRect(x: rect.minX + CGFloat(k) * tileWidth, y: rect.minY, width: tileWidth, height: rect.height)
                                let sourceSeconds = overlay.start.seconds + (Double(k) + 0.5) * Double(tileWidth) / p.pps
                                let index = min(max(Int(sourceSeconds / max(clip.duration.seconds, 0.01) * Double(set.images.count)), 0), set.images.count - 1)
                                guard let image = Self.nearestImage(set.images, around: index) else { continue }
                                layer.drawLayer { tl in
                                    tl.clip(to: Path(tile))
                                    let scale = max(tile.width / image.size.width, tile.height / image.size.height)
                                    tl.draw(Image(uiImage: image), in: CGRect(x: tile.midX - image.size.width * scale / 2, y: tile.midY - image.size.height * scale / 2, width: image.size.width * scale, height: image.size.height * scale))
                                }
                            }
                        }
                        layer.fill(path, with: .color(Color.black.opacity(0.18)))
                    }
                }
                if kind == .audio, let clip = project.audioList.first(where: { $0.id == item.id }) {
                    Self.drawSoundWaveform(&context, clip: clip, rect: rect, pps: p.pps, canvasWidth: size.width, peaks: peaks[clip.clipID ?? clip.id])
                }
                for gone in deleted {
                    let gx0 = max(p.x(max(gone.start, item.start)), rect.minX), gx1 = min(p.x(min(gone.end, item.end)), rect.maxX)
                    guard gx1 - gx0 > 1 else { continue }
                    let hole = CGRect(x: gx0, y: rect.minY, width: gx1 - gx0, height: rect.height)
                    context.drawLayer { layer in
                        layer.clip(to: Path(hole))
                        layer.fill(Path(hole), with: .color(.black.opacity(0.55)))
                        let stripe = Path { p in
                            var x = hole.minX - hole.height
                            while x < hole.maxX { p.move(to: CGPoint(x: x, y: hole.maxY)); p.addLine(to: CGPoint(x: x + hole.height, y: hole.minY)); x += 8 }
                        }
                        layer.stroke(stripe, with: .color(.white.opacity(0.35)), lineWidth: 1)
                    }
                }
                context.stroke(path, with: .color(isSelected ? EditorInk.accent : base.opacity(0.95)), lineWidth: isSelected ? 2.5 : 1.2)
                if rect.width > 30 {
                    // the name stays inside its piece: a long one starts at the left edge and is cut off at the right,
                    // instead of spilling over the empty-lane pills beside it
                    let label = context.resolve(Text(kind == .audio ? (isEffect ? "✦ " : "♪ ") + item.label : item.label).font(.system(size: 11, weight: .semibold)).foregroundColor(.white))
                    let inner = rect.insetBy(dx: 5, dy: 0)
                    let fits = label.measure(in: CGSize(width: .greatestFiniteMagnitude, height: rect.height)).width <= inner.width
                    let y = kind == .audio ? rect.minY + 8 : rect.midY
                    context.drawLayer { layer in
                        layer.clip(to: Path(inner))
                        if fits { layer.draw(label, at: CGPoint(x: rect.midX, y: y)) }
                        else {
                            // one line, ending in an ellipsis: clipped mid-letter, "Subtitle" read as "Sub'"
                            let line = label.measure(in: CGSize(width: CGFloat.greatestFiniteMagnitude, height: rect.height)).height
                            layer.draw(label, in: CGRect(x: inner.minX, y: y - line / 2, width: inner.width, height: line))
                        }
                    }
                }
                if isSelected {
                    // the handles are as wide as the grab zone that trims (a third of a short piece), so what looks grabbable is
                    for edge in [rect.minX, rect.maxX] {
                        let wide = min(12, max(rect.width / 3, 6))
                        let handle = CGRect(x: edge - wide / 2, y: rect.minY + 2, width: wide, height: rect.height - 4)
                        context.fill(Path(roundedRect: handle, cornerRadius: 3), with: .color(EditorInk.accent))
                        context.fill(Path(CGRect(x: edge - 0.75, y: rect.minY + 8, width: 1.5, height: rect.height - 16)), with: .color(.black.opacity(0.35)))
                    }
                }
            }
        }
        .frame(width: p.width, height: laneHeight(kind))
        .contentShape(Rectangle())
        .gesture(
            DragGesture(minimumDistance: 0)
                .updating($laneDragAlive) { _, alive, _ in alive = true }
                .onChanged { value in
                    rawLanes.seen = true
                    guard !rawLanes.madeTap else { return }   // the raw probe already made this tap
                    if !laneTouching { laneTouching = true; laneEndedByCancel = false; model.touchLogMark("Lb"); model.laneTouchBegan(kind: kind, lane: lane, x: Double(value.startLocation.x)) }
                    model.laneTouchMoved(x: Double(value.location.x))
                }
                .onEnded { value in
                    rawLanes.seen = true
                    guard !rawLanes.madeTap else { laneTouching = false; return }
                    model.touchLogMark(laneTouching ? "Le" : laneEndedByCancel ? "Lec" : "Le0")
                    if !laneTouching {
                        // a tap that ended before any change was reported is still a tap (see the strip's gesture)
                        guard !laneEndedByCancel else { laneEndedByCancel = false; return }
                        model.laneTouchBegan(kind: kind, lane: lane, x: Double(value.startLocation.x))
                    }
                    laneTouching = false
                    model.laneTouchEnded()
                }
        )
        // a cancelled drag never reports an end (see `stripDragAlive`)
        .onChange(of: laneDragAlive) { _, alive in if !alive, laneTouching { model.touchLogMark("Lc"); laneTouching = false; laneEndedByCancel = true; model.laneTouchEnded() } }
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { rawLanes.frames["\(kind)-\(lane)"] = (kind, lane, $0) }
        .onDisappear { rawLanes.frames["\(kind)-\(lane)"] = nil }
        .accessibilityIdentifier("lane-\(kind)-\(lane)")
    }

    /// White bars of the sound's level over the blue block.
    private static func drawSoundWaveform(_ context: inout GraphicsContext, clip: AudioClip, rect: CGRect, pps: Double, canvasWidth: CGFloat, peaks: [Float]?) {
        guard let peaks, !peaks.isEmpty else { return }
        let perSecond = Double(Waveform.bucketsPerSecond)
        let mid = rect.midY + 3, maxBar = rect.height - 14
        var path = Path()
        var x = max(rect.minX, 0)
        let end = min(rect.maxX, canvasWidth)
        while x < end {
            let t0 = clip.start.seconds + Double(x - rect.minX) / pps
            let t1 = t0 + 2 / pps
            let i0 = min(max(Int(t0 * perSecond), 0), peaks.count - 1), i1 = min(max(Int(t1 * perSecond), i0), peaks.count - 1)
            var amp: Float = 0
            for i in i0...i1 { amp = max(amp, peaks[i]) }
            let h = max(1.5, min(CGFloat(Waveform.level(amp, gain: clip.volume)), 1) * maxBar)
            path.addRect(CGRect(x: x, y: mid - h / 2, width: 1.4, height: h))
            x += 2
        }
        context.fill(path, with: .color(.white.opacity(0.95)))
    }

    static let bowTieRowHeight: CGFloat = 18
    static let speedLaneHeight: CGFloat = 26

    /// A step graph of each cut's speed (1× on the middle line, faster above, slower below, log scale). Dragging up or
    /// down on a cut changes its speed in the usual steps; the timeline below follows live.
    @State private var speedDragging = false
    private func speedLane(_ p: TimelineProjection, project: EditProject, strip: StripGeometry, selected: UUID?) -> some View {
        let label = model.speedDragLabel
        return ZStack {
            Canvas { context, size in
                let mid = size.height / 2
                context.stroke(Path { $0.move(to: CGPoint(x: 0, y: mid)); $0.addLine(to: CGPoint(x: size.width, y: mid)) },
                               with: .color(.secondary.opacity(0.35)), style: StrokeStyle(lineWidth: 1, dash: [3, 3]))
                for index in strip.visible(p) {
                    let cut = project.cuts[index]
                    let start = strip.starts[index].seconds
                    let x0 = p.x(start)
                    let w = p.span(start, to: start + cut.timelineDuration.seconds)
                    guard x0 + w >= 0, x0 <= size.width, w > 0.5, !cut.isDeleted else { continue }
                    // log2: 16× is the top, 0.25× the bottom, 1× the middle line
                    let level = log2(cut.speed) / 4                                   // -1 ... 1
                    let y = mid - CGFloat(level) * (size.height / 2 - 3)
                    let bar = CGRect(x: max(x0, 0) + 0.75, y: min(y, mid), width: min(x0 + w, size.width) - max(x0, 0) - 1.5, height: abs(y - mid))
                    let tint: Color = cut.speed == 1 ? .secondary.opacity(0.35) : EditorInk.muted
                    if bar.height > 0.5 { context.fill(Path(bar), with: .color(tint.opacity(0.35))) }
                    context.stroke(Path { $0.move(to: CGPoint(x: bar.minX, y: y)); $0.addLine(to: CGPoint(x: bar.maxX, y: y)) },
                                   with: .color(cut.id == selected ? EditorInk.accent : tint), lineWidth: cut.id == selected ? 2.5 : 1.5)
                    // the line alone says nothing to someone who has not met it: the selected cut and any changed one carry their speed
                    if cut.id == selected || cut.speed != 1, bar.width > 34 {
                        let value = cut.speed == cut.speed.rounded() ? String(Int(cut.speed)) : String(format: "%.2g", cut.speed)
                        context.draw(Text(Image(systemName: "gauge.with.needle")).font(.system(size: 9, weight: .semibold)).foregroundColor(cut.id == selected ? EditorInk.accent : EditorInk.muted)
                                     + Text(" \(value)×").font(.system(size: 10, weight: .semibold).monospacedDigit()).foregroundColor(cut.id == selected ? EditorInk.accent : EditorInk.muted),
                                     at: CGPoint(x: bar.minX + 4, y: y < mid ? y + 7 : y - 7), anchor: .leading)
                    }
                }
            }
            if let label {
                Text(label).font(.system(size: 12, weight: .bold)).foregroundStyle(.white)
                    .padding(.horizontal, 8).padding(.vertical, 3).background(EditorInk.muted, in: Capsule())
                    .position(x: p.width / 2, y: -8)
            }
        }
        .frame(width: p.width, height: Self.speedLaneHeight)
        .contentShape(Rectangle())
        .gesture(
            DragGesture(minimumDistance: 4)
                .onChanged { value in
                    if !speedDragging {
                        guard abs(value.translation.height) > abs(value.translation.width) else { return }
                        speedDragging = true
                        model.speedDragBegan(atTimeline: CMTime(seconds: model.geometry.seconds(forX: Double(value.startLocation.x)), preferredTimescale: 600))
                    }
                    model.speedDragMoved(dy: Double(value.translation.height))
                }
                .onEnded { _ in
                    if speedDragging { model.speedDragEnded() }
                    speedDragging = false
                }
        )
        .accessibilityElement()
        .accessibilityIdentifier("speedLane")
        .accessibilityLabel(tr("Speed", "속도"))
    }

    /// Bow ties above the strip: one per boundary where a dissolve can sit (in the middle of a deleted gap when there is one).
    private func bowTieRow(_ p: TimelineProjection) -> some View {
        return ZStack {
            ForEach(model.dissolveSpots) { spot in
                let x = p.x(spot.seconds)
                if x > -20, x < p.width + 20 {
                    Button { onDissolve?(spot) } label: {
                        HStack(spacing: 3) {
                            BowTie()
                                .fill(spot.active != nil ? EditorInk.muted : Color.secondary.opacity(0.7))
                                .frame(width: 18, height: 12)
                            if let active = spot.active {
                                Text(String(format: "%.1fs", active)).font(.system(size: 9, weight: .bold)).foregroundStyle(EditorInk.muted)
                            }
                        }
                        .padding(.horizontal, 6).padding(.vertical, 4)
                        .background(.regularMaterial, in: Capsule())
                        .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                    .position(x: x, y: Self.bowTieRowHeight / 2)
                    .accessibilityLabel(spot.active != nil ? tr("Dissolve, \(spot.active!) seconds", "디졸브 \(spot.active!)초") : tr("Add dissolve", "디졸브 추가"))
                    .accessibilityIdentifier("dissolveSpot")
                }
            }
        }
        .frame(width: p.width, height: Self.bowTieRowHeight)
    }

    // MARK: - Drawing

    /// Empty stretches: a dashed outline with a short label, filled when selected (tap one to delete it).
    private static func drawGaps(_ context: inout GraphicsContext, p: TimelineProjection, project: EditProject,
                                 selectedGap: UUID?, originY: CGFloat, height: CGFloat) {
        guard project.hasExplicitPlacement else { return }
        for place in project.placements() {
            guard let gap = project.cuts[place.cutIndex].gapBefore, gap.seconds > 0 else { continue }
            let start = place.start.seconds - gap.seconds
            let x0 = p.x(start)
            let width = p.span(start, to: place.start.seconds)
            guard x0 + width >= 0, x0 <= p.width, width > 0.5 else { continue }
            let rect = CGRect(x: x0, y: originY, width: width, height: height).insetBy(dx: 0.75, dy: 0)
            let path = Path(roundedRect: rect, cornerRadius: 4)
            let isSelected = project.cuts[place.cutIndex].id == selectedGap
            context.fill(path, with: .color(isSelected ? EditorInk.accent.opacity(0.22) : Color.black.opacity(0.18)))
            context.stroke(path, with: .color(isSelected ? EditorInk.accent : Color.secondary.opacity(0.7)), style: StrokeStyle(lineWidth: isSelected ? 2.5 : 1.2, dash: [5, 4]))
            if rect.width > 34 {
                context.draw(Text(String(format: "%.1fs", gap.seconds)).font(.system(size: 12, weight: .semibold)).foregroundColor(.secondary), at: CGPoint(x: rect.midX, y: rect.midY))
            }
        }
    }

    /// A thin blue line under the strip that joins all the pieces of one video file, from the first piece to the last.
    /// Drawn only for a video that was cut into more than one piece.
    static func drawSourceGroups(_ context: inout GraphicsContext, p: TimelineProjection, strip: StripGeometry, originY: CGFloat, height: CGFloat) {
        let y = originY + height + 4
        for g in strip.groups {
            let x0 = p.x(g.lo), x1 = p.x(g.hi)
            guard x1 >= 0, x0 <= p.width else { continue }
            context.stroke(Path { p in p.move(to: CGPoint(x: x0, y: y)); p.addLine(to: CGPoint(x: x1, y: y)) }, with: .color(EditorInk.muted.opacity(0.5)), lineWidth: 1)
        }
    }

    static func draw(
        _ context: inout GraphicsContext, size: CGSize, p: TimelineProjection, project: EditProject,
        strip: StripGeometry, selected: UUID?, selectedGap: UUID? = nil, dragMode: TimelineInteraction.Mode, armedEdge: EditProject.Edge? = nil, thumbnails: [UUID: ThumbnailSet], peaks: [UUID: [Float]],
        kinds: [UUID: CutExporter.SegmentKind] = [:]
    ) {
        let starts = strip.starts
        let h = size.height      // the canvas is exactly the strip's height (`stripHeight`)
        let originY = (size.height - h) / 2
        drawGaps(&context, p: p, project: project, selectedGap: selectedGap, originY: originY, height: h)
        drawSourceGroups(&context, p: p, strip: strip, originY: originY, height: h)
        var selectedOutlines: [CGRect] = []
        for index in strip.visible(p) {
            let cut = project.cuts[index]
            let start = starts[index].seconds
            let startX = p.x(start)
            let width = p.span(start, to: start + cut.timelineDuration.seconds)
            // a deleted cut is zero wide once the timeline closes up over it, so it drops out here on its own
            guard startX + width >= 0, startX <= size.width, width > 0.5 else { continue }
            guard let clip = project.clip(cut.clipID) else { continue }

            let rect = CGRect(x: startX, y: originY, width: width, height: h)
            // a curve-speed run is drawn as one piece: each of its pieces fills its part of the run's rounded outline
            let run = cut.speedGroup != nil ? project.speedGroupRange(ofCut: cut.id) : nil
            let outline: CGRect = {
                guard let run, run.count > 1 else { return rect.insetBy(dx: 0.75, dy: 0) }
                let lo = starts[run.lowerBound].seconds
                let hi = starts[run.upperBound].seconds + project.cuts[run.upperBound].timelineDuration.seconds
                return CGRect(x: p.x(lo), y: originY, width: p.span(lo, to: hi), height: h).insetBy(dx: 0.75, dy: 0)
            }()
            let inner = run.map { $0.count > 1 } == true ? rect : rect.insetBy(dx: 0.75, dy: 0)
            let path = Path(roundedRect: outline, cornerRadius: 4)

            // A context copy scopes clipping without allocating a compositing
            // layer for each visible cut and each thumbnail inside it.
            do {
                var layer = context
                layer.clip(to: path)
                layer.fill(Path(inner), with: .color(Color(.tertiarySystemFill)))
                drawThumbnails(&layer, cut: cut, clip: clip, rect: rect, pps: p.pps, canvasWidth: size.width, set: thumbnails[clip.id])
                drawWaveform(&layer, cut: cut, rect: rect, pps: p.pps, canvasWidth: size.width, peaks: peaks[clip.id])
                if cut.isDeleted {
                    layer.fill(Path(inner), with: .color(Color(.systemBackground).opacity(0.74)))
                    let stripe = Path { p in
                        // Keep the hatch phase stable while skipping stripes outside the viewport.
                        let first = inner.minX - h
                        var x = first + max(0, floor((-h - first) / 10)) * 10
                        while x < min(inner.maxX, size.width) { p.move(to: CGPoint(x: x, y: inner.maxY)); p.addLine(to: CGPoint(x: x + h, y: inner.minY)); x += 10 }
                    }
                    layer.stroke(stripe, with: .color(Color.secondary.opacity(0.4)), lineWidth: 1)
                    if inner.width > 26 {
                        layer.draw(Text(Image(systemName: "trash.slash")).font(.system(size: 15)).foregroundColor(.secondary), at: CGPoint(x: inner.midX, y: inner.midY))
                    }
                }
            }

            // a deleted cut keeps a visible edge, so where the kept footage stops and the deleted starts (and back) is clear
            if cut.isDeleted {
                context.stroke(path, with: .color(Color.secondary.opacity(0.9)), style: StrokeStyle(lineWidth: 1.5, dash: [4, 3]))
            }
            if !cut.isDeleted, let kind = kinds[cut.id] { drawKindLine(&context, kind: kind, rect: inner, pps: p.pps) }
            if let run, run.count > 1 {
                if index == run.lowerBound, !cut.isDeleted { drawCurveBadge(&context, rect: outline) }
            } else if cut.needsRender && !cut.isDeleted { drawAdjustBadge(&context, cut: cut, rect: inner, canvasWidth: size.width) }

            let isSelected = cut.id == selected || (run != nil && run!.count > 1 && selected.flatMap { id in project.cuts[run!].first { $0.id == id } } != nil)
            // a run's outline and handles are drawn once, with its first piece, and after every cut: a transition makes
            // the next cut start early, so drawn in place the box's right edge and handle would sit under that cut
            if isSelected, run == nil || run!.count == 1 || index == run!.lowerBound { selectedOutlines.append(outline) }
        }
        for outline in selectedOutlines {
            let inner = outline
            var lifted = false
            // a selected (tapped) handle is drawn like one being dragged: white and larger
            var activeEdge: EditProject.Edge? = armedEdge
            if case .reorder = dragMode { lifted = true; activeEdge = nil }
            if case .trim(_, let edge, _) = dragMode { activeEdge = edge }
            let color: Color = EditorInk.accent
            context.stroke(Path(roundedRect: inner.insetBy(dx: 1.5, dy: 1.5), cornerRadius: 4), with: .color(color), lineWidth: lifted ? 4 : 3)
            for (edge, x) in [(EditProject.Edge.start, inner.minX + 1.5), (.end, inner.maxX - 1.5)] {
                let active = activeEdge == edge
                let size = CGSize(width: active ? 10 : 6, height: active ? 34 : 22)
                let handle = Path(roundedRect: CGRect(x: x - size.width / 2, y: originY + h / 2 - size.height / 2, width: size.width, height: size.height), cornerRadius: 3)
                context.fill(handle, with: .color(active ? .white : color))
                if active { context.stroke(handle, with: .color(.black.opacity(0.4)), lineWidth: 0.5) }
            }
        }
    }

    /// Line patterns keep the export plan readable without colour.
    private static func drawKindLine(_ context: inout GraphicsContext, kind: CutExporter.SegmentKind, rect: CGRect, pps: Double) {
        let width = rect.width - 4
        guard width > 0 else { return }
        let x = rect.minX + 2, y = rect.maxY - 2
        func mark(_ ctx: inout GraphicsContext, _ length: CGFloat, offset: CGFloat = 0, dashed: Bool = false) {
            guard length > 0 else { return }
            let line = Path { path in
                path.move(to: CGPoint(x: x + offset, y: y))
                path.addLine(to: CGPoint(x: x + offset + length, y: y))
            }
            ctx.stroke(line, with: .color(dashed ? EditorInk.accent : EditorInk.paper),
                       style: StrokeStyle(lineWidth: 2, dash: dashed ? [3, 2] : []))
        }
        switch kind {
        case .exact: mark(&context, width)
        case .partial(let seconds):
            let head = min(max(CGFloat(seconds * pps), 4), width)
            mark(&context, head, dashed: true)
            mark(&context, width - head, offset: head)
        case .sound:
            for delta in [CGFloat(0), 2] {
                context.fill(Path(CGRect(x: x, y: y - delta, width: width, height: 1)), with: .color(EditorInk.paper))
            }
        case .render: mark(&context, width, dashed: true)
        }
    }

    /// Marks a curve-speed run: a small curve and the word, in the speed colour.
    private static func drawCurveBadge(_ context: inout GraphicsContext, rect: CGRect) {
        guard rect.width > 30 else { return }
        let badge = CGRect(x: rect.minX + 4, y: rect.minY + 4, width: min(52, rect.width - 8), height: 16)
        context.fill(Path(roundedRect: badge, cornerRadius: 7), with: .color(Color(white: 0.24)))
        let curve = Path { c in
            c.move(to: CGPoint(x: badge.minX + 5, y: badge.maxY - 4))
            c.addCurve(to: CGPoint(x: badge.minX + 17, y: badge.minY + 4), control1: CGPoint(x: badge.minX + 11, y: badge.maxY - 4), control2: CGPoint(x: badge.minX + 11, y: badge.minY + 4))
        }
        context.stroke(curve, with: .color(.white), lineWidth: 1.6)
        if badge.width > 40 {
            context.draw(Text(tr("Curve", "곡선")).font(.system(size: 10, weight: .bold)).foregroundColor(.white), at: CGPoint(x: badge.minX + 20, y: badge.midY), anchor: .leading)
        }
    }

    /// Marks a cut whose speed or volume was changed: a badge with the values.
    private static func drawAdjustBadge(_ context: inout GraphicsContext, cut: Cut, rect: CGRect, canvasWidth: CGFloat) {
        // a cut with a filter: a small mark at its top right (the other badges sit at the top left). A long cut runs off the
        // screen, so the mark stays at the right edge of the part that is showing.
        if cut.look != nil, rect.width > 44 {
            let right = max(min(rect.maxX, canvasWidth), rect.minX + 44)
            let badge = CGRect(x: right - 20, y: rect.minY + 4, width: 16, height: 16)
            context.fill(Path(ellipseIn: badge), with: .color(Color(white: 0.24)))
            var icon = context.resolve(Image(systemName: "camera.filters"))
            icon.shading = .color(.white)
            context.draw(icon, in: badge.insetBy(dx: 2.5, dy: 2.5))
        }
        // a timelapse cut is usually short on the timeline (5 s of footage became 0.3 s): its badge steps down to the ratio
        // and then to an icon instead of disappearing, so the cut still says what it is (C6, 2026-11-28)
        if let timelapse = cut.timelapse, rect.width <= 110 {
            guard rect.width > 10 else { return }
            let ratio = String(format: "%.0f×", timelapse.ratio)
            let ratioWidth = CGFloat(ratio.count) * 7.2 + 10
            if rect.width - 8 >= ratioWidth {
                let badge = CGRect(x: rect.minX + 4, y: rect.minY + 4, width: ratioWidth, height: 16)
                context.fill(Path(roundedRect: badge, cornerRadius: 7), with: .color(Color(white: 0.24)))
                context.draw(Text(ratio).font(.system(size: 11, weight: .bold)).foregroundColor(.white), at: CGPoint(x: badge.midX, y: badge.midY))
            } else {
                let side = min(16, rect.width - 4)
                let badge = CGRect(x: rect.midX - side / 2, y: rect.minY + 4, width: side, height: side)
                context.fill(Path(roundedRect: badge, cornerRadius: side / 2), with: .color(Color(white: 0.24)))
                var icon = context.resolve(Image(systemName: "timelapse"))
                icon.shading = .color(.white)
                context.draw(icon, in: badge.insetBy(dx: side * 0.15, dy: side * 0.15))
            }
            return
        }
        guard rect.width > 30 else { return }
        var parts: [String] = []
        if let timelapse = cut.timelapse { parts.append(String(format: tr("Timelapse %.0f×", "타임랩스 %.0f×"), timelapse.ratio)) }
        if cut.speed != 1 { parts.append(String(format: cut.speed == cut.speed.rounded() ? "%.0f×" : "%.2g×", cut.speed)) }
        if cut.timelapse != nil {} else if cut.isMuted { parts.append("🔇") } else if cut.volume != 1 { parts.append(String(format: "%.0f%%", cut.volume * 100)) }
        guard !parts.isEmpty else { return }   // a cut with only a filter has its own mark
        let text = Text(parts.joined(separator: " ")).font(.system(size: 11, weight: .bold)).foregroundColor(.white)
        let size = CGSize(width: CGFloat(parts.joined(separator: " ").count) * 7.2 + 10, height: 16)
        let badge = CGRect(x: rect.minX + 4, y: rect.minY + 4, width: min(size.width, rect.width - 8), height: size.height)
        context.fill(Path(roundedRect: badge, cornerRadius: 7), with: .color(Color(white: 0.24)))
        context.draw(text, at: CGPoint(x: badge.midX, y: badge.midY))
    }

    private static func drawThumbnails(
        _ layer: inout GraphicsContext, cut: Cut, clip: ClipRef, rect: CGRect, pps: Double, canvasWidth: CGFloat, set: ThumbnailSet?
    ) {
        guard let set, !set.images.isEmpty else { return }
        let aspect = clip.pixelHeight > 0 ? CGFloat(clip.pixelWidth) / CGFloat(clip.pixelHeight) : 0.6
        let tileWidth = max(rect.height * min(max(aspect, 0.4), 2.0), 12)
        let first = max(0, Int(floor((0 - rect.minX) / tileWidth)))
        let last = min(Int(ceil(rect.width / tileWidth)), Int(ceil((canvasWidth - rect.minX) / tileWidth)))
        guard first < last else { return }
        let total = clip.duration.seconds
        for k in first..<last {
            let tile = CGRect(x: rect.minX + CGFloat(k) * tileWidth, y: rect.minY, width: tileWidth, height: rect.height)
            let sourceSeconds = cut.start.seconds + (Double(k) + 0.5) * Double(tileWidth) / pps * cut.playbackRatio
            let index = min(max(Int((sourceSeconds / total) * Double(set.images.count)), 0), set.images.count - 1)
            guard let image = nearestImage(set.images, around: index) else { continue }
            do {
                var tl = layer
                tl.clip(to: Path(tile))
                let scale = max(tile.width / image.size.width, tile.height / image.size.height)
                let size = CGSize(width: image.size.width * scale, height: image.size.height * scale)
                tl.draw(Image(uiImage: image), in: CGRect(x: tile.midX - size.width / 2, y: tile.midY - size.height / 2, width: size.width, height: size.height))
            }
        }
    }

    fileprivate static func nearestImage(_ images: [UIImage?], around index: Int) -> UIImage? {
        if let image = images[index] { return image }
        for d in 1..<images.count {
            if index - d >= 0, let image = images[index - d] { return image }
            if index + d < images.count, let image = images[index + d] { return image }
        }
        return nil
    }

    private static func drawWaveform(
        _ layer: inout GraphicsContext, cut: Cut, rect: CGRect, pps: Double, canvasWidth: CGFloat, peaks: [Float]?
    ) {
        guard let peaks, !peaks.isEmpty else { return }
        // a dark band under the pictures, a third of the strip, so the bars stand out over any picture
        let bandHeight = max(26, rect.height * 0.36)
        let band = CGRect(x: rect.minX, y: rect.maxY - bandHeight, width: rect.width, height: bandHeight)
        layer.fill(Path(band), with: .color(.black.opacity(0.6)))
        // A muted cut shows a flat line at ground, so the silence is visible at a glance; a volume change scales the bars.
        if cut.isMuted || cut.volume == 0 || cut.timelapse != nil {
            let x0 = max(rect.minX, 0), x1 = min(rect.maxX, canvasWidth)
            if x1 > x0 { layer.fill(Path(CGRect(x: x0, y: band.midY - 0.75, width: x1 - x0, height: 1.5)), with: .color(.white.opacity(0.55))) }
            return
        }
        let gain = CGFloat(cut.volume)           // amplified sound is drawn amplified; a bar taller than the band is clipped (orange)
        let maxBar = band.height - 2
        let perSecond = Double(Waveform.bucketsPerSecond)
        let step: CGFloat = 2
        var x = max(rect.minX, 0)
        let endX = min(rect.maxX, canvasWidth)
        var path = Path(), clipped = Path()
        let startSeconds = cut.start.seconds
        let ratio = cut.playbackRatio
        let stepTime = Double(step) / pps * ratio
        let total = Double(rect.width) / pps
        while x < endX {
            let t0 = startSeconds + Double(x - rect.minX) / pps * ratio
            let t1 = t0 + stepTime
            let i0 = min(max(Int(t0 * perSecond), 0), peaks.count - 1)
            let i1 = min(max(Int(t1 * perSecond), i0), peaks.count - 1)
            var amp: Float = 0
            for i in i0...i1 { amp = max(amp, peaks[i]) }
            // fades shape the bars: ramp up over fadeIn timeline seconds, down over fadeOut
            let local = Double(x - rect.minX) / pps
            var env = 1.0
            if cut.fadeIn > 0 { env = min(env, local / cut.fadeIn) }
            if cut.fadeOut > 0 { env = min(env, (total - local) / cut.fadeOut) }
            let shaped = Double(amp) * min(max(env, 0), 1)
            let barHeight = max(1.5, min(CGFloat(Waveform.level(Float(shaped), gain: Double(gain))), 1) * maxBar)
            // bars stand on the bottom of the band, like the editors' sound strip
            let bar = CGRect(x: x, y: band.maxY - 1 - barHeight, width: step - 0.6, height: barHeight)
            if shaped * Double(gain) > 1 { clipped.addRect(bar) } else { path.addRect(bar) }
            x += step
        }
        layer.fill(path, with: .color(EditorInk.muted))
        layer.fill(clipped, with: .color(EditorInk.accent))
    }
}

/// Two triangles meeting at a point: the film editor's mark for a transition.
struct BowTie: Shape {
    func path(in r: CGRect) -> Path {
        var p = Path()
        p.move(to: CGPoint(x: r.minX, y: r.minY)); p.addLine(to: CGPoint(x: r.midX, y: r.midY)); p.addLine(to: CGPoint(x: r.minX, y: r.maxY)); p.closeSubpath()
        p.move(to: CGPoint(x: r.maxX, y: r.minY)); p.addLine(to: CGPoint(x: r.midX, y: r.midY)); p.addLine(to: CGPoint(x: r.maxX, y: r.maxY)); p.closeSubpath()
        return p
    }
}

/// Notes the moment a finger lands anywhere on the screen, before any gesture has made up its mind. The editor uses it
/// to start every touch fresh (a long press from the touch before must not pick up a cut on this one), and UI tests to
/// tell how long the timeline took to answer a touch. It never recognizes and takes nothing from the views.
final class RawTouchProbe: UIGestureRecognizer {
    private var onDown: (() -> Void)?
    private var onUp: ((CGPoint, CGPoint, TimeInterval) -> Void)?
    private var region: (() -> CGRect)?
    private var downPoint: CGPoint = .zero
    private var downTime: TimeInterval = 0

    /// - Parameters:
    ///   - region: the only part of the screen (window coordinates) where the probe also waits for the finger to leave.
    ///   - onUp: where the finger landed and left and how long it stayed; one finger only, and only inside `region`.
    @MainActor static func install(region: (() -> CGRect)? = nil, onDown: @escaping () -> Void, onUp: ((CGPoint, CGPoint, TimeInterval) -> Void)? = nil) {
        let windows = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.flatMap(\.windows)
        for window in windows {
            let old = window.gestureRecognizers?.compactMap { $0 as? RawTouchProbe } ?? []
            old.forEach(window.removeGestureRecognizer)
            let probe = RawTouchProbe(target: nil, action: nil)
            probe.onDown = onDown
            probe.onUp = onUp
            probe.region = region
            probe.cancelsTouchesInView = false
            probe.delaysTouchesBegan = false
            probe.delaysTouchesEnded = false
            window.addGestureRecognizer(probe)
        }
    }

    // Everywhere but in `region` the probe fails at once, as it always did: left "possible" over the whole screen it
    // swallowed the action of a menu item (the ⋯ menu's "Save frame as photo" did nothing, 5 of 5 in the UI test).
    // In `region` it stays possible until the finger leaves, so it hears the end; it still never recognizes, cancels
    // nothing and delays nothing, and no other recognizer waits for it.
    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
        onDown?()
        guard onUp != nil, numberOfTouches == 1, let touch = touches.first,
              region?().contains(touch.location(in: nil)) == true else { state = .failed; return }
        downPoint = touch.location(in: nil)
        downTime = touch.timestamp
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent) {
        if numberOfTouches == 1, let touch = touches.first { onUp?(downPoint, touch.location(in: nil), touch.timestamp - downTime) }
        state = .failed
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent) { state = .failed }
    override func canPrevent(_ preventedGestureRecognizer: UIGestureRecognizer) -> Bool { false }
    override func canBePrevented(by preventingGestureRecognizer: UIGestureRecognizer) -> Bool { false }
}

/// A rectangle with its sides pulled in (the part of an empty-lane pill that takes touches).
struct SideInset: Shape {
    var left: Double
    var right: Double
    func path(in rect: CGRect) -> Path {
        Path(CGRect(x: rect.minX + left, y: rect.minY, width: max(rect.width - left - right, 0), height: rect.height))
    }
}

/// The lanes' frames on screen and whether a lane's drag gesture has said anything about the touch in progress
/// (`TimelineView.rawLanes`).
final class RawLaneTouch {
    var frames: [String: (kind: LaneKind, lane: Int, frame: CGRect)] = [:]
    var seen = false
    /// The probe made the tap itself; a gesture report that still turns up for this touch is not a second tap.
    var madeTap = false
    var serial = 0
}

/// The strip's frame on screen and what SwiftUI has said about the touch in progress (`TimelineView.rawStrip`).
final class RawStripTouch {
    var frame: CGRect = .zero
    var pressSeen = false
    var dragSeen = false
    /// The probe made the tap itself; a drag end that still turns up for this touch is not a second tap.
    var madeTap = false
    var serial = 0
}
