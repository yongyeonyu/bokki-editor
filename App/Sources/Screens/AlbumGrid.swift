import AVFoundation
import BOKKICore
import Photos
import SwiftUI

/// Video thumbnails of the Photos library, optionally in titled sections. Used to browse, to pick videos to
/// add, and as the home grid.
struct AlbumGrid: View {
    let library: PhotoLibrary
    let store: ProjectStore
    var isSelecting: Bool
    @Binding var selection: [String]
    var excluded: Set<String> = []
    /// Nil means one plain grid of every video in the library.
    var sections: [AssetSection]? = nil
    /// Second tap on a video that is already being skimmed (outside selection).
    let onOpen: (PHAsset) -> Void

    /// The one video whose thumbnail is cycling through its frames (one tap starts it).
    @State private var skimming: String?
    private let columns = Array(repeating: GridItem(.flexible(), spacing: 2), count: 3)

    var body: some View {
        let shown = sections ?? defaultSections
        ScrollView {
            if shown.allSatisfy({ $0.assets.isEmpty }) {
                ContentUnavailableView(tr("No videos", "비디오가 없습니다"), systemImage: "video.slash", description: Text(tr("Videos in your library appear here.", "사진 앱에 영상이 있으면 여기에 표시돼요.")))
                    .padding(.top, 80)
            }
            LazyVStack(alignment: .leading, spacing: 14, pinnedViews: [.sectionHeaders]) {
                ForEach(shown) { section in
                    Section {
                        LazyVGrid(columns: columns, spacing: 2) {
                            ForEach(section.assets, id: \.localIdentifier) { asset in
                                cell(asset)
                            }
                        }
                    } header: {
                        if let title = section.title {
                            Text("\(title) · \(section.assets.count)")
                                .font(.subheadline.weight(.semibold)).padding(.horizontal, 12).padding(.vertical, 6)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .background(.bar)
                        }
                    }
                }
            }
        }
        .id(library.revision)
        .onChange(of: isSelecting) { skimming = nil }
    }

    private var defaultSections: [AssetSection] {
        let videos = library.videos
        return [AssetSection(id: "all", title: nil, assets: (0..<videos.count).map { videos.object(at: $0) })]
    }

    @ViewBuilder private func cell(_ asset: PHAsset) -> some View {
        let id = asset.localIdentifier
        AssetCell(
            library: library, asset: asset,
            edited: store.isEdited(asset: asset.localIdentifier),
            order: selection.firstIndex(of: id).map { $0 + 1 },
            dimmed: excluded.contains(id),
            // in Select mode every selected video keeps skimming; otherwise only the one tapped
            skimming: isSelecting ? selection.contains(id) : skimming == id
        )
        .onTapGesture {
            guard !excluded.contains(id) else { return }
            if isSelecting {
                if let i = selection.firstIndex(of: id) { selection.remove(at: i) } else { selection.append(id) }
            } else if skimming == id {
                onOpen(asset)                       // second tap on the skimming video: edit it
            } else {
                skimming = id                       // first tap: select it and skim through it
            }
        }
    }
}

struct AssetCell: View {
    let library: PhotoLibrary
    let asset: PHAsset
    let edited: Bool
    let order: Int?
    var dimmed = false
    /// While skimming, the thumbnail shows the video every 10 s, one frame after another.
    var skimming = false
    @State private var image: UIImage?
    @State private var frames: [(time: Double, image: UIImage)] = []
    @State private var index = 0
    /// A video shorter than 10 s has nothing to skip: it just plays (muted, looping) in its own thumbnail.
    @State private var player: AVPlayer?

