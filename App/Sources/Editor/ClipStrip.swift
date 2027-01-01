import BOKKICore
import SwiftUI

/// The videos of the project as album-style tiles above the timeline (like the Photos grid): a still of each video,
/// its number and length. The tile under the playhead is outlined; tapping a tile jumps there. A video that was
/// just added scrolls into view and pulses once.
///
/// The tiles themselves are `BKClipTile` / `BKAddTile` / `BKRemoveBadge`; what stays here is the scrolling and
/// the dragging that reorders the videos, which is this strip's behaviour and no one else's.
///
/// Moving a video is what this editor is for, so a tile follows the finger at once, however many there are. (The
/// system drag-and-drop was here first and made the finger wait about a second for the tile to lift, with nothing
/// happening meanwhile.) A drag that starts on a tile is that tile's; when there are more tiles than fit, the strip
/// scrolls by itself while the dragged tile is held near either edge, and otherwise follows the playhead (the
/// video under it is kept in the middle). A drag that starts in the gaps between the tiles still scrolls the strip.
struct ClipStrip: View {
    let model: EditorModel
    /// The "+" tile at the end opens the album to add more videos.
    var onAdd: (() -> Void)?

    /// The tile under the finger: where it started in the order, how far the finger has gone (`dx`), where the strip
    /// was scrolled when it started (`scroll0`) and where the finger is on the screen.
    @State private var drag: (id: UUID, from: Int, dx: CGFloat, scroll0: CGFloat, fingerX: CGFloat)?
    @State private var stripFrame: CGRect = .zero
    @State private var position = ScrollPosition(idType: UUID.self)
    @State private var highlighted: UUID?
    /// How far the strip is scrolled, and how far it can be.
    @State private var scrollX: CGFloat = 0
    @State private var maxScroll: CGFloat = 0
    /// Scrolls the strip while a dragged tile is held at an edge.
    @State private var edgeScroll: Task<Void, Never>?

    @Environment(\.bkMetrics) private var metrics

    /// From one tile to the next (the tiles grow in a wide window).
    private var step: CGFloat { metrics.clipTile + BKSpacing.sm }

    /// Every tile is on screen, so the strip has nothing to scroll.
    private func fits(_ count: Int) -> Bool {
        let tiles = CGFloat(count) * step - BKSpacing.sm + (onAdd == nil ? 0 : BKSpacing.sm + metrics.clipTileAdd)
        return stripFrame.width > 0 && tiles + 2 * BKSpacing.md <= stripFrame.width
    }

    /// Where a tile dragged `dx` from place `from` would land.
    static func landing(from: Int, dx: CGFloat, count: Int, step: CGFloat) -> Int {
        min(max(from + Int((dx / step).rounded()), 0), count - 1)
    }

    /// How far the dragged tile has travelled along the strip: the finger, plus what the strip scrolled under it.
    private func travelled(_ d: (id: UUID, from: Int, dx: CGFloat, scroll0: CGFloat, fingerX: CGFloat)) -> CGFloat {
        d.dx + scrollX - d.scroll0
    }

    /// How far the tile at `index` steps aside for the one being dragged.
    private func aside(_ index: Int, count: Int) -> CGFloat {
        guard let drag, index != drag.from else { return 0 }
        let to = Self.landing(from: drag.from, dx: travelled(drag), count: count, step: step)
        if drag.from < to, index > drag.from, index <= to { return -step }
        if to < drag.from, index >= to, index < drag.from { return step }
        return 0
    }

    /// Points per frame the strip scrolls for a finger at `x` on the screen: none away from the edges, faster the
    /// closer it is.
    private func edgeSpeed(_ x: CGFloat) -> CGFloat {
        let zone: CGFloat = 56
        let left = x - stripFrame.minX, right = stripFrame.maxX - x
        if left < zone, scrollX > 0 { return -8 * (1 - max(left, 0) / zone) - 1 }
        if right < zone, scrollX < maxScroll { return 8 * (1 - max(right, 0) / zone) + 1 }
        return 0
    }

