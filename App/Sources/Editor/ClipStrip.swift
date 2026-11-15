import BOKKICore
import SwiftUI

/// The videos of the project as album-style tiles above the timeline (like the Photos grid): a still of each video,
/// its number and length. The tile under the playhead is outlined; tapping a tile jumps there. A video that was
/// just added scrolls into view and pulses once.
///
/// The tiles themselves are `BKClipTile` / `BKAddTile` / `BKRemoveBadge`; what stays here is the scrolling and
/// the dragging that reorders the videos, which is this strip's behaviour and no one else's.
///
/// Moving a video is what this editor is for, so a tile follows the finger at once: while every tile fits on the
/// screen there is nothing to scroll, and a sideways drag can only mean "move this one". (The system drag-and-drop
/// was here first and made the finger wait about a second for the tile to lift, with nothing happening meanwhile.)
/// Only when there are more tiles than fit does a swipe scroll the strip; then a tile is moved the system way,
/// press and hold, because that one scrolls the strip under a tile held at its edge.
struct ClipStrip: View {
    let model: EditorModel
    /// The "+" tile at the end opens the album to add more videos.
    var onAdd: (() -> Void)?

    /// The tile under the finger: where it started in the order and how far it has been dragged.
    @State private var drag: (id: UUID, from: Int, dx: CGFloat)?
    @State private var stripWidth: CGFloat = 0

    /// From one tile to the next.
    private static let step = BKLayout.clipTile + BKSpacing.sm

    /// Every tile is on screen, so the strip has nothing to scroll.
    private func fits(_ count: Int) -> Bool {
        let tiles = CGFloat(count) * Self.step - BKSpacing.sm + (onAdd == nil ? 0 : BKSpacing.sm + BKLayout.clipTileAdd)
        return stripWidth > 0 && tiles + 2 * BKSpacing.md <= stripWidth
    }

    /// Where a tile dragged `dx` from place `from` would land.
    static func landing(from: Int, dx: CGFloat, count: Int) -> Int {
        min(max(from + Int((dx / step).rounded()), 0), count - 1)
    }

    /// How far the tile at `index` steps aside for the one being dragged.
    private func aside(_ index: Int, count: Int) -> CGFloat {
        guard let drag, index != drag.from else { return 0 }
        let to = Self.landing(from: drag.from, dx: drag.dx, count: count)
        if drag.from < to, index > drag.from, index <= to { return -Self.step }
        if to < drag.from, index >= to, index < drag.from { return Self.step }
        return 0
    }

