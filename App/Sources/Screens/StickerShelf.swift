import BOKKICore
import SwiftUI
import CoreText

struct Sticker: Decodable, Identifiable {
    private static let names = Set(library.map(\.id))
    static func isDecoration(_ name: String) -> Bool {
        name.hasPrefix("BOKKI-Title-") || names.contains(name)
    }
    let id, ko, en, glyph, nameKO: String
    var name: String { tr(id.replacingOccurrences(of: "-", with: " "), nameKO) }
    var category: String { tr(en, ko) }
    static let library: [Sticker] = {
        guard let url = Bundle.main.url(forResource: "stickers", withExtension: "json"),
              let data = try? Data(contentsOf: url) else { return [] }
        return (try? JSONDecoder().decode([Sticker].self, from: data)) ?? []
    }()
    static let font: UIFont? = {
        guard let url = Bundle.main.url(forResource: "BokkiSymbols", withExtension: "ttf"),
              let provider = CGDataProvider(url: url as CFURL), let font = CGFont(provider) else { return nil }
        return CTFontCreateWithGraphicsFont(font, 400, nil, nil) as UIFont
    }()
    @MainActor private static let thumbnails: NSCache<NSString, UIImage> = {
        let cache = NSCache<NSString, UIImage>()
        cache.countLimit = 64
        cache.totalCostLimit = 8 * 1024 * 1024
        return cache
    }()

    /// The grid is 54 points wide. Reuse the alpha mask even when the user changes ink.
    @MainActor func thumbnail() -> UIImage? {
        let key = id as NSString
        if let cached = Self.thumbnails.object(forKey: key) { return cached }
        guard let preview = image(.white, pixels: 162), let cg = preview.cgImage else { return nil }
        Self.thumbnails.setObject(preview, forKey: key, cost: cg.bytesPerRow * cg.height)
        return preview
    }

    func image(_ color: UIColor, pixels: CGFloat = 512) -> UIImage? {
        guard let font = Self.font else { return nil }
        let format = UIGraphicsImageRendererFormat()
        format.scale = pixels / 512
        let attrs: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: color]
        let size = (glyph as NSString).size(withAttributes: attrs)
        return UIGraphicsImageRenderer(size: CGSize(width: 512, height: 512), format: format).image { _ in
            (glyph as NSString).draw(at: CGPoint(x: (512-size.width)/2, y: (512-size.height)/2), withAttributes: attrs)
        }
    }
}

struct StickerShelf: View {
    let model: EditorModel
    @Environment(\.dismiss) private var dismiss
    @State private var category = ""
    @State private var query = ""
    @State private var ink = Color.white
    @State private var sound: BuiltInSound?
    @State private var pendingSound: BuiltInSound?
    @State private var choosingSound = false
    @State private var insertion: Task<Void, Never>?
    @State private var cancelling = false
    @AppStorage("BOKKI.stickerFavorites") private var favorites = ""
    @AppStorage("BOKKI.stickerHistory") private var history = ""

    private var filtered: [Sticker] {
        var list = Sticker.library
        if category == "*" { list = list.filter { favorites.split(separator: ",").contains(Substring($0.id)) } }
        else if category == "recent" {
            list = history.split(separator: ",").compactMap { key in Sticker.library.first { $0.id == key } }
        } else if !category.isEmpty { list = list.filter { $0.en == category } }
        return list.filter { query.isEmpty || [$0.id, $0.en, $0.ko, $0.nameKO, $0.name].joined(separator: " ").localizedCaseInsensitiveContains(query) }
    }

    private func insert(_ item: Sticker) {
        guard insertion == nil, let image = item.image(UIColor(ink))?.cgImage else { return }
        let chosen = sound
        insertion = Task {
            let success = await model.addImageOverlay(image: image, name: item.id, sticker: true, sound: chosen)
            if success {
                let recent = history.split(separator: ",").map(String.init).filter { $0 != item.id }
                history = ([item.id] + recent.prefix(19)).joined(separator: ",")
            }
            insertion = nil
            cancelling = false
            if success || !Task.isCancelled { dismiss() }
        }
    }

