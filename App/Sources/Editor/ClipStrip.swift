import BOKKICore
import SwiftUI

/// The videos of the project as album-style tiles above the timeline (like the Photos grid): a still of each video,
/// its number and length. The tile under the playhead is outlined; tapping a tile jumps there. A video that was
/// just added scrolls into view and pulses once.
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
                    HStack(spacing: 8) {
                        ForEach(Array(order.enumerated()), id: \.element) { index, id in
                            tile(index: index, id: id, project: project, isCurrent: id == current)
                                .id(id)
                        }
                        if let onAdd { addTile(onAdd) }
                    }
                    .padding(.horizontal, 12)
                }
                .onChange(of: model.lastAddedClipID) { _, id in
                    guard let id else { return }
                    withAnimation { proxy.scrollTo(id, anchor: .center) }
                }
                // the video under the playhead stays in the middle: when it changes (the playhead crosses into another video)
                // or when the strip appears, the strip moves it to the centre
                .onChange(of: current) { _, id in
                    guard let id else { return }
                    withAnimation(.easeInOut(duration: 0.25)) { proxy.scrollTo(id, anchor: .center) }
                }
                .onAppear {
                    guard let current else { return }
                    proxy.scrollTo(current, anchor: .center)
                }
            }
            .frame(height: 96)
            .accessibilityIdentifier("clipStrip")
        }
    }

    /// A dashed "+" tile, always visible at the end: add more videos to the same project.
    private func addTile(_ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: "plus").font(.title2.weight(.semibold)).foregroundStyle(Color.accentColor)
                .frame(width: 86, height: 86)
                .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(style: StrokeStyle(lineWidth: 1.5, dash: [5, 4])).foregroundStyle(Color.accentColor.opacity(0.7)))
        }
        .buttonStyle(.plain)
        .dropDestination(for: String.self) { items, _ in
            guard let text = items.first, let moved = UUID(uuidString: text) else { return false }
            model.moveClip(moved, before: nil)
            return true
        }
        .accessibilityLabel(tr("Add videos", "영상 추가"))
        .accessibilityIdentifier("addVideosTile")
        .id("addTile")
    }

    private func tile(index: Int, id: UUID, project: EditProject, isCurrent: Bool) -> some View {
        let clip = project.clip(id)
        let allDeleted = project.cuts.filter { $0.clipID == id }.allSatisfy(\.isDeleted)
        let fresh = model.lastAddedClipID == id
        return Button { model.jumpToClip(id) } label: {
            ZStack(alignment: .bottomTrailing) {
                Color(.secondarySystemFill)
                if let image = model.thumbnails[id]?.images.compactMap({ $0 }).first {
                    Image(uiImage: image).resizable().scaledToFill()
                }
                if allDeleted { Color(.systemBackground).opacity(0.65) }
                Text(formatDuration(clip?.duration.seconds ?? 0)).font(.system(size: 10, weight: .semibold)).foregroundStyle(.white)
                    .shadow(radius: 2).padding(4)
            }
            .frame(width: 66, height: 66)
            .clipShape(RoundedRectangle(cornerRadius: 8))
            .overlay(alignment: .topLeading) {
                Text("\(index + 1)").font(.system(size: 11, weight: .bold)).foregroundStyle(.white)
                    .frame(width: 18, height: 18).background(Color.accentColor, in: Circle()).padding(3)
            }
            .overlay(RoundedRectangle(cornerRadius: 8).stroke(isCurrent ? Color.yellow : Color.clear, lineWidth: 3))
            .scaleEffect(fresh ? 1.06 : 1)
            .animation(.spring(duration: 0.4), value: fresh)
        }
        .buttonStyle(.plain)
        // press and hold, then drag onto another tile: the whole video (all its cuts) moves before it
        .draggable(id.uuidString)
        .dropDestination(for: String.self) { items, _ in
            guard let text = items.first, let moved = UUID(uuidString: text), moved != id else { return false }
            model.moveClip(moved, before: id)
            return true
        }
        .accessibilityLabel(tr("Video \(index + 1), \(formatDuration(clip?.duration.seconds ?? 0))", "영상 \(index + 1), \(formatDuration(clip?.duration.seconds ?? 0))"))
        .overlay(alignment: .topTrailing) {
            // the last video can't be removed (an edit needs at least one); undo brings a removed one back
            if project.clips.count > 1 {
                Button { model.removeClip(id) } label: {
                    Image(systemName: "xmark").font(.system(size: 9, weight: .heavy)).foregroundStyle(.white)
                        .frame(width: 18, height: 18).background(Color.black.opacity(0.65), in: Circle())
                        .frame(width: 30, height: 30).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .padding(.trailing, -4).padding(.top, -4)
                .accessibilityLabel(tr("Remove video \(index + 1)", "영상 \(index + 1) 삭제"))
                .accessibilityIdentifier("removeClip\(index + 1)")
            }
        }
    }
}