    private func startEdgeScrollIfNeeded() {
        guard edgeScroll == nil, let drag, edgeSpeed(drag.fingerX) != 0 else { return }
        edgeScroll = Task { @MainActor in
            while !Task.isCancelled, let finger = self.drag?.fingerX {
                let speed = edgeSpeed(finger)
                if speed == 0 { break }
                let next = min(max(scrollX + speed, 0), maxScroll)
                position.scrollTo(x: next)
                scrollX = next                       // the geometry callback lags a frame; the tile must not jump
                try? await Task.sleep(for: .milliseconds(16))
            }
            edgeScroll = nil
        }
    }

    var body: some View {
        let project = model.sourceRail
        let order = project.order
        if order.count > 1 || onAdd != nil {
            let fits = fits(order.count)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: BKSpacing.sm) {
                    ForEach(Array(order.enumerated()), id: \.element) { index, id in
                        tile(index: index, id: id, project: project, isCurrent: id == highlighted, order: order)
                            .id(id)
                    }
                    if let onAdd {
                        BKAddTile(accessibilityID: "addVideosTile", action: onAdd)
                    }
                }
                .scrollTargetLayout()
                .padding(.horizontal, BKSpacing.md)
            }
            .scrollDisabled(fits)
            .scrollPosition($position)
            .onScrollGeometryChange(for: [CGFloat].self) { geometry in
                [geometry.contentOffset.x, max(geometry.contentSize.width - geometry.containerSize.width, 0)]
            } action: { _, now in
                if edgeScroll == nil { scrollX = now[0] }
                maxScroll = now[1]
            }
            // Only horizontal bounds affect reordering. Collapsing the strip
            // and resizing the preview must not invalidate the tile hierarchy.
            .onGeometryChange(for: CGRect.self) { proxy in
                let frame = proxy.frame(in: .global)
                return CGRect(x: frame.minX, y: 0, width: frame.width, height: 0)
            } action: { stripFrame = $0 }
            .onChange(of: model.lastAddedClipID) { _, id in
                guard model.page == .cuts, let id else { return }
                withAnimation { position.scrollTo(id: id, anchor: .center) }
            }
            .frame(height: metrics.clipStrip)
            .accessibilityIdentifier("clipStrip")
            .modifier(ClipStripVisibility(model: model, height: metrics.clipStrip, onHide: {
                edgeScroll?.cancel()
                edgeScroll = nil
                drag = nil
            }, follow: { id, animate in
                guard highlighted != id else { return }
                highlighted = id
                guard let id, drag == nil else { return }
                withAnimation(animate ? BKMotion.standard : nil) {
                    position.scrollTo(id: id, anchor: .center)
                }
            }))
        }
    }

    private func tile(index: Int, id: UUID, project: EditorModel.SourceRail, isCurrent: Bool, order: [UUID]) -> some View {
        let clip = project.clips.first { $0.id == id }
        let allDeleted = !project.kept.contains(id)
        let fresh = model.lastAddedClipID == id
        let duration = formatDuration(clip?.duration.seconds ?? 0)
        return Button {
            guard model.page == .cuts else { return }
            model.jumpToClip(id)
            // the playhead may already be in this video, and then `current` does not change: move the strip here too
            withAnimation(BKMotion.standard) { position.scrollTo(id: id, anchor: .center) }
        } label: {
            BKClipTile(number: index + 1, duration: duration, isCurrent: isCurrent, isDeleted: allDeleted, isFresh: fresh) {
                if let image = model.thumbnails[id]?.images.lazy.compactMap({ $0 }).first {
                    Image(uiImage: image).resizable().scaledToFill()
                }
            }
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("sourceTile-\(index)")
        .accessibilityAddTraits(isCurrent ? .isSelected : [])
        .modifier(MoveByDrag(changed: { dx, fingerX in
                                 guard model.page == .cuts else { return }
                                 if drag?.id != id {
                                     UIImpactFeedbackGenerator(style: .light).impactOccurred()
                                     drag = (id, index, dx, scrollX, fingerX)
                                 }
                                 guard let held = drag else { return }
                                 let before = Self.landing(from: held.from, dx: travelled(held), count: order.count, step: step)
                                 drag = (id, held.from, dx, held.scroll0, fingerX)
                                 let now = Self.landing(from: held.from, dx: travelled(drag!), count: order.count, step: step)
                                 if before != now { UISelectionFeedbackGenerator().selectionChanged() }
                                 startEdgeScrollIfNeeded()
                             },
                             ended: {
                                 edgeScroll?.cancel()
                                 edgeScroll = nil
                                 guard model.page == .cuts, let done = drag, done.id == id else { return }
                                 let to = Self.landing(from: done.from, dx: travelled(done), count: order.count, step: step)
                                 let others = order.filter { $0 != id }
                                 withAnimation(BKMotion.spring) {
                                     if to != done.from { model.moveClip(id, before: to < others.count ? others[to] : nil) }
                                     drag = nil
                                 }
                             }))
        .accessibilityLabel(tr("Video \(index + 1), \(duration)", "영상 \(index + 1), \(duration)"))
        // moving a video without a drag: VoiceOver's actions on the tile
        .accessibilityAction(named: tr("Move earlier", "앞으로 옮기기")) { if index > 0 { model.moveClip(id, before: order[index - 1]) } }
        .accessibilityAction(named: tr("Move later", "뒤로 옮기기")) { if index + 1 < order.count { model.moveClip(id, before: index + 2 < order.count ? order[index + 2] : nil) } }
        .overlay(alignment: .topTrailing) {
            // the last video can't be removed (an edit needs at least one); undo brings a removed one back
            if project.clips.count > 1 && !allDeleted {
                BKRemoveBadge(accessibilityLabel: tr("Remove video \(index + 1)", "영상 \(index + 1) 삭제"),
                              accessibilityID: "removeClip\(index + 1)") {
                    guard model.page == .cuts else { return }
                    model.removeClip(id)
                }
                    .padding(.trailing, -BKSpacing.xs)
                    .padding(.top, -BKSpacing.xs)
            }
        }
        // the tile under the finger rides above the others; they step aside to show where it would land
        .offset(x: drag?.id == id ? travelled(drag!) : aside(index, count: order.count))
        .scaleEffect(drag?.id == id ? 1.08 : 1)
        .zIndex(drag?.id == id ? 1 : 0)
        .animation(BKMotion.quick, value: aside(index, count: order.count))
        .animation(BKMotion.quick, value: drag?.id == id)
    }
}