    private var soundRow: some View {
        HStack {
            Button { choosingSound = true } label: {
                Label(sound?.name ?? tr("Add a sound", "효과음 함께 넣기"),
                      systemImage: sound == nil ? "speaker.badge.plus" : "speaker.wave.2.fill")
                    .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            }
            .accessibilityIdentifier("chooseStickerSound")
            if sound != nil {
                Button { sound = nil } label: { Image(systemName: "xmark.circle.fill").frame(width: 44, height: 44) }
                    .accessibilityLabel(tr("Remove sound", "효과음 빼기"))
                    .accessibilityIdentifier("clearStickerSound")
            } else {
                Text(tr("Optional", "선택")).font(.footnote).foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal, 12)
        .background(.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 12))
        .padding(.horizontal)
    }

    var body: some View {
        NavigationStack {
            VStack {
                HStack {
                    Picker(tr("Category", "분류"), selection: $category) {
                        Text(tr("All", "전체")).tag("")
                        Text(tr("Favorites", "즐겨찾기")).tag("*")
                        Text(tr("Recent", "최근 사용")).tag("recent")
                        ForEach(Set(Sticker.library.map(\.en)).sorted(), id: \.self) { key in
                            Text(Sticker.library.first(where: { $0.en == key })?.category ?? key).tag(key)
                        }
                    }
                    Spacer()
                    ColorPicker(tr("Color", "색상"), selection: $ink, supportsOpacity: false).fixedSize()
                }.padding(.horizontal)
                soundRow
                Text(sound == nil ? tr("Tap to add for up to 3 seconds. Hold to favorite.", "누르면 이 장면에 최대 3초간 표시돼요. 길게 눌러 즐겨찾기에 추가하세요.")
                                  : tr("Tap a sticker to add both to this scene.", "스티커를 누르면 이 장면에 효과음도 함께 들어가요."))
                    .font(.footnote).foregroundStyle(.secondary).padding(.horizontal)
                ScrollView {
                    if filtered.isEmpty {
                        Text(tr("No stickers here. Try another category or search.", "여기에 스티커가 없어요. 분류나 검색어를 바꿔 보세요."))
                            .foregroundStyle(.secondary).padding()
                    }
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 72))]) {
                        ForEach(filtered) { item in
                            Button { insert(item) } label: {
                                if let image = item.thumbnail() {
                                    Image(uiImage: image).renderingMode(.template).resizable().scaledToFit()
                                        .foregroundStyle(ink).frame(width: 54, height: 54)
                                        .padding(8).background(.gray.opacity(0.2), in: RoundedRectangle(cornerRadius: 12))
                                        .contentShape(Rectangle())
                                }
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel(item.name)
                            .accessibilityIdentifier("sticker-" + item.id)
                            .contextMenu {
                                Button(tr("Toggle favorite", "즐겨찾기 추가·해제")) {
                                    var ids = Set(favorites.split(separator: ",").map(String.init))
                                    if !ids.insert(item.id).inserted { ids.remove(item.id) }
                                    favorites = ids.sorted().joined(separator: ",")
                                }
                            }
                        }
                    }.padding(.horizontal)
                }
            }
            .navigationTitle(tr("Stickers", "스티커와 화살표")).navigationBarTitleDisplayMode(.inline)
            .searchable(text: $query, prompt: tr("Name or category", "이름 또는 분류 검색"))
            .toolbar { Button(tr("Close", "닫기")) { dismiss() }.accessibilityIdentifier("closeStickerShelf") }
        }
        .disabled(insertion != nil)
        .interactiveDismissDisabled(insertion != nil)
        .overlay {
            if let insertion {
                VStack(spacing: 12) {
                    ProgressView(cancelling ? tr("Cancelling…", "취소하는 중…") : tr("Adding…", "추가하는 중…"))
                    Button(tr("Cancel", "취소")) {
                        cancelling = true
                        insertion.cancel()
                    }
                    .disabled(cancelling)
                    .accessibilityIdentifier("cancelStickerInsertion")
                }
                .padding()
                .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14))
            }
        }
        .onDisappear { insertion?.cancel() }
        .sheet(isPresented: $choosingSound, onDismiss: {
            // Keep the grid in place until the sound picker has finished dismissing.
            if let pendingSound {
                sound = pendingSound
                self.pendingSound = nil
            }
        }) {
            SoundEffectSheet(add: { pendingSound = $0 }, importFile: nil)
        }
        .preferredColorScheme(.dark)
    }
}
