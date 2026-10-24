import BOKKICore
import SwiftUI

/// A third-party component that ships inside the app, with the text file that documents it.
struct OpenSourceComponent: Identifiable, Hashable {
    let id: String
    let name: String
    let version: String
    let licence: String
    let summary: String
    /// The bundled text file, without its extension.
    let file: String
}

/// What is in the app besides BOKKI's own code. Each entry points at a bundled text file, so the wording of a notice
/// cannot drift away from the licence it quotes.
enum OpenSourceCatalog {
    static let components: [OpenSourceComponent] = [
        OpenSourceComponent(
            id: "ffmpeg",
            name: "FFmpeg",
            version: "8.1.1",
            licence: "LGPL 2.1 or later",
            summary: tr("Reads the video formats the system cannot open (AVI, WMV, MKV, WebM, RM, DV). Decoding only — nothing is encoded with it.",
                        "시스템이 열지 못하는 영상 형식(AVI, WMV, MKV, WebM, RM, DV)을 읽습니다. 디코딩 전용이라 인코딩에는 쓰이지 않습니다."),
            file: "FFmpeg-LGPL-Decode-Bridge"),
        OpenSourceComponent(
            id: "lgpl21",
            name: "GNU LGPL 2.1",
            version: "",
            licence: "",
            summary: tr("The full licence text FFmpeg is used under.", "FFmpeg 사용 조건인 라이선스 전문입니다."),
            file: "LGPL-2.1"),
        OpenSourceComponent(
            id: "lgpl3",
            name: "GNU LGPL 3.0",
            version: "",
            licence: "",
            summary: tr("Offered as the later version the licence allows.", "라이선스가 허용하는 이후 버전으로 함께 제공합니다."),
            file: "LGPL-3.0"),
    ]

    /// The text of a notice, read from the app bundle at the moment it is shown.
    static func text(of component: OpenSourceComponent) -> String {
        guard let url = Bundle.main.url(forResource: component.file, withExtension: "txt"),
              let text = try? String(contentsOf: url, encoding: .utf8)
        else { return tr("The text is missing from this build.", "이 빌드에 문서가 들어 있지 않습니다.") }
        return text
    }
}

/// Settings → About → Open-source notices: what ships inside the app and the terms it ships under.
struct OpenSourceNoticesView: View {
    @State private var opened: OpenSourceComponent?

    var body: some View {
        List {
            Section {
                ForEach(OpenSourceCatalog.components) { component in
                    Button { opened = component } label: {
                        VStack(alignment: .leading, spacing: 3) {
                            HStack(alignment: .firstTextBaseline) {
                                Text(component.name).foregroundStyle(.primary)
                                Spacer()
                                if !component.version.isEmpty {
                                    Text(component.version).font(.footnote).foregroundStyle(.secondary)
                                }
                            }
                            Text(component.summary).font(.footnote).foregroundStyle(.secondary)
                            if !component.licence.isEmpty {
                                Text(component.licence).font(.caption).foregroundStyle(.secondary)
                            }
                        }
                        .padding(.vertical, 2)
                    }
                    .accessibilityIdentifier("notice-\(component.id)")
                }
            } header: {
                Text(tr("Included in this app", "이 앱에 포함된 구성 요소"))
            } footer: {
                Text(tr("The FFmpeg source is unmodified and can be obtained from ffmpeg.org, together with the small bridge and build script that BOKKI adds. The written offer in the FFmpeg notice explains how to ask for a copy.",
                        "FFmpeg 소스는 수정되지 않았으며 ffmpeg.org에서 받을 수 있습니다. BOKKI가 덧붙인 브리지와 빌드 스크립트도 함께 제공됩니다. 사본을 요청하는 방법은 FFmpeg 고지문에 적혀 있습니다."))
            }

            Section {
                Text(tr("Your videos are never uploaded by this app. The only upload, from Settings → iCloud Drive, happens when you tap it.",
                        "이 앱은 영상을 저절로 올리지 않습니다. 설정 → iCloud Drive에서 직접 누를 때만 올라갑니다."))
                    .font(.footnote).foregroundStyle(.secondary)
            }
        }
        .navigationTitle(tr("Open-source notices", "오픈소스 고지"))
        .navigationBarTitleDisplayMode(.inline)
        .sheet(item: $opened) { component in
            NavigationStack {
                ScrollView {
                    Text(OpenSourceCatalog.text(of: component))
                        .font(.system(size: 12, design: .monospaced))
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding()
                }
                .navigationTitle(component.name)
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) { Button(tr("Done", "완료")) { opened = nil } }
                }
            }
        }
    }
}