    var body: some View {
        let project = model.project
        let order = model.clipOrder
        let current = model.cutAtPlayhead?.clipID
        if order.count > 1 || onAdd != nil {
            let fits = fits(order.count)
            ScrollViewReader { proxy in
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: BKSpacing.sm) {
                        ForEach(Array(order.enumerated()), id: \.element) { index, id in
                            tile(index: index, id: id, project: project, isCurrent: id == current, order: order, fits: fits)
                                .id(id)
                        }
                        if let onAdd {
                            BKAddTile(accessibilityID: "addVideosTile", action: onAdd)
                                .dropDestination(for: String.self) { items, _ in
                                    guard let text = items.first, let moved = UUID(uuidString: text) else { return false }
                                    model.moveClip(moved, before: nil)
                                    return true
                                }
                                .id("addTile")
                        }
                    }
                    .padding(.horizontal, BKSpacing.md)
                }
                .scrollDisabled(fits)
                .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { stripWidth = $0 }
                .onChange(of: model.lastAddedClipID) { _, id in
                    guard let id else { return }
                    withAnimation { proxy.scrollTo(id, anchor: .center) }
                }
                // the video under the playhead stays in the middle: when it changes (the playhead crosses into another video)
                // or when the strip appears, the strip moves it to the centre
                .onChange(of: current) { _, id in
                    guard let id else { return }
                    withAnimation(BKMotion.standard) { proxy.scrollTo(id, anchor: .center) }
                }
                .onAppear {
                    guard let current else { return }
                    proxy.scrollTo(current, anchor: .center)
                }
            }
            .frame(height: BKLayout.clipStrip)
            .accessibilityIdentifier("clipStrip")
        }
    }

    private func tile(index: Int, id: UUID, project: EditProject, isCurrent: Bool, order: [UUID], fits: Bool) -> some View {
        let clip = project.clip(id)
        let allDeleted = project.cuts.filter { $0.clipID == id }.allSatisfy(\.isDeleted)
        let fresh = model.lastAddedClipID == id
        let duration = formatDuration(clip?.duration.seconds ?? 0)
        return Button { model.jumpToClip(id) } label: {
            BKClipTile(number: index + 1, duration: duration, isCurrent: isCurrent, isDeleted: allDeleted, isFresh: fresh) {
                if let image = model.thumbnails[id]?.images.compactMap({ $0 }).first {
                    Image(uiImage: image).resizable().scaledToFill()
                }
            }
        }
        .buttonStyle(.plain)
        .modifier(MoveByDrag(id: id, immediate: fits,
                             changed: { dx in
                                 if drag?.id != id { UIImpactFeedbackGenerator(style: .light).impactOccurred() }
                                 let before = drag.map { Self.landing(from: $0.from, dx: $0.dx, count: order.count) }
                                 drag = (id, drag?.id == id ? drag!.from : index, dx)
                                 let now = Self.landing(from: drag!.from, dx: dx, count: order.count)
                                 if let before, before != now { UISelectionFeedbackGenerator().selectionChanged() }
                             },
                             ended: {
                                 guard let done = drag, done.id == id else { return }
                                 let to = Self.landing(from: done.from, dx: done.dx, count: order.count)
                                 let others = order.filter { $0 != id }
                                 withAnimation(BKMotion.spring) {
                                     if to != done.from { model.moveClip(id, before: to < others.count ? others[to] : nil) }
                                     drag = nil
                                 }
                             },
                             dropped: { moved in model.moveClip(moved, before: id) }))
        .accessibilityLabel(tr("Video \(index + 1), \(duration)", "영상 \(index + 1), \(duration)"))
        // moving a video without a drag: VoiceOver's actions on the tile
        .accessibilityAction(named: tr("Move earlier", "앞으로 옮기기")) { if index > 0 { model.moveClip(id, before: order[index - 1]) } }
        .accessibilityAction(named: tr("Move later", "뒤로 옮기기")) { if index + 1 < order.count { model.moveClip(id, before: index + 2 < order.count ? order[index + 2] : nil) } }
        .overlay(alignment: .topTrailing) {
            // the last video can't be removed (an edit needs at least one); undo brings a removed one back
            if project.clips.count > 1 {
                BKRemoveBadge(accessibilityLabel: tr("Remove video \(index + 1)", "영상 \(index + 1) 삭제"),
                              accessibilityID: "removeClip\(index + 1)") { model.removeClip(id) }
                    .padding(.trailing, -BKSpacing.xs)
                    .padding(.top, -BKSpacing.xs)
            }
        }
        // the tile under the finger rides above the others; they step aside to show where it would land
        .offset(x: drag?.id == id ? drag!.dx : aside(index, count: order.count))
        .scaleEffect(drag?.id == id ? 1.08 : 1)
        .zIndex(drag?.id == id ? 1 : 0)
        .animation(BKMotion.quick, value: aside(index, count: order.count))
        .animation(BKMotion.quick, value: drag?.id == id)
    }
}

/// How a tile is picked up. With every tile on screen a sideways drag moves it at once (a tap still reaches the tile:
/// the drag needs the finger to travel first). With more tiles than fit, a swipe belongs to the scrolling strip and
/// the tile is moved by the system's press-and-hold drag instead.
private struct MoveByDrag: ViewModifier {
    let id: UUID
    let immediate: Bool
    let changed: (CGFloat) -> Void
    let ended: () -> Void
    let dropped: (UUID) -> Void
    /// True while the finger is down: a drag the system takes away never reports an end, and the tile must not stay lifted.
    @GestureState private var active = false

    func body(content: Content) -> some View {
        if immediate {
            content.highPriorityGesture(
                // measured on the screen, not on the tile: the tile itself moves with the finger
                DragGesture(minimumDistance: 8, coordinateSpace: .global)
                    .updating($active) { _, state, _ in state = true }
                    .onChanged { changed($0.translation.width) }
                    .onEnded { _ in ended() }
            )
            .onChange(of: active) { _, down in if !down { ended() } }
        } else {
            content
                .draggable(id.uuidString)
                .dropDestination(for: String.self) { items, _ in
                    guard let text = items.first, let moved = UUID(uuidString: text), moved != id else { return false }
                    dropped(moved)
                    return true
                }
        }
    }
}
