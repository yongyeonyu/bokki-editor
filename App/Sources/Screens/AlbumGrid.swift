import BOKKICore
import Photos
import SwiftUI

/// Video thumbnails of the Photos library. Used both to browse and to pick videos to add.
struct AlbumGrid: View {
    let library: PhotoLibrary
    let store: ProjectStore
    var isSelecting: Bool
    @Binding var selection: [String]
    var excluded: Set<String> = []
    let onOpen: (PHAsset) -> Void

    private let columns = Array(repeating: GridItem(.flexible(), spacing: 2), count: 3)

    var body: some View {
        let videos = library.videos
        ScrollView {
            if videos.count == 0 {
                ContentUnavailableView(tr("No videos", "비디오가 없습니다"), systemImage: "video.slash", description: Text(tr("Videos in your library appear here.", "사진 앱에 영상이 있으면 여기에 표시돼요.")))
                    .padding(.top, 80)
            }
            LazyVGrid(columns: columns, spacing: 2) {
                ForEach(0..<videos.count, id: \.self) { index in
                    let asset = videos.object(at: index)
                    AssetCell(
                        library: library, asset: asset,
                        edited: store.isEdited(asset: asset.localIdentifier),
                        order: selection.firstIndex(of: asset.localIdentifier).map { $0 + 1 },
                        dimmed: excluded.contains(asset.localIdentifier)
                    )
                    .onTapGesture {
                        guard !excluded.contains(asset.localIdentifier) else { return }
                        if isSelecting {
                            if let i = selection.firstIndex(of: asset.localIdentifier) { selection.remove(at: i) } else { selection.append(asset.localIdentifier) }
                        } else {
                            onOpen(asset)
                        }
                    }
                }
            }
        }
        .id(library.revision)
    }
}

struct AssetCell: View {
    let library: PhotoLibrary
    let asset: PHAsset
    let edited: Bool
    let order: Int?
    var dimmed = false
    @State private var image: UIImage?

    var body: some View {
        Color(.secondarySystemFill)
            .aspectRatio(1, contentMode: .fit)
            .overlay {
                if let image { Image(uiImage: image).resizable().scaledToFill() }
            }
            .overlay(alignment: .bottomTrailing) {
                Text(formatDuration(asset.duration)).font(.caption2).fontWeight(.semibold).foregroundStyle(.white)
                    .shadow(radius: 2).padding(5)
            }
            .overlay(alignment: .topLeading) {
                if edited {
                    Label(tr("Edited", "편집됨"), systemImage: "scissors").font(.system(size: 10, weight: .semibold)).labelStyle(.titleAndIcon)
                        .padding(.horizontal, 6).padding(.vertical, 3).background(.ultraThinMaterial, in: Capsule()).padding(5)
                }
            }
            .overlay(alignment: .topTrailing) {
                if let order {
                    Text("\(order)").font(.caption.bold()).foregroundStyle(.white).frame(width: 24, height: 24)
                        .background(Color.accentColor, in: Circle()).overlay(Circle().stroke(.white, lineWidth: 1.5)).padding(5)
                }
            }
            .overlay { if order != nil { Rectangle().stroke(Color.accentColor, lineWidth: 3) } }
            .overlay { if dimmed { Color(.systemBackground).opacity(0.65) } }
            .clipped()
            .contentShape(Rectangle())
            .accessibilityElement(children: .ignore)
            .accessibilityIdentifier("asset-cell")
            .accessibilityLabel(tr("Video, \(formatDuration(asset.duration))", "비디오, \(formatDuration(asset.duration))") + (edited ? tr(", edited", ", 편집됨") : ""))
            .accessibilityAddTraits(.isButton)
            .task(id: asset.localIdentifier) { image = await library.thumbnail(for: asset, side: 300) }
    }
}

struct AddClipsSheet: View {
    let library: PhotoLibrary
    let exclude: Set<String>
    let onAdd: ([PHAsset], Bool) -> Void
    @Environment(\.dismiss) private var dismiss
    @Environment(ProjectStore.self) private var store
    @State private var selection: [String] = []
    @State private var atPlayhead = false

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                Picker(tr("Position", "위치"), selection: $atPlayhead) {
                    Text(tr("Add to the end", "끝에 추가")).tag(false)
                    Text(tr("Insert at playhead", "재생헤드에 끼우기")).tag(true)
                }
                .pickerStyle(.segmented)
                .padding(.horizontal)
                .padding(.vertical, 8)
                AlbumGrid(library: library, store: store, isSelecting: true, selection: $selection, excluded: exclude) { _ in }
            }
                .navigationTitle(tr("Add videos", "영상 추가"))
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button(tr("Cancel", "취소")) { dismiss() } }
                    ToolbarItem(placement: .confirmationAction) {
                        Button(tr("Add (\(selection.count))", "추가 (\(selection.count))")) {
                            onAdd(selection.compactMap { library.asset(id: $0) }, atPlayhead)
                            dismiss()
                        }
                        .disabled(selection.isEmpty)
                    }
                }
        }
    }
}
