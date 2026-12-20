import BOKKICore
import EditorAgent
import SwiftUI

struct SettingsView: View {
    let library: PhotoLibrary
    var onClose: (() -> Void)?
    var openAgentRequest = 0
    @Environment(AppSettings.self) private var settings
    @State private var diagnostic = AssetDiagnostic()
    @State private var showDiagnostic = false
    @State private var showAgentConnection = false
    @Environment(ProjectStore.self) private var store
    @State private var cloud = CloudFolder()
    @State private var chosenProject: EditProject?
    @AppStorage(AppSettings.followSceneKey) private var followScene = true

    var body: some View {
        @Bindable var settings = settings
        NavigationStack {
            Form {
                Section {
                    NavigationLink {
                        HelpContent().navigationTitle(tr("How to use", "사용법")).navigationBarTitleDisplayMode(.inline)
                    } label: {
                        Label(tr("How to use", "사용법"), systemImage: "questionmark.circle")
                    }
                    .accessibilityIdentifier("openHelpFromSettings")
                    Toggle(tr("Show hints while editing", "편집 화면에 안내 표시"), isOn: $settings.showHints)
                        .accessibilityIdentifier("showHintsToggle")
                } header: {
                    Text(tr("Help", "도움말"))
                } footer: {
                    BKSectionFooter(text: tr("One line above the tools says what you can do next.", "메뉴 위 한 줄로, 지금 할 수 있는 다음 행동을 알려 줍니다."))
                }

                Section {
                    NavigationLink {
                        agentSettings
                    } label: {
                        Label(tr("Editing assistant", "편집 도우미"), systemImage: "text.bubble")
                    }.accessibilityIdentifier("editorAgentSettings")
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
                    Toggle(tr("Keep edits with their scenes", "장면과 함께 자막·소리 이동"), isOn: $followScene)
                        .accessibilityIdentifier("followInsertedScene")
                } footer: {
                    BKSectionFooter(text: tr("Insert a scene and captions, overlays and added sounds pause, then resume with the video. Turn this off to keep their timeline positions.",
                                             "중간에 장면을 넣으면 자막·스티커·추가한 소리가 잠시 멈추고 원래 영상과 함께 이어져요. 기존 시간에 그대로 두려면 꺼 주세요."))
                }

                Section {
                    Toggle(tr("Smooth sound at cut joins", "컷 이음새 소리 부드럽게"), isOn: $settings.smoothJoins)
                } footer: {
                    BKSectionFooter(text: tr("Adds an 8 ms fade where cuts meet to avoid clicks. The sound at those joins is re-encoded.", "컷이 이어지는 곳에 8ms 페이드를 넣어 '톡' 소리를 막습니다. 해당 이음새의 소리는 재인코딩됩니다."))
                }

                Section {
                    Button(tr("Upload logs to iCloud Drive", "로그를 iCloud Drive에 올리기")) { Task { await cloud.uploadLogs() } }
                        .disabled(cloud.isWorking)
                    SendLogButton(title: tr("Send the log…", "로그 보내기…"), showsIcon: false)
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
                    BKSectionFooter(text: tr("Copies logs, or the original videos of a project you pick, into the \"BOKKI Editor\" folder in iCloud Drive so they can be checked on a Mac. After an unexpected crash, the next launch asks whether to copy the logs and edit projects, never videos. Otherwise nothing is uploaded unless you tap here.", "로그나, 고른 프로젝트의 원본 영상을 iCloud Drive의 'BOKKI Editor' 폴더에 복사해 Mac에서 확인할 수 있게 합니다. 앱이 비정상 종료되면 다음 실행 때 로그와 편집 프로젝트(영상 제외)를 복사할지 묻습니다. 그 밖에는 여기서 누르기 전에는 아무것도 올라가지 않습니다."))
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
                    #if DEBUG
                    // a developer's page (its component gallery has demo buttons); not in the App Store build
                    NavigationLink { DesignSystemView() } label: {
                        LabeledContent(tr("Design system", "디자인 시스템"), value: tr("Tokens", "토큰"))
                    }
                    .accessibilityIdentifier("openDesignSystem")
                    #endif
                    LabeledContent(tr("Version", "버전"), value: Self.version)
                } header: {
                    Text(tr("About", "정보"))
                } footer: {
                    BKSectionFooter(text: tr("Lossless first. Your originals are never modified, and your photos stay on this device unless you upload them from the iCloud Drive section.", "무손실 우선. 원본은 절대 변경되지 않고, 사진은 위 iCloud Drive에서 직접 올리지 않는 한 이 기기를 벗어나지 않습니다."))
                }
            }
            .navigationDestination(isPresented: $showAgentConnection) { agentSettings }
            .navigationTitle(tr("Settings", "설정"))
            .toolbar {
                if let onClose { ToolbarItem(placement: .topBarTrailing) { Button(tr("Done", "완료"), action: onClose).fontWeight(.semibold).accessibilityIdentifier("closeSettings") } }
            }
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
        .onAppear { showAgentConnection = openAgentRequest > 0 }
        .onChange(of: openAgentRequest) { _, request in showAgentConnection = request > 0 }
        .analyticsScreen(.settings, back: .home)
    }

    private var agentSettings: some View {
        Form {
            Section {
                Text(tr("Open Removed scenes, choose a scene and tap Describe range. Try “last 2 seconds”. Play the preview before approving the restore.",
                        "지운 장면에서 장면을 고른 뒤 오른쪽 위 범위 입력을 눌러 ‘마지막 2초’를 입력하세요. 미리 재생한 뒤 승인하면 복원됩니다."))
            } header: { Text(tr("On this device", "기기에서 범위 입력")) }
            AgentConnectionView(korean: AppLanguage.current == .ko)
        }.navigationTitle(tr("Editing assistant", "편집 도우미"))
    }

    private static var version: String {
        let info = Bundle.main.infoDictionary
        return "\(info?["CFBundleShortVersionString"] as? String ?? "0") (\(info?["CFBundleVersion"] as? String ?? "0"))"
    }
}
