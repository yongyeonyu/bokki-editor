import BOKKICore
import SwiftUI

/// The videos of the project as album-style tiles above the timeline (like the Photos grid): a still of each video,
/// its number and length. The tile under the playhead is outlined; tapping a tile jumps there. A video that was
/// just added scrolls into view and pulses once.
///
/// The tiles themselves are `BKClipTile` / `BKAddTile` / `BKRemoveBadge`; what stays here is the scrolling and
/// the drag-and-drop that reorders the videos, which is this strip's behaviour and no one else's.
struct ClipStrip: View {
    let model: EditorModel
    /// The "+" tile at the end opens the album to add more videos.
    var onAdd: (() -> Void)?

    var body: some View {
        let project = model.project
        let order = model.clipOrder
        let current = model.cutAtPlayhead?.clipID
        if order.count > 1 || onAdd != nil {
            ScrollViewReader { proxy in
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: BKSpacing.sm) {
                        ForEach(Array(order.enumerated()), id: \.element) { index, id in
                            tile(index: index, id: id, project: project, isCurrent: id == current)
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

    private func tile(index: Int, id: UUID, project: EditProject, isCurrent: Bool) -> some View {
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
        // press and hold, then drag onto another tile: the whole video (all its cuts) moves before it
        .draggable(id.uuidString)
        .dropDestination(for: String.self) { items, _ in
            guard let text = items.first, let moved = UUID(uuidString: text), moved != id else { return false }
            model.moveClip(moved, before: id)
            return true
        }
        .accessibilityLabel(tr("Video \(index + 1), \(duration)", "영상 \(index + 1), \(duration)"))
        .overlay(alignment: .topTrailing) {
            // the last video can't be removed (an edit needs at least one); undo brings a removed one back
            if project.clips.count > 1 {
                BKRemoveBadge(accessibilityLabel: tr("Remove video \(index + 1)", "영상 \(index + 1) 삭제"),
                              accessibilityID: "removeClip\(index + 1)") { model.removeClip(id) }
                    .padding(.trailing, -BKSpacing.xs)
                    .padding(.top, -BKSpacing.xs)
            }
        }
    }
}
