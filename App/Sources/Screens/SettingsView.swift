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
    @Environment(ProjectStore.self) private var store
    @State private var cloud = CloudFolder()
    @State private var chosenProject: EditProject?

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
                    BKSectionFooter(text: tr("Every feature is free for 7 days. After that, one purchase unlocks BOKKI Editor for good.", "7일 동안 모든 기능이 무료입니다. 이후에는 한 번만 결제하면 계속 사용할 수 있습니다."))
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
                    BKSectionFooter(text: tr("Changes the app's menus and messages right away.", "앱의 메뉴와 메시지가 바로 바뀝니다."))
                }

                Section {
                    Toggle(tr("Smooth sound at cut joins", "컷 이음새 소리 부드럽게"), isOn: $settings.smoothJoins)
                } footer: {
                    BKSectionFooter(text: tr("Adds an 8 ms fade where cuts meet to avoid clicks. The sound at those joins is re-encoded.", "컷이 이어지는 곳에 8ms 페이드를 넣어 '톡' 소리를 막습니다. 해당 이음새의 소리는 재인코딩됩니다."))
                }

                Section {
                    Toggle(tr("Show deleted cuts", "지운 클립 보기"), isOn: $settings.showDeletedCuts)
                        .accessibilityIdentifier("showDeletedCuts")
                } header: {
                    Text(tr("Timeline", "타임라인"))
                } footer: {
                    BKSectionFooter(text: tr("Off, the timeline closes up over what you cut away, so it shows exactly what plays. On, the deleted parts stay in place (dimmed) so you can pick them again. Either way they are only hidden, never thrown away — Undo and the Restore tool bring them back.", "끄면 지운 부분이 타임라인에서 빠져 재생되는 만큼만 보입니다. 켜면 지운 부분이 흐리게 그 자리에 남아 다시 고를 수 있습니다. 어느 쪽이든 영상이 지워지는 것은 아니고, 되돌리기와 '복원'으로 언제든 살릴 수 있습니다."))
                }

                Section {
                    Button(tr("Upload logs to iCloud Drive", "로그를 iCloud Drive에 올리기")) { Task { await cloud.uploadLogs() } }
                        .disabled(cloud.isWorking)
                    Menu(tr("Upload a project's videos…", "프로젝트 영상 올리기…")) {
                        ForEach(store.projects.prefix(10)) { project in
                            Button("\(RootView.displayName(of: project)) (\(project.clips.count))") { chosenProject = project }
                        }
                    }
                    .disabled(cloud.isWorking || store.projects.isEmpty)
                    switch cloud.state {
                    case .idle: EmptyView()
                    case .working(let text): HStack { ProgressView(); Text(text).font(.footnote) }
                    case .done(let text): Text(text).font(.footnote).foregroundStyle(.green)
                    case .failed(let text): Text(text).font(.footnote).foregroundStyle(.red)
                    }
                } header: {
                    Text("iCloud Drive")
                } footer: {
                    BKSectionFooter(text: tr("Copies logs, or the original videos of a project you pick, into the \"BOKKI Editor\" folder in iCloud Drive so they can be checked on a Mac. After an unexpected crash, the next launch uploads the log (and the edit projects, never videos) by itself. Otherwise nothing is uploaded unless you tap here.", "로그나, 고른 프로젝트의 원본 영상을 iCloud Drive의 'BOKKI Editor' 폴더에 복사해 Mac에서 확인할 수 있게 합니다. 앱이 비정상 종료되면 다음 실행 때 로그(와 편집 프로젝트 정보, 영상 제외)가 자동으로 올라갑니다. 그 밖에는 여기서 누르기 전에는 아무것도 올라가지 않습니다."))
                }

                #if DEBUG
                Section {
                    Button(tr("Run library diagnostic", "라이브러리 진단 실행")) {
                        showDiagnostic = true
                        Task { await diagnostic.run() }
                    }
                } header: {
                    Text(tr("Diagnostics (debug build)", "진단 (디버그 빌드)"))
                }
                #endif

                Section {
                    NavigationLink { OpenSourceNoticesView() } label: {
                        LabeledContent(tr("Open-source notices", "오픈소스 고지"), value: "FFmpeg")
                    }
                    .accessibilityIdentifier("openNotices")
                    NavigationLink { DesignSystemView() } label: {
                        LabeledContent(tr("Design system", "디자인 시스템"), value: tr("Tokens", "토큰"))
                    }
                    .accessibilityIdentifier("openDesignSystem")
                    LabeledContent(tr("Version", "버전"), value: Self.version)
                } header: {
                    Text(tr("About", "정보"))
                } footer: {
                    BKSectionFooter(text: tr("Lossless first. Your originals are never modified, and your photos stay on this device unless you upload them from the iCloud Drive section.", "무손실 우선. 원본은 절대 변경되지 않고, 사진은 위 iCloud Drive에서 직접 올리지 않는 한 이 기기를 벗어나지 않습니다."))
                }
            }
            .navigationTitle(tr("Settings", "설정"))
            .toolbar {
                if let onClose { ToolbarItem(placement: .topBarTrailing) { Button(tr("Done", "완료"), action: onClose).fontWeight(.semibold).accessibilityIdentifier("closeSettings") } }
            }
            .sheet(isPresented: $showPaywall) { PaywallSheet(feature: .trialEnded) }
            .task { await cloud.refreshAvailability() }
            .confirmationDialog(tr("Upload the original videos of this project to iCloud Drive?", "이 프로젝트의 원본 영상을 iCloud Drive에 올릴까요?"),
                                isPresented: Binding(get: { chosenProject != nil }, set: { if !$0 { chosenProject = nil } }), titleVisibility: .visible) {
                Button(tr("Upload", "올리기")) { if let project = chosenProject { Task { await cloud.uploadVideos(of: project, library: library) } } }
                Button(tr("Cancel", "취소"), role: .cancel) {}
            } message: {
                Text(tr("The videos use iCloud storage and leave this device. Your originals stay unchanged.", "영상이 iCloud 저장 공간을 쓰고 기기를 벗어납니다. 원본은 그대로 유지됩니다."))
            }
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