/// Observe the clock and dial outside the scroll content. Keep the last
/// highlight while hidden, then reconcile once if playback crossed a clip.
private struct ClipStripVisibility: ViewModifier {
    let model: EditorModel
    let height: CGFloat
    let onHide: () -> Void
    let follow: (UUID?, Bool) -> Void

    private struct Focus: Equatable {
        let visible: Bool
        let clip: UUID?
    }

    func body(content: Content) -> some View {
        let visible = model.page == .cuts
        let focus = Focus(visible: visible, clip: visible ? model.cutAtPlayhead?.clipID : nil)
        content
            .frame(height: visible ? height : 0)
            .opacity(visible ? 1 : 0)
            .accessibilityHidden(!visible)
            .allowsHitTesting(visible)
            .onChange(of: focus, initial: true) { old, new in
                if new.visible {
                    follow(new.clip, old.visible && old.clip != nil && old != new)
                } else if old.visible {
                    onHide()
                }
            }
    }
}

/// How a tile is picked up: a drag that starts on it moves it at once. A tap still reaches the tile, since the drag
/// needs the finger to travel first.
private struct MoveByDrag: ViewModifier {
    /// How far the finger has gone sideways, and where it is on the screen.
    let changed: (CGFloat, CGFloat) -> Void
    let ended: () -> Void
    /// True while the finger is down: a drag the system takes away never reports an end, and the tile must not stay lifted.
    @GestureState private var active = false

    func body(content: Content) -> some View {
        content.highPriorityGesture(
            // measured on the screen, not on the tile: the tile itself moves with the finger
            DragGesture(minimumDistance: 8, coordinateSpace: .global)
                .updating($active) { _, state, _ in state = true }
                .onChanged { changed($0.translation.width, $0.location.x) }
                .onEnded { _ in ended() }
        )
        .onChange(of: active) { _, down in if !down { ended() } }
    }
}
