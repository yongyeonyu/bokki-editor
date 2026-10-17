import BOKKICore
import SwiftUI

/// The videos of the project as album-style tiles above the timeline (like the Photos grid): a still of each video,
/// its number and length. The tile under the playhead is outlined; tapping a tile jumps there. A video that was
/// just added scrolls into view and pulses once.
struct ClipStrip: View {
    let model: EditorModel

    var body: some View {
        let project = model.project
        let order = clipOrder(project)
        let current = model.cutAtPlayhead?.clipID
        if order.count > 1 {
            ScrollViewReader { proxy in
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(Array(order.enumerated()), id: \.element) { index, id in
                            tile(index: index, id: id, project: project, isCurrent: id == current)
                                .id(id)
                        }
                    }
                    .padding(.horizontal, 12)
                }
                .onChange(of: model.lastAddedClipID) { _, id in
                    guard let id else { return }
                    withAnimation { proxy.scrollTo(id, anchor: .center) }
                }
            }
            .frame(height: 74)
            .accessibilityIdentifier("clipStrip")
        }
    }

    /// Videos in the order they first appear on the timeline.
    private func clipOrder(_ project: EditProject) -> [UUID] {
        var seen = Set<UUID>(), order: [UUID] = []
        for cut in project.cuts where seen.insert(cut.clipID).inserted { order.append(cut.clipID) }
        return order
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
        .accessibilityLabel(tr("Video \(index + 1), \(formatDuration(clip?.duration.seconds ?? 0))", "영상 \(index + 1), \(formatDuration(clip?.duration.seconds ?? 0))"))
    }
}
