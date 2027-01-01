import BOKKICore
import Photos
import SwiftUI

/// Album picker. Selection belongs to this presentation and survives filter changes.
struct HomeView: View {
    let library: PhotoLibrary
    let store: ProjectStore
    @State private var selection: [String] = []
    let onMerge: ([PHAsset]) -> Void
    let shapes: ShapeCache
    @Binding var group: GroupMode
    @Binding var filter: VideoFilter
    let places: PlaceNames
    /// The selected tab (a group's section id) while grouping is on.
    @Binding var tab: String?
    /// The ids of the videos the grid currently lists, in order: the editor pages through these on swipe.
    @Binding var visibleOrder: [String]
    /// What the editor is picking for: the button names the result ("Add the sound of 1 video", not "Add 1 video").
    var purpose: PickPurpose = .clips
    /// Videos already in the project: they cannot be picked again.
    var excluded: Set<String> = []
    let onClose: () -> Void

    /// What the grid shows depends on these; the (whole-library) grouping is redone only when one of them changes.
    private struct SectionKey: Hashable {
        var revision: Int, group: GroupMode, filter: VideoFilter, shapes: Int, places: Int
    }
    @State private var sections: [AssetSection] = []
    @State private var displayedGroup: GroupMode?
    @State private var displayedFilter: VideoFilter?

    var body: some View {
        VStack(spacing: 0) {
            topBar
            controls
            if filter == .today, displayedFilter == .today, group == .none, displayedGroup == .some(.none),
               purpose == .clips, let today = sections.first {
                todayActions(today)
            }
            if group != .none, !shownSections.isEmpty { tabBar }
            if group == .trip, let trip = shownSections.first, trip.id.hasPrefix("trip-"),
               trip.assets.first?.creationDate != nil {
                tripActions(trip)
            }
            if displayedGroup == group && displayedFilter == filter {
                AlbumGrid(library: library, store: store, selection: $selection, excluded: excluded, sections: shownSections)
                    .accessibilityIdentifier("homeGrid")
            } else {
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            mergeBar
        }
        .background(Color(.systemBackground))
        .task(id: SectionKey(revision: library.revision, group: group, filter: filter, shapes: shapes.version, places: places.version)) {
            if displayedGroup == group && displayedFilter == filter {
                try? await Task.sleep(for: .milliseconds(120)) // coalesce metadata responses only
            }
            guard !Task.isCancelled else { return }
            shapes.refreshIfNeeded()
            displayedGroup = group
            displayedFilter = filter
            sections = AlbumSections.make(videos, group: group, filter: filter, places: places, shapes: shapes)
            visibleOrder = shownSections.flatMap { $0.assets.map(\.localIdentifier) }
        }
        .onDisappear {
            shapes.stopQueuedRequests()
            places.stopQueuedRequests()
        }
        .onChange(of: group) {
            if group != .place { places.stopQueuedRequests() }
            if group != .orientation && filter != .landscape && filter != .portrait { shapes.stopQueuedRequests() }
        }
        .onChange(of: filter) {
            if group != .orientation && filter != .landscape && filter != .portrait { shapes.stopQueuedRequests() }
        }
        .onChange(of: tab) { visibleOrder = shownSections.flatMap { $0.assets.map(\.localIdentifier) } }
    }

    /// Without grouping the whole library; with grouping only the selected tab's videos (the tab bar names them).
    private var shownSections: [AssetSection] {
        guard !sections.isEmpty, displayedGroup == group, displayedFilter == filter else { return [] }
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

    private func todayActions(_ section: AssetSection) -> some View {
        let chosen = Set(selection)
        let available = section.assets.reversed().map(\.localIdentifier).filter { !excluded.contains($0) && !chosen.contains($0) }
        return HStack {
            Text(available.isEmpty ? tr("No more videos from today.", "오늘 촬영한 영상 중 더 고를 영상이 없어요.") :
                    tr("Oldest first. Review before adding.", "촬영 순서로 선택한 뒤 확인하고 추가하세요."))
                .font(.caption).foregroundStyle(.secondary)
            Spacer()
            if !available.isEmpty {
                Button(tr("Select \(available.count)", "\(available.count)개 선택")) {
                    selection.append(contentsOf: available)
                }
                .buttonStyle(.bordered)
                .accessibilityIdentifier("selectToday")
                .accessibilityInputLabels([Text(tr("Select today's videos", "오늘 영상 선택"))])
            }
        }.padding(.horizontal).padding(.bottom, 6)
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
                            .accessibilityInputLabels(f == .today
                                ? [Text(f.title), Text(tr("Today's videos", "오늘 영상")), Text(tr("Filmed today", "오늘 찍은 영상"))]
                                : [Text(f.title)])
                    }
                }
            }
        }
        .padding(.horizontal, BKSpacing.md)
        .padding(.bottom, 6)
    }

    private var topBar: some View {
        HStack(spacing: BKSpacing.sm) {
            BKIconButton(systemImage: "xmark", accessibilityLabel: tr("Close", "닫기"), accessibilityID: "closePicker", action: onClose)
            Spacer()
            Text(tr("\(selection.count) selected", "\(selection.count)개 선택")).font(BKFont.caption).foregroundStyle(BKColor.labelSecondary)
            Spacer()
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
                              : purpose.addTitle(selection.count), systemImage: "plus",
                            isEnabled: !selection.isEmpty, accessibilityID: "mergeVideos") {
                let assets = selection.compactMap { library.asset(id: $0) }
                if !assets.isEmpty { onMerge(assets) }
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