    var body: some View {
        Color(.secondarySystemFill)
            .aspectRatio(1, contentMode: .fit)
            .overlay {
                if skimming, let player {
                    PlayerView(player: player, gravity: .resizeAspectFill)
                } else if skimming, !frames.isEmpty {
                    Image(uiImage: frames[index].image).resizable().scaledToFill()
                } else if let image {
                    Image(uiImage: image).resizable().scaledToFill()
                }
            }
            .overlay(alignment: .bottomTrailing) {
                Text(formatDuration(asset.duration)).font(.caption2).fontWeight(.semibold).foregroundStyle(.white)
                    .shadow(radius: 2).padding(5)
            }
            .overlay(alignment: .bottomLeading) {
                if skimming, !frames.isEmpty {
                    Text(formatDuration(frames[index].time)).font(.caption2.monospacedDigit().weight(.bold)).foregroundStyle(.white)
                        .padding(.horizontal, 5).padding(.vertical, 2).background(.black.opacity(0.55), in: Capsule()).padding(5)
                }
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
                        .background(Color.selectionGreen, in: Circle()).overlay(Circle().stroke(.white, lineWidth: 1.5)).padding(5)
                }
            }
            .overlay { if order != nil || skimming { Rectangle().strokeBorder(Color.selectionGreen, lineWidth: 3) } }   // inside the cell: a full 3 pt, not half of it clipped
            .overlay { if dimmed { Color(.systemBackground).opacity(0.65) } }
            .clipped()
            .contentShape(Rectangle())
            .accessibilityElement(children: .ignore)
            .accessibilityIdentifier("asset-cell")
            .accessibilityValue(skimming ? tr("skimming", "훑어보는 중") : "")
            .accessibilityLabel(tr("Video, \(formatDuration(asset.duration))", "비디오, \(formatDuration(asset.duration))") + (edited ? tr(", edited", ", 편집됨") : ""))
            .accessibilityAddTraits(.isButton)
            .task(id: asset.localIdentifier) { image = await library.thumbnail(for: asset, side: 300) }
            .task(id: skimming) { await skim() }
    }

    /// Makes one small frame every 10 s, then cycles them until the cell stops skimming (the task is cancelled).
    private func skim() async {
        guard skimming else { frames = []; index = 0; player?.pause(); player = nil; return }
        if asset.duration < 10 { await playShort(); return }
        if frames.isEmpty { frames = await skimFrames() }
        guard !frames.isEmpty else { return }
        while skimming, !Task.isCancelled {
            try? await Task.sleep(nanoseconds: 900_000_000)
            guard skimming, !Task.isCancelled else { return }
            index = (index + 1) % frames.count
        }
    }

    /// Plays a short video in the cell until the cell stops skimming (the task is cancelled). Only plain on-device files.
    private func playShort() async {
        guard let video = await library.localFileIfAvailable(for: asset) else { return }
        let item = AVPlayerItem(asset: video)
        let p = AVPlayer(playerItem: item)
        p.isMuted = true
        player = p
        p.play()
        for await _ in NotificationCenter.default.notifications(named: .AVPlayerItemDidPlayToEndTime, object: item) {
            if Task.isCancelled { break }
            await p.seek(to: .zero)
            p.play()
        }
        p.pause()
        if player === p { player = nil }
    }

    private func skimFrames() async -> [(time: Double, image: UIImage)] {
        guard let video = await library.localFileIfAvailable(for: asset) else { return [] }
        let generator = AVAssetImageGenerator(asset: video)
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: 300, height: 300)
        generator.requestedTimeToleranceBefore = .positiveInfinity
        generator.requestedTimeToleranceAfter = .positiveInfinity
        var result: [(time: Double, image: UIImage)] = []
        var t = 0.0
        let end = asset.duration
        while t < max(end, 0.1), result.count < 60 {            // at most 60 small frames (10 minutes at 10 s)
            if Task.isCancelled { return [] }
            if let cg = try? await generator.image(at: CMTime(seconds: t, preferredTimescale: 600)).image {
                result.append((t, UIImage(cgImage: cg)))
            }
            t += 10
        }
        return result
    }
}

/// A plain thumbnail, for the merge strip.
struct ThumbnailTile: View {
    let library: PhotoLibrary
    let asset: PHAsset
    @State private var image: UIImage?

    var body: some View {
        Color(.secondarySystemFill)
            .overlay { if let image { Image(uiImage: image).resizable().scaledToFill() } }
            .clipped()
            .task(id: asset.localIdentifier) { image = await library.thumbnail(for: asset, side: 120) }
    }
}

struct AddClipsSheet: View {
    let library: PhotoLibrary
    let exclude: Set<String>
    /// Added videos always go in at the playhead (move to the end first to append).
    let onAdd: ([PHAsset]) -> Void
    @Environment(\.dismiss) private var dismiss
    @Environment(ProjectStore.self) private var store
    @State private var selection: [String] = []

    var body: some View {
        NavigationStack {
            AlbumGrid(library: library, store: store, isSelecting: true, selection: $selection, excluded: exclude) { _ in }
                .navigationTitle(tr("Add videos", "영상 추가"))
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button(tr("Cancel", "취소")) { dismiss() } }
                    ToolbarItem(placement: .confirmationAction) {
                        Button(tr("Add (\(selection.count))", "추가 (\(selection.count))")) {
                            onAdd(selection.compactMap { library.asset(id: $0) })
                            dismiss()
                        }
                        .disabled(selection.isEmpty)
                    }
                }
        }
    }
}

extension Color {
    /// The green of a selected video: saturated and dark enough to read on bright and dark thumbnails alike.
    static let selectionGreen = Color(red: 0.0, green: 0.68, blue: 0.16)
}
