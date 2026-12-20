import BOKKICore
import SwiftUI
import UniformTypeIdentifiers
import UIKit

struct CreatorPanel: View {
    let store: ProjectStore
    let library: PhotoLibrary
    let onOpen: (EditProject) -> Void
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @State private var pickerVersion = 0
    @State private var folder = false
    @State private var file = false
    private var inbox: CreatorInbox { store.creator }

    var body: some View {
        NavigationStack {
            List {
                if inbox.busy {
                    Section {
                        ProgressView(inbox.progress ?? tr("Checking shots…", "촬영본 확인 중…"))
                            .accessibilityIdentifier("creatorProgress")
                        Button(tr("Stop importing", "불러오기 중지")) { inbox.cancelImport() }
                            .accessibilityIdentifier("cancelCreator")
                    }
                } else if inbox.message != nil || inbox.requested != nil {
                    Section {
                        if let id = inbox.requested, let edit = store.projects.first(where: { $0.id == id && $0.isCreatorProject }) {
                            Button {
                                dismiss()
                                onOpen(edit)
                            } label: {
                                VStack(alignment: .leading, spacing: 4) {
                                    Label(tr("Open timeline", "편집 시작"), systemImage: "play.rectangle.fill")
                                        .font(.headline)
                                    Text(edit.name).font(.body).multilineTextAlignment(.leading)
                                }.frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, 4)
                            }
                            .accessibilityLabel(tr("Open timeline, ", "편집 시작, ") + edit.name)
                            .accessibilityIdentifier("openCreatorEdit")
                        }
                        if let text = inbox.message {
                            Text(text).font(.callout).fixedSize(horizontal: false, vertical: true)
                                .accessibilityIdentifier("creatorStatus")
                        }
                        if inbox.needsPhotos, let settings = URL(string: UIApplication.openSettingsURLString) {
                            Button { openURL(settings) } label: {
                                Label(tr("Check Photos access in Settings", "설정에서 사진 접근 확인"), systemImage: "gear")
                            }.accessibilityIdentifier("creatorSettings")
                        }
                    }
                }
                Section {
                    if let url = URL(string: "bokkicam://"), UIApplication.shared.canOpenURL(url) {
                        Label(tr("BOKKI CAM is available", "BOKKI CAM 연결 가능"), systemImage: "checkmark.circle")
                            .foregroundStyle(.secondary)
                    }
                    Button { pickerVersion = inbox.pickerVersion; folder = true } label: {
                        Label(inbox.connected ? tr("Change folder", "폴더 변경") : tr("Connect folder", "폴더 연결"),
                              systemImage: "folder.badge.plus")
                    }.accessibilityIdentifier("creatorFolder")
                    Button { pickerVersion = inbox.pickerVersion; file = true } label: {
                        Label(tr("Open one project file", "프로젝트 파일 하나 열기"), systemImage: "doc")
                    }.accessibilityIdentifier("creatorFile")
                    Toggle(tr("Include photos", "사진 포함"), isOn: Binding(get: { inbox.includePhotos }, set: { value in
                        inbox.setPhotos(value)
                        if inbox.connected || inbox.hasDirectFile { refresh() }
                    })).accessibilityIdentifier("creatorPhotos")
                } header: { Text(tr("Bring in CAM shots", "CAM 촬영본 가져오기")) }
                footer: {
                    Text(tr("In Files choose On My iPhone or iPad → BOKKI CAM → BOKKI Creator. You can also open a .bokkicreator file. Use the same Photos library.",
                            "파일 앱에서 나의 iPhone 또는 iPad → BOKKI CAM → BOKKI Creator를 선택하세요. 같은 기기의 .bokkicreator 파일 하나만 열어도 돼요."))
                }
                .disabled(inbox.busy)
                Section {
                    if inbox.connected || inbox.hasDirectFile {
                        Button(action: refresh) {
                            Label(tr("Refresh", "다시 불러오기"), systemImage: "arrow.clockwise")
                        }.accessibilityIdentifier("refreshCreator")
                    }
                    if inbox.connected {
                        Button(tr("Disconnect folder", "폴더 연결 해제"), role: .destructive) { inbox.disconnect() }
                            .accessibilityIdentifier("disconnectCreator")
                    }
                } footer: {
                    Text(tr("Videos play in shooting order. Photos appear over the nearest shot for up to a second. Photo-only projects play in order. Open or edited projects stay unchanged. Disconnecting keeps your edits.",
                            "영상은 촬영 순서대로 이어지고 사진은 가장 가까운 영상 위에 최대 1초간 나타나요. 사진만 있으면 촬영 순으로 재생해요. 열어 두었거나 수정한 편집은 그대로 두며 연결을 해제해도 프로젝트는 남아요."))
                }.disabled(inbox.busy)
            }
            .interactiveDismissDisabled(inbox.busy)
            .navigationTitle("BOKKI Creator")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button(tr("Done", "완료")) { dismiss() }.disabled(inbox.busy).accessibilityIdentifier("closeCreator")
                }
            }
            .onChange(of: inbox.pickerVersion) { _, version in
                if version != pickerVersion { folder = false; file = false }
            }
            .fileImporter(isPresented: $folder, allowedContentTypes: [.folder]) { answer in
                handle(answer, isFolder: true, version: pickerVersion)
            }
            .fileImporter(isPresented: $file, allowedContentTypes: [.bokkiCreator]) { answer in
                handle(answer, isFolder: false, version: pickerVersion)
            }
        }
        .preferredColorScheme(.dark)
    }

    private func handle(_ result: Result<URL, Error>, isFolder: Bool, version: Int) {
        Task {
            guard inbox.acceptsPicker(version) else { return }
            switch result {
            case .success(let url):
                if isFolder { await inbox.connect(url, store: store, library: library) }
                else { await inbox.receive(url, store: store, library: library, present: false) }
            case .failure(let error):
                if (error as? CocoaError)?.code != .userCancelled { inbox.pickerFailed() }
            }
        }
    }

    private func refresh() {
        Task { await inbox.refresh(store: store, library: library, manual: true) }
    }
}

/// Only share the ID, never Photos identifiers, media, an edit or a path.
struct CreatorAppActions: View {
    let projectID: UUID
    @Environment(\.openURL) private var openURL

    var body: some View {
        ForEach(["Filter", "Encoder"], id: \.self) { app in
            if let url = URL(string: "bokki" + app.lowercased() + "://creator/" + projectID.uuidString),
               UIApplication.shared.canOpenURL(url) {
                Button { openURL(url) } label: {
                    Label(tr("Open CAM originals in \(app)", "촬영 프로젝트를 \(app)에서 열기"), systemImage: "arrow.up.forward.app")
                }
            }
        }
    }
}
