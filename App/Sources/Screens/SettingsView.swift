import BOKKICore
import SwiftUI

struct SettingsView: View {
    let library: PhotoLibrary
    @Environment(AppSettings.self) private var settings
    @State private var diagnostic = AssetDiagnostic()
    @State private var showDiagnostic = false

    var body: some View {
        @Bindable var settings = settings
        NavigationStack {
            Form {
                Section {
                    Picker(tr("Language", "언어"), selection: $settings.languageChoice) {
                        Text(tr("Automatic (device language)", "자동 (기기 언어)")).tag(AppSettings.LanguageChoice.system)
                        Text(AppLanguage.en.displayName).tag(AppSettings.LanguageChoice.en)
                        Text(AppLanguage.ko.displayName).tag(AppSettings.LanguageChoice.ko)
                    }
                    .pickerStyle(.inline)
                    .labelsHidden()
                } header: {
                    Text(tr("Language", "언어"))
                } footer: {
                    Text(tr("Changes the app's menus and messages right away.", "앱의 메뉴와 메시지가 바로 바뀝니다."))
                }

                Section {
                    Button(tr("Run library diagnostic", "라이브러리 진단 실행")) {
                        showDiagnostic = true
                        Task { await diagnostic.run() }
                    }
                } header: {
                    Text(tr("Diagnostics", "진단"))
                } footer: {
                    Text(tr("Checks, read-only, how each video in your library is stored (slow-motion, edited, iCloud). Nothing is changed or sent anywhere.", "라이브러리의 영상이 어떻게 저장되어 있는지(슬로모션, 편집됨, iCloud) 읽기 전용으로 확인합니다. 아무것도 바꾸거나 전송하지 않습니다."))
                }

                Section {
                    LabeledContent(tr("Version", "버전"), value: Self.version)
                } header: {
                    Text(tr("About", "정보"))
                } footer: {
                    Text(tr("Lossless first. Your originals are never modified, and your photos never leave this device.", "무손실 우선. 원본은 절대 변경되지 않고, 사진은 이 기기를 벗어나지 않습니다."))
                }
            }
            .navigationTitle(tr("Settings", "설정"))
            .sheet(isPresented: $showDiagnostic) {
                NavigationStack {
                    ScrollView {
                        Text(diagnostic.isRunning ? tr("Checking…", "확인하는 중…") : diagnostic.log)
                            .font(.system(size: 11, design: .monospaced))
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding()
                            .textSelection(.enabled)
                    }
                    .navigationTitle(tr("Library diagnostic", "라이브러리 진단"))
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement: .confirmationAction) { Button(tr("Done", "완료")) { showDiagnostic = false } }
                        if let url = diagnostic.outputURL, !diagnostic.isRunning {
                            ToolbarItem(placement: .topBarLeading) { ShareLink(item: url) }
                        }
                    }
                }
            }
        }
    }

    private static var version: String {
        let info = Bundle.main.infoDictionary
        return "\(info?["CFBundleShortVersionString"] as? String ?? "0") (\(info?["CFBundleVersion"] as? String ?? "0"))"
    }
}
