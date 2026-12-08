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

    /// Double-tapping a video (outside selection) starts Select mode with it selected.
    var onEnterSelect: ((PHAsset) -> Void)?

    /// The videos whose thumbnails are playing a quick preview, oldest first (one tap starts one; several can run at once).
    @State private var skimming: [String] = []

    /// As many columns as fit at about 110 pt: three on every iPhone (as before), more in a wide iPad window, where three
    /// fixed columns made each thumbnail a third of the screen.
    private let columns = [GridItem(.adaptive(minimum: 110), spacing: 2)]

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
            // every tapped video previews, and in Select mode every selected one too; Select mode does not stop them
            skimming: skimming.contains(id) || (isSelecting && selection.contains(id))
        )
        .onTapGesture(count: 2) {
            guard !excluded.contains(id), !isSelecting, let onEnterSelect else { return }
            onEnterSelect(asset)                    // double tap: Select mode, with this video selected
        }
        .onTapGesture {
            guard !excluded.contains(id) else { return }
            if isSelecting {
                if let i = selection.firstIndex(of: id) { selection.remove(at: i) } else { selection.append(id) }
            } else if skimming.contains(id) {
                skimming.removeAll { $0 == id }     // a tap on a previewing video stops its preview
            } else {
                skimming.append(id)                 // first tap: preview it (the others keep playing)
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
    /// While previewing, the thumbnail plays 2 s of the video, jumps 8 s ahead, plays 2 s, and so on (a video under 10 s
    /// just plays through and loops). Muted, and only for plain on-device files.
    var skimming = false
    @State private var image: UIImage?
    @State private var player: AVPlayer?
    @State private var time = 0.0
    /// The player has a picture on screen; until then the still thumbnail stays up (no grey flash).
    @State private var frameReady = false
    var body: some View {
        Color(.secondarySystemFill)
            .aspectRatio(1, contentMode: .fit)
            .overlay {
                if let image { Image(uiImage: image).resizable().scaledToFill() }
                if skimming, let player {
                    PlayerView(player: player, gravity: .resizeAspectFill, onReadyForDisplay: { frameReady = $0 })
                        .opacity(frameReady ? 1 : 0)
                }
            }
            .overlay(alignment: .bottomTrailing) {
                Text(formatDuration(asset.duration)).font(.caption2).fontWeight(.semibold).foregroundStyle(.white)
                    .shadow(radius: 2).padding(5)
            }
            .overlay(alignment: .bottomLeading) {
                if skimming, player != nil, asset.duration >= 10 {
                    Text(formatDuration(time)).font(.caption2.monospacedDigit().weight(.bold)).foregroundStyle(.white)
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
                        .background(BKColor.pick, in: Circle()).overlay(Circle().stroke(.white, lineWidth: 1.5)).padding(5)
                }
            }
            .overlay { if order != nil || skimming { Rectangle().strokeBorder(BKColor.pick, lineWidth: 3) } }   // inside the cell: a full 3 pt, not half of it clipped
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
            .onChange(of: frameReady) { _, ready in SkimLog.shared.log("[\(String(asset.localIdentifier.prefix(6)))] picture on screen: \(ready)") }
    }

    /// Runs while the cell previews; the task is cancelled when it stops.
    private func skim() async {
        guard skimming else { player?.pause(); player = nil; time = 0; frameReady = false; return }
        let tag = String(asset.localIdentifier.prefix(6))
        let began = Date()
        func ms() -> String { String(format: "%.0f ms", Date().timeIntervalSince(began) * 1000) }
        guard let video = await library.localFileIfAvailable(for: asset) else {
            SkimLog.shared.log("[\(tag)] no plain local file (iCloud or slow-motion): stays a still")
            return
        }
        SkimLog.shared.log("[\(tag)] file ready after \(ms()) (duration \(String(format: "%.1f", asset.duration)) s, \(asset.pixelWidth)x\(asset.pixelHeight))")
        let item = AVPlayerItem(asset: video)
        let p = AVPlayer(playerItem: item)
        p.isMuted = true
        p.automaticallyWaitsToMinimizeStalling = false
        player = p
        SkimLog.shared.playerStarted()
        var watchers: [NSKeyValueObservation] = []
        if SkimLog.enabled {
            watchers.append(item.observe(\.status, options: [.new]) { item, _ in
                var detail = ""
                if let e = item.error as NSError? {
                    detail = " error: \(e.domain) \(e.code)"
                    var inner = e.userInfo[NSUnderlyingErrorKey] as? NSError
                    while let u = inner { detail += " <- \(u.domain) \(u.code)"; inner = u.userInfo[NSUnderlyingErrorKey] as? NSError }
                }
                SkimLog.shared.log("[\(tag)] item status \(item.status.rawValue) after \(ms())\(detail)")
            })
            watchers.append(p.observe(\.timeControlStatus, options: [.new]) { p, _ in
                SkimLog.shared.log("[\(tag)] timeControlStatus \(p.timeControlStatus.rawValue)\(p.reasonForWaitingToPlay.map { " waiting: \($0.rawValue)" } ?? "")")
            })
        }
        let stalls = NotificationCenter.default.addObserver(forName: .AVPlayerItemPlaybackStalled, object: item, queue: nil) { _ in
            SkimLog.shared.log("[\(tag)] PLAYBACK STALLED")
        }
        let failed = NotificationCenter.default.addObserver(forName: .AVPlayerItemFailedToPlayToEndTime, object: item, queue: nil) { note in
            SkimLog.shared.log("[\(tag)] FAILED TO PLAY TO END: \((note.userInfo?[AVPlayerItemFailedToPlayToEndTimeErrorKey] as? NSError).map { "\($0.domain) \($0.code)" } ?? "?")")
        }
        let errorLog = NotificationCenter.default.addObserver(forName: .AVPlayerItemNewErrorLogEntry, object: item, queue: nil) { _ in
            if let e = item.errorLog()?.events.last { SkimLog.shared.log("[\(tag)] error log: \(e.errorDomain) \(e.errorStatusCode) \(e.errorComment ?? "")") }
        }
        defer {
            NotificationCenter.default.removeObserver(failed)
            NotificationCenter.default.removeObserver(errorLog)
            NotificationCenter.default.removeObserver(stalls)
            watchers.forEach { $0.invalidate() }
            p.pause()
            if player === p { player = nil; frameReady = false }
            SkimLog.shared.playerStopped()
            SkimLog.shared.log("[\(tag)] stopped after \(ms())")
        }
        let length = asset.duration
        if length < 10 {                                   // short: just play, and loop
            p.play()
            for await _ in NotificationCenter.default.notifications(named: .AVPlayerItemDidPlayToEndTime, object: item) {
                if Task.isCancelled { return }
                await p.seek(to: .zero)
                p.play()
            }
            return
        }
        // Play 2 s, jump 8 s ahead: one look every 10 s. The jump lands on the nearest key frame AFTER the target
        // (a frame-exact seek into a 4K HEVC clip decodes a whole group of pictures first and stalls the picture),
        // and the player keeps playing across the jump instead of pausing around it.
        var t = 0.0
        await p.seek(to: .zero, toleranceBefore: .zero, toleranceAfter: .positiveInfinity)
        p.play()
        while !Task.isCancelled {
            time = t
            try? await Task.sleep(nanoseconds: 2_000_000_000)
            if Task.isCancelled { return }
            t += 10
            if t + 1 >= length { t = 0 }
            let hop = Date()
            await p.seek(to: CMTime(seconds: t, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .positiveInfinity)
            SkimLog.shared.log(String(format: "[%@] jump to %.0f s took %.0f ms (rate %.1f)", tag, t, Date().timeIntervalSince(hop) * 1000, p.rate))
            if p.rate == 0 { p.play() }
        }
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
    @State private var showFiles = false
    @State private var importing: String?
    @State private var importError: String?

    var body: some View {
        NavigationStack {
            AlbumGrid(library: library, store: store, isSelecting: true, selection: $selection, excluded: exclude) { _ in }
                .navigationTitle(tr("Add videos", "영상 추가"))
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button(tr("Cancel", "취소")) { dismiss() } }
                    ToolbarItem(placement: .topBarTrailing) {
                        Button { showFiles = true } label: { Image(systemName: "folder") }
                            .accessibilityLabel(tr("Add from Files", "파일에서 추가"))
                            .disabled(importing != nil)
                    }
                    ToolbarItem(placement: .confirmationAction) {
                        Button(tr("Add (\(selection.count))", "추가 (\(selection.count))")) {
                            onAdd(selection.compactMap { library.asset(id: $0) })
                            dismiss()
                        }
                        .disabled(selection.isEmpty)
                    }
                }
                .overlay {
                    if let importing {
                        VStack(spacing: 10) {
                            ProgressView()
                            Text(importing).font(.footnote).multilineTextAlignment(.center)
                        }
                        .padding(20)
                        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: BKRadius.xl, style: .continuous))
                    }
                }
                .fileImporter(isPresented: $showFiles, allowedContentTypes: ExternalVideoImport.allowedContentTypes, allowsMultipleSelection: true) { result in
                    guard case .success(let urls) = result, !urls.isEmpty else { return }
                    Task {
                        var assets: [PHAsset] = []
                        for url in urls {
                            importing = tr("Reading \(url.lastPathComponent)…", "\(url.lastPathComponent) 읽는 중…")
                            do {
                                let added = try await ExternalVideoImport.add(url, library: library) { importing = $0 }
                                assets.append(added.asset)
                            } catch {
                                importError = error.localizedDescription
                            }
                        }
                        importing = nil
                        if !assets.isEmpty { onAdd(assets); dismiss() }
                    }
                }
                .alert(tr("Couldn't add the video", "영상을 추가하지 못했습니다"), isPresented: Binding(get: { importError != nil }, set: { if !$0 { importError = nil } })) {
                    Button(tr("OK", "확인"), role: .cancel) {}
                } message: { Text(importError ?? "") }
        }
    }
}

