import AVFoundation
import BOKKICore
import SwiftUI

// MARK: - Sound effects

/// One of the app's own sound effects (`Resources/SFX`, made by `tools/make_sfx.py`).
struct BuiltInSound: Identifiable, Decodable {
    let id: String
    let file: String
    let en: String
    let ko: String
    let seconds: Double

    var name: String { tr(en, ko) }
    var url: URL? { Bundle.main.url(forResource: (file as NSString).deletingPathExtension, withExtension: (file as NSString).pathExtension) }

    private struct Listing: Decodable { let effects: [BuiltInSound] }
    /// The effects listed in `sfx.json` whose files are in the app.
    static let all: [BuiltInSound] = {
        guard let url = Bundle.main.url(forResource: "sfx", withExtension: "json"), let data = try? Data(contentsOf: url),
              let listing = try? JSONDecoder().decode(Listing.self, from: data) else { return [] }
        return listing.effects.filter { $0.url != nil }
    }()
}

/// Opening a sound can synchronously activate the audio session. Serialize previews off the UI thread.
private actor EffectPreview {
    private var current: AVAudioPlayer?

    func listen(to url: URL) async {
        guard !Task.isCancelled, let player = try? AVAudioPlayer(contentsOf: url), !Task.isCancelled else { return }
        current?.stop()
        current = player
        defer {
            if current === player {
                player.stop()
                current = nil
            }
        }
        guard player.play() else { return }
        try? await Task.sleep(for: .seconds(max(0.4, player.duration + 0.1)))
    }
}

/// Short sounds to put at the playhead: the app's own (tap to hear one, + to put it in) or a file of the user's.
struct SoundEffectSheet: View {
    let add: (BuiltInSound) -> Void
    let importFile: (() -> Void)?
    private var dismiss = BKDismiss()
    @State private var preview = EffectPreview()
    @State private var audition: Task<Void, Never>?
    @State private var playing: String?
    @State private var search = ""
    @State private var family = ""
    private var matches: [BuiltInSound] {
        BuiltInSound.all.filter { item in
            (family.isEmpty || (family == "basic" ? !item.id.contains("-") : item.id.hasPrefix(family))) &&
            (search.isEmpty || (item.en + " " + item.ko).localizedCaseInsensitiveContains(search))
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Button(tr("Close", "닫기")) { dismiss() }.foregroundStyle(.secondary)
                Spacer()
                Text(tr("Sound effects", "효과음")).font(.headline)
                Spacer()
                Button(tr("Close", "닫기")) {}.hidden()
            }
            .padding(.horizontal, 16).padding(.top, 14).padding(.bottom, 6)
            Text(importFile == nil
                 ? tr("Tap to listen. Use + to choose a sound, then pick a sticker.", "눌러서 들어 보세요. +로 소리를 고른 뒤 스티커를 누르면 함께 들어가요.")
                 : tr("Tap a sound to hear it. + puts it where the playhead is.", "소리를 누르면 들어 볼 수 있습니다. +를 누르면 재생 위치에 들어갑니다."))
                .font(.footnote).foregroundStyle(.secondary).padding(.horizontal, 16).padding(.bottom, 8)
            HStack {
                TextField(tr("Find sounds", "효과음 검색"), text: $search).textFieldStyle(.roundedBorder)
                Picker(tr("Category", "분류"), selection: $family) {
                    Text(tr("All", "전체")).tag("")
                    Text(tr("Basics", "기본")).tag("basic")
                    ForEach(BuiltInSound.all.filter { $0.id.hasSuffix("-1") }) { effect in
                        Text(String(effect.name.dropLast(2))).tag(String(effect.id.dropLast()))
                    }
                }
            }.padding(.horizontal).padding(.bottom, 8)
            Divider().overlay(Color.white.opacity(0.08))
            ScrollView {
                LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)], spacing: 10) {
                    ForEach(matches) { sound in row(sound) }
                }
                .padding(16)
                if let importFile {
                    Button { importFile() } label: {
                        Label(tr("Import from Files…", "파일에서 불러오기…"), systemImage: "folder")
                            .frame(maxWidth: .infinity, minHeight: 44)
                    }
                    .buttonStyle(.bordered)
                    .padding(.horizontal, 16).padding(.bottom, 16)
                    .accessibilityIdentifier("sfxImport")
                }
            }
        }
        .background(Color(white: 0.11))
        .preferredColorScheme(.dark)
        .onDisappear { stopPreview() }
        .analyticsScreen(.musicPicker, back: .editor)
    }

    private func row(_ sound: BuiltInSound) -> some View {
        HStack(spacing: 0) {
            Button { hear(sound) } label: {
                HStack(spacing: 8) {
                    Image(systemName: playing == sound.id ? "speaker.wave.2.fill" : "play.fill").font(.system(size: 13)).frame(width: 20)
                    Text(sound.name).font(.subheadline.weight(.medium)).lineLimit(1)
                    Spacer(minLength: 0)
                }
                .padding(.leading, 12).frame(maxWidth: .infinity, minHeight: 48).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("sfxHear-\(sound.id)")
            .accessibilityLabel(String(format: tr("Hear %@", "%@ 들어 보기"), sound.name))
            Button { stopPreview(); add(sound); dismiss() } label: {
                Image(systemName: "plus").font(.system(size: 15, weight: .bold)).foregroundStyle(.black)
                    .frame(width: 32, height: 32).background(Color.orange, in: Circle())
                    .frame(width: 48, height: 48).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("sfxAdd-\(sound.id)")
            .accessibilityLabel(String(format: tr("Add %@", "%@ 넣기"), sound.name))
        }
        .background(Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: BKRadius.lg, style: .continuous))
    }

    private func hear(_ sound: BuiltInSound) {
        guard let url = sound.url else { return }
        audition?.cancel()
        playing = sound.id
        audition = Task {
            await preview.listen(to: url)
            if !Task.isCancelled { playing = nil }
        }
    }

    private func stopPreview() {
        audition?.cancel()
        audition = nil
        playing = nil
    }
}
