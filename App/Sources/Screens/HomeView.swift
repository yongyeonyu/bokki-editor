import BOKKICore
import Photos
import SwiftUI

/// The first screen: the videos of the library as a grid, newest first. Tap one to edit it; hold one to skim it.
/// Select picks several videos to merge. Projects and settings open from the top bar and can be closed again.
struct HomeView: View {
    let library: PhotoLibrary
    let store: ProjectStore
    @Binding var isSelecting: Bool
    @Binding var selection: [String]
    let onOpen: (PHAsset) -> Void
    let onMerge: ([PHAsset]) -> Void
    let onProjects: () -> Void
    let onSettings: () -> Void
    let shapes: ShapeCache
    @Binding var group: GroupMode
    @Binding var filter: VideoFilter
    let places: PlaceNames
    /// The selected tab (a group's section id) while grouping is on.
    @Binding var tab: String?
    /// The ids of the videos the grid currently lists, in order: the editor pages through these on swipe.
    @Binding var visibleOrder: [String]
    /// Picker mode (opened from the editor's +): Select is always on, the button adds the picked videos, and the top bar has a close button.
    var addMode = false
    /// What the editor is picking for: the button names the result ("Add the sound of 1 video", not "Add 1 video").
    var purpose: PickPurpose = .clips
    /// Videos already in the project: they cannot be picked again.
    var excluded: Set<String> = []
    var onClose: (() -> Void)?

    /// What the grid shows depends on these; the (whole-library) grouping is redone only when one of them changes.
    private struct SectionKey: Hashable {
        var revision: Int, group: GroupMode, filter: VideoFilter, shapes: Int, places: Int
    }
    @State private var sections: [AssetSection] = []
    @State private var showFiles = false
    @State private var importing: String?
    @State private var importError: String?

    var body: some View {
        VStack(spacing: 0) {
            topBar
            controls
            if group != .none, !sections.isEmpty { tabBar }
            if group == .trip, let trip = shownSections?.first, trip.id.hasPrefix("trip-"),
               trip.assets.first?.creationDate != nil {
                tripActions(trip)
            }
            AlbumGrid(library: library, store: store, isSelecting: isSelecting, selection: $selection, excluded: excluded,
                      sections: shownSections, onOpen: onOpen,
                      onEnterSelect: { asset in isSelecting = true; selection = [asset.localIdentifier] })
                .accessibilityIdentifier("homeGrid")
            if isSelecting { mergeBar }
        }
        .background(Color(.systemBackground))
        .onAppear { if addMode { isSelecting = true; selection = [] } }
        .task(id: SectionKey(revision: library.revision, group: group, filter: filter, shapes: shapes.version, places: places.version)) {
            try? await Task.sleep(nanoseconds: 120_000_000)         // answers arriving in a burst are folded into one pass
            guard !Task.isCancelled else { return }
            sections = AlbumSections.make(videos, group: group, filter: filter, places: places, shapes: shapes)
            visibleOrder = (shownSections ?? []).flatMap { $0.assets.map(\.localIdentifier) }
        }
        .onChange(of: tab) { visibleOrder = (shownSections ?? []).flatMap { $0.assets.map(\.localIdentifier) } }
        .fileImporter(isPresented: $showFiles, allowedContentTypes: ExternalVideoImport.allowedContentTypes, allowsMultipleSelection: true) { result in
            guard case .success(let urls) = result, !urls.isEmpty else { return }
            Task { await importFiles(urls) }
        }
        .overlay {
            if let importing {
                BKProgressCard(title: importing, accessibilityID: "importProgress")
            }
        }
        .alert(tr("Couldn't add the video", "영상을 추가하지 못했습니다"), isPresented: Binding(get: { importError != nil }, set: { if !$0 { importError = nil } })) {
            Button(tr("OK", "확인"), role: .cancel) {}
        } message: {
            Text(importError ?? "")
        }
    }

