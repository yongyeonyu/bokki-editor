import BOKKICore
import SwiftUI

struct SettingsView: View {
    let library: PhotoLibrary
    var onClose: (() -> Void)?
    @Environment(AppSettings.self) private var settings
    @Environment(ProStore.self) private var pro
    @State private var showPaywall = false
    @State private var diagnostic = AssetDiagnostic()
    @State private var showDiagnostic = false

    var body: some View {
        @Bindable var settings = settings
        NavigationStack {
            Form {
                Section {
                    if pro.isPro {
                        Label(tr("Unlocked. Thank you!", "잠금 해제됨. 감사합니다!"), systemImage: "checkmark.seal.fill").foregroundStyle(.green)
                    } else if pro.isTrialActive {
                        Label(tr("Free trial: \(pro.trialDaysLeft) day\(pro.trialDaysLeft == 1 ? "" : "s") left", "무료체험: \(pro.trialDaysLeft)일 남음"), systemImage: "clock")
                        Button(tr("Unlock now", "지금 잠금 해제")) { showPaywall = true }
                    } else {
                        Button(tr("Unlock", "잠금 해제")) { showPaywall = true }
                    }
                    Button(tr("Restore purchase", "구매 복원")) { Task { await pro.restore() } }.disabled(pro.isWorking)
                } header: {
                    Text("BOKKI Editor Pro")
                } footer: {
                    Text(tr("Every feature is free for 7 days. After that, one purchase unlocks BOKKI Editor for good.", "7일 동안 모든 기능이 무료입니다. 이후에는 한 번만 결제하면 계속 사용할 수 있습니다."))
                }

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
                    Toggle(tr("Remove deleted footage at cut starts", "컷 시작의 삭제된 장면 제거"), isOn: $settings.privacyCut)
                } header: {
                    Text(tr("Export", "내보내기"))
                } footer: {
                    Text(tr("A lossless cut has to keep the frames from the previous key frame, hidden, so players can start at the cut. This re-encodes only about the first second of a cut that starts between key frames, so the footage you deleted doesn't stay in the file. Everything else is copied exactly.", "무손실 컷은 재생기가 컷에서 시작할 수 있도록 이전 키프레임부터의 프레임을 숨긴 채 보관해야 합니다. 이 옵션은 키프레임 사이에서 시작하는 컷의 처음 1초 정도만 재인코딩해서, 지운 장면이 파일에 남지 않게 합니다. 나머지는 그대로 복사합니다."))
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
            .toolbar {
                if let onClose { ToolbarItem(placement: .topBarTrailing) { Button(tr("Done", "완료"), action: onClose).fontWeight(.semibold).accessibilityIdentifier("closeSettings") } }
            }
            .sheet(isPresented: $showPaywall) { PaywallSheet(feature: .trialEnded) }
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
