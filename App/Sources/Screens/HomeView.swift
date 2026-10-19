import BOKKICore
import Photos
import SwiftUI

/// The first screen: the videos of the library as a grid, newest first. Tap one to edit it; hold one to skim it.
/// Select picks several videos to merge. Projects and settings open from the top bar and can be closed again.
struct HomeView: View {
    @Environment(ProStore.self) private var pro
    let library: PhotoLibrary
    let store: ProjectStore
    @Binding var isSelecting: Bool
    @Binding var selection: [String]
    let onOpen: (PHAsset) -> Void
    let onMerge: ([PHAsset]) -> Void
    let onProjects: () -> Void
    let onSettings: () -> Void
    let onTrial: () -> Void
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
    /// Videos already in the project: they cannot be picked again.
    var excluded: Set<String> = []
    var onClose: (() -> Void)?

    /// What the grid shows depends on these; the (whole-library) grouping is redone only when one of them changes.
    private struct SectionKey: Hashable {
        var revision: Int, group: GroupMode, filter: VideoFilter, shapes: Int, places: Int
    }
    @State private var sections: [AssetSection] = []

    var body: some View {
        VStack(spacing: 0) {
            topBar
            controls
            if group != .none, !sections.isEmpty { tabBar }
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

    /// Group menu and filter chips. Both only change what is listed; the selection and the merge order stay as they are.
    private var controls: some View {
        HStack(spacing: 8) {
            Menu {
                Picker(tr("Group", "묶기"), selection: $group) {
                    ForEach(GroupMode.allCases) { Text($0.title).tag($0) }
                }
            } label: {
                Label(group.title, systemImage: "rectangle.3.group").font(.footnote.weight(.semibold))
                    .padding(.horizontal, 12).padding(.vertical, 7).background(.regularMaterial, in: Capsule())
            }
            .tint(.primary)
            .accessibilityIdentifier("groupMenu")
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(VideoFilter.allCases) { f in
                        Button { filter = f } label: {
                            Text(f.title).font(.footnote.weight(.semibold)).padding(.horizontal, 12).padding(.vertical, 7)
                                .foregroundStyle(filter == f ? Color(.systemBackground) : Color.primary)
                                .background(filter == f ? Color.primary : Color(.secondarySystemFill), in: Capsule())
                        }
                        .accessibilityAddTraits(filter == f ? .isSelected : [])
                    }
                }
            }
        }
        .padding(.horizontal, 12)
        .padding(.bottom, 6)
    }

    private var topBar: some View {
        HStack {
            if addMode {
                Button { onClose?() } label: { Image(systemName: "xmark").frame(width: 44, height: 44) }
                    .glass().accessibilityLabel(tr("Close", "닫기")).accessibilityIdentifier("closePicker")
            } else {
                Button(action: onProjects) { Image(systemName: "folder").frame(width: 44, height: 44) }
                    .glass().accessibilityLabel(tr("Projects", "프로젝트")).accessibilityIdentifier("openProjects")
            }
            Spacer()
            if isSelecting {
                Text(tr("\(selection.count) selected", "\(selection.count)개 선택")).font(.subheadline).foregroundStyle(.secondary)
            } else if pro.isTrialActive && !pro.isPro {
                Button(action: onTrial) {
                    Label(tr("Trial · \(pro.trialDaysLeft)d left", "체험 · \(pro.trialDaysLeft)일 남음"), systemImage: "clock").font(.footnote).padding(.horizontal, 12).padding(.vertical, 8)
                }
                .tint(.primary).background(.regularMaterial, in: Capsule())
            }
            Spacer()
            if !addMode {
                Button(isSelecting ? tr("Cancel", "취소") : tr("Select", "선택")) { isSelecting.toggle(); selection = [] }
                    .font(.subheadline.weight(.semibold)).padding(.horizontal, 14).padding(.vertical, 9)
                    .tint(.primary).background(.regularMaterial, in: Capsule())
                    .accessibilityIdentifier("selectVideos")
                Button(action: onSettings) { Image(systemName: "gearshape").frame(width: 44, height: 44) }
                    .glass().accessibilityLabel(tr("Settings", "설정")).accessibilityIdentifier("openSettings")
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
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
                Text(tr("Press and drag to change the order", "길게 눌러 끌면 순서를 바꿀 수 있어요"))
                    .font(.caption2).foregroundStyle(.secondary)
            }
            Button {
                let assets = selection.compactMap { library.asset(id: $0) }
                if assets.count == 1, !addMode { onOpen(assets[0]) } else { onMerge(assets) }
            } label: {
                Label(selection.isEmpty ? tr("Pick videos", "영상을 고르세요")
                      : addMode ? tr("Add \(selection.count) video\(selection.count == 1 ? "" : "s")", "영상 \(selection.count)개 추가")
                      : selection.count == 1 ? tr("Edit this video", "이 영상 편집")
                      : tr("Merge \(selection.count) videos", "영상 \(selection.count)개 합치기"),
                      systemImage: addMode ? "plus" : selection.count < 2 ? "scissors" : "rectangle.stack.badge.plus")
                    .font(.headline).frame(maxWidth: .infinity).padding(.vertical, 14)
            }
            .buttonStyle(.borderedProminent)
            .disabled(selection.isEmpty)
            .padding(.horizontal, 16)
            .accessibilityIdentifier("mergeVideos")
        }
        .padding(.vertical, 8)
        .background(.bar)
    }

    private func strip(index: Int, id: String) -> some View {
        Group {
            if let asset = library.asset(id: id) {
                ThumbnailTile(library: library, asset: asset)
            }
        }
        .frame(width: 56, height: 56)
        .overlay(alignment: .topLeading) {
            Text("\(index + 1)").font(.caption2.bold()).foregroundStyle(.white)
                .frame(width: 18, height: 18).background(Color.selectionGreen, in: Circle()).padding(3)
        }
        .clipShape(RoundedRectangle(cornerRadius: 6))
        .draggable(id)
        .dropDestination(for: String.self) { items, _ in
            guard let moving = items.first, let from = selection.firstIndex(of: moving), let to = selection.firstIndex(of: id), from != to else { return false }
            withAnimation { selection.move(fromOffsets: IndexSet(integer: from), toOffset: to > from ? to + 1 : to) }
            return true
        }
    }
}

private extension View {
    func glass() -> some View { self.tint(.primary).background(.regularMaterial, in: Circle()) }
}