    /// Reads the picked files one by one, adds each to the library, and opens it when it is the only one.
    /// Files AVFoundation cannot read are decoded by the FFmpeg bridge and re-encoded first, so the import
    /// can take a while on a long video; the overlay says what it is doing.
    private func importFiles(_ urls: [URL]) async {
        var added: [PHAsset] = []
        for url in urls {
            importing = tr("Reading \(url.lastPathComponent)…", "\(url.lastPathComponent) 읽는 중…")
            do {
                added.append(try await ExternalVideoImport.add(url, library: library) { importing = $0 }.asset)
            } catch {
                importError = error.localizedDescription
            }
        }
        importing = nil
        guard !added.isEmpty else { return }
        library.reload()
        if added.count == 1, !isSelecting { onOpen(added[0]) }
    }

    /// Without grouping the whole library; with grouping only the selected tab's videos (the tab bar names them).
    private var shownSections: [AssetSection]? {
        guard !sections.isEmpty else { return nil }
        guard group != .none else { return sections }
        let current = sections.first { $0.id == tab } ?? sections[0]
        return [AssetSection(id: current.id, title: nil, assets: current.assets)]
    }

    /// One tab per group (a place, a date, a format, landscape/portrait), each with its number of videos.
    private var tabBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                ForEach(sections) { section in
                    let selected = (sections.first { $0.id == tab } ?? sections[0]).id == section.id
                    Button { tab = section.id } label: {
                        Text("\(section.title ?? "") · \(section.assets.count)").font(.footnote.weight(.semibold)).lineLimit(1)
                            .padding(.horizontal, 12).padding(.vertical, 7)
                            .foregroundStyle(selected ? Color.accentColor : Color.secondary)
                            .overlay(alignment: .bottom) { Rectangle().fill(selected ? Color.accentColor : .clear).frame(height: 2) }
                    }
                    .accessibilityAddTraits(selected ? .isSelected : [])
                    .accessibilityIdentifier("groupTab")
                }
            }
            .padding(.horizontal, 12)
        }
        .padding(.bottom, 4)
    }

    private var videos: [PHAsset] {
        let all = library.videos
        return (0..<all.count).map { all.object(at: $0) }
    }

    private func tripActions(_ trip: AssetSection) -> some View {
        let chosen = Set(selection)
        let available = trip.assets.map(\.localIdentifier).filter { !excluded.contains($0) && !chosen.contains($0) }
        return HStack {
            Text(tr("Shots within 36 hours of each other, oldest first.",
                    "촬영 간격이 36시간 이내인 영상들을 시간순으로 묶었어요."))
                .font(.caption).foregroundStyle(.secondary)
            Spacer()
            Button(tr("Select \(available.count)", "\(available.count)개 선택")) {
                isSelecting = true
                selection.append(contentsOf: available)
            }
            .disabled(available.isEmpty).buttonStyle(.bordered)
            .accessibilityIdentifier("selectTrip")
        }
        .padding(.horizontal).padding(.bottom, 6)
    }

    /// Group menu and filter chips. Both only change what is listed; the selection and the merge order stay as they are.
    private var controls: some View {
        HStack(spacing: BKSpacing.sm) {
            Menu {
                Picker(tr("Group", "묶기"), selection: $group) {
                    ForEach(GroupMode.allCases) { Text($0.title).tag($0) }
                }
            } label: {
                Label(group.title, systemImage: "rectangle.3.group")
                    .font(BKFont.subhead)
                    .bkMaterialPill()
            }
            .tint(.primary)
            .accessibilityIdentifier("groupMenu")
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: BKSpacing.sm) {
                    ForEach(VideoFilter.allCases) { f in
                        BKChip(title: f.title, style: .solid, isSelected: filter == f) { filter = f }
                    }
                }
            }
        }
        .padding(.horizontal, BKSpacing.md)
        .padding(.bottom, 6)
    }

    private var topBar: some View {
        HStack(spacing: BKSpacing.sm) {
            if addMode {
                BKIconButton(systemImage: "xmark", accessibilityLabel: tr("Close", "닫기"), accessibilityID: "closePicker") { onClose?() }
            } else {
                BKIconButton(systemImage: "folder", accessibilityLabel: tr("Projects", "프로젝트"), accessibilityID: "openProjects") { onProjects() }
                BKIconButton(systemImage: "square.and.arrow.down", isEnabled: importing == nil,
                             accessibilityLabel: tr("Import from Files", "파일에서 가져오기"), accessibilityID: "importFiles") { showFiles = true }
            }
            Spacer()
            if isSelecting {
                Text(tr("\(selection.count) selected", "\(selection.count)개 선택")).font(BKFont.caption).foregroundStyle(BKColor.labelSecondary)
            }
            Spacer()
            if !addMode {
                BKChip(title: isSelecting ? tr("Cancel", "취소") : tr("Select", "선택"),
                       isSelected: isSelecting, accessibilityID: "selectVideos") {
                    isSelecting.toggle(); selection = []
                }
                BKIconButton(systemImage: "gearshape", accessibilityLabel: tr("Settings", "설정"), accessibilityID: "openSettings") { onSettings() }
            }
        }
        .padding(.horizontal, BKSpacing.lg)
        .padding(.vertical, BKSpacing.sm)
    }

    /// The selected videos in merge order: press and drag a tile to move it; the merge plays them in this order.
    private var mergeBar: some View {
        VStack(spacing: 8) {
            if !selection.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(Array(selection.enumerated()), id: \.element) { index, id in
                            strip(index: index, id: id)
                        }
                    }
                    .padding(.horizontal, 12)
                }
                .frame(height: 56)
                // with one video there is no order to change
                if selection.count > 1 {
                    Text(tr("Press and drag to change the order", "길게 눌러 끌면 순서를 바꿀 수 있어요"))
                        .font(BKFont.caption).foregroundStyle(BKColor.labelSecondary)
                }
            }
            BKPrimaryButton(title: selection.isEmpty ? tr("Pick videos", "영상을 고르세요")
                              : addMode ? purpose.addTitle(selection.count)
                              : selection.count == 1 ? tr("Edit this video", "이 영상 편집")
                              : tr("Merge \(selection.count) videos", "영상 \(selection.count)개 합치기"),
                            systemImage: addMode ? "plus" : selection.count < 2 ? "scissors" : "rectangle.stack.badge.plus",
                            isEnabled: !selection.isEmpty, accessibilityID: "mergeVideos") {
                let assets = selection.compactMap { library.asset(id: $0) }
                if assets.count == 1, !addMode { onOpen(assets[0]) } else { onMerge(assets) }
            }
            .padding(.horizontal, BKSpacing.lg)
        }
        .padding(.vertical, BKSpacing.sm)
        .background(BKMaterial.bar)
    }

    private func strip(index: Int, id: String) -> some View {
        Group {
            if let asset = library.asset(id: id) {
                ThumbnailTile(library: library, asset: asset)
            }
        }
        .frame(width: 56, height: 56)
        .overlay(alignment: .topLeading) {
            Text("\(index + 1)").font(BKFont.nano).foregroundStyle(BKColor.onMedia)
                .frame(width: 18, height: 18).background(BKColor.pick, in: Circle()).padding(3)
        }
        .clipShape(RoundedRectangle(cornerRadius: BKRadius.sm + 1))
        .draggable(id)
        .dropDestination(for: String.self) { items, _ in
            guard let moving = items.first, let from = selection.firstIndex(of: moving), let to = selection.firstIndex(of: id), from != to else { return false }
            withAnimation(BKMotion.standard) { selection.move(fromOffsets: IndexSet(integer: from), toOffset: to > from ? to + 1 : to) }
            return true
        }
    }
}

/// Why the editor opened the album: the same grid adds cuts, overlays or the sound of a video.
enum PickPurpose {
    case clips, overlay, sound

    func addTitle(_ n: Int) -> String {
        let s = n == 1 ? "" : "s"
        switch self {
        case .clips: return tr("Add \(n) video\(s)", "영상 \(n)개 추가")
        case .overlay: return tr("Add \(n) overlay\(s)", "오버레이 \(n)개 추가")
        case .sound: return tr("Add the sound of \(n) video\(s)", "영상 \(n)개의 소리 추가")
        }
    }
}
