import BOKKICore
import Photos
import SwiftUI

struct EditorView: View {
    @State var model: EditorModel
    let library: PhotoLibrary
    let onClose: () -> Void

    @State private var confirmDiscard = false
    @State private var showAddClips = false
    @State private var renaming = false
    @State private var newName = ""
    @State private var viewportWidth: CGFloat = 0

    var body: some View {
        ZStack {
            Color(.systemBackground).ignoresSafeArea()
            switch model.loadState {
            case .loading:
                ProgressView(tr("Loading video…", "영상을 불러오는 중…"))
            case .failed(let message):
                VStack(spacing: 16) {
                    Image(systemName: "exclamationmark.triangle").font(.largeTitle).foregroundStyle(.orange)
                    Text(message).multilineTextAlignment(.center).padding(.horizontal, 32)
                    Button(tr("Close", "닫기"), action: onClose).buttonStyle(.borderedProminent)
                }
            case .ready:
                content
            }
        }
        .task {
            await model.load()
            let args = CommandLine.arguments
            if args.contains("-demo") { await model.runDemo() }
            if args.contains("-playtest") { await model.runPlayTest() }
            if args.contains("-touchtest") { await model.runTouchTest() }
            if args.contains("-export") { await model.export() }
            if args.contains("-save") { _ = model.save() }
        }
        .confirmationDialog(tr("Discard changes?", "변경 사항을 버릴까요?"), isPresented: $confirmDiscard, titleVisibility: .visible) {
            Button(tr("Discard Changes", "변경 사항 버리기"), role: .destructive, action: onClose)
            Button(tr("Keep Editing", "계속 편집"), role: .cancel) {}
        }
        .alert(tr("Project name", "프로젝트 이름"), isPresented: $renaming) {
            TextField(tr("Name", "이름"), text: $newName)
            Button(tr("OK", "확인")) { if !newName.trimmingCharacters(in: .whitespaces).isEmpty { model.rename(newName) } }
            Button(tr("Cancel", "취소"), role: .cancel) {}
        }
        .alert(tr("Couldn't add videos", "영상을 추가하지 못했습니다"), isPresented: Binding(get: { model.errorMessage != nil }, set: { if !$0 { model.errorMessage = nil } })) {
            Button(tr("OK", "확인"), role: .cancel) {}
        } message: { Text(model.errorMessage ?? "") }
        .sheet(isPresented: $showAddClips) {
            AddClipsSheet(library: library, exclude: Set(model.project.clips.map(\.assetIdentifier))) { assets, atPlayhead in
                Task { await model.insertClips(assets, atPlayhead: atPlayhead) }
            }
        }
        .sheet(isPresented: Binding(get: { model.exportStage != .idle }, set: { if !$0 { model.exportStage = .idle } })) {
            ExportSheet(model: model).interactiveDismissDisabled(model.isExporting)
        }
    }

    private var content: some View {
        VStack(spacing: 0) {
            topBar
            preview
            readout
            timelineRow
            toolbar
        }
        .padding(.bottom, 6)
    }

    // MARK: - Pieces

    private var topBar: some View {
        VStack(spacing: 10) {
            HStack {
                pill(tr("Cancel", "취소")) { model.hasUnsavedChanges ? (confirmDiscard = true) : onClose() }
                Spacer()
                Text(model.project.name).font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
                Spacer()
                pill(tr("Done", "완료"), tint: true) { if model.save() { onClose() } }
            }
            HStack {
                Button { model.isMuted.toggle() } label: {
                    Image(systemName: model.isMuted ? "speaker.slash.fill" : "speaker.wave.2.fill").frame(width: 44, height: 44)
                }
                .glassCircle()
                .accessibilityLabel(model.isMuted ? tr("Unmute", "소리 켜기") : tr("Mute", "소리 끄기"))
                Spacer()
                Menu {
                    Button { Task { await model.export() } } label: { Label(tr("Export to Photos", "앨범에 내보내기"), systemImage: "square.and.arrow.up") }
                        .disabled(!model.project.hasKeptCuts)
                    Button { showAddClips = true } label: { Label(tr("Add videos", "영상 추가"), systemImage: "plus.rectangle.on.rectangle") }
                    Button { Task { await model.saveCurrentFrame() } } label: { Label(tr("Save frame as photo", "현재 프레임을 사진으로 저장"), systemImage: "camera.viewfinder") }
                    Button { newName = model.project.name; renaming = true } label: { Label(tr("Rename", "이름 변경"), systemImage: "pencil") }
                } label: {
                    Image(systemName: "ellipsis").frame(width: 44, height: 44)
                }
                .glassCircle()
                .accessibilityLabel(tr("More", "더 보기"))
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, 8)
    }

    private var preview: some View {
        ZStack {
            PlayerView(player: model.player)
            if let toast = model.toast {
                VStack {
                    Spacer()
                    Text(toast).font(.footnote).padding(.horizontal, 12).padding(.vertical, 7)
                        .background(.ultraThinMaterial, in: Capsule()).padding(.bottom, 10)
                }
                .transition(.opacity)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .clipShape(RoundedRectangle(cornerRadius: 12))
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .animation(.easeInOut(duration: 0.2), value: model.toast)
    }

    private var readout: some View {
        HStack(spacing: 14) {
            Text(formatTime(model.time)).font(.system(.callout, design: .monospaced)).fontWeight(.medium)
            Text(tr("Total \(formatTime(model.duration))", "전체 \(formatTime(model.duration))")).foregroundStyle(.secondary)
            Text(tr("Kept \(formatTime(model.project.keptDuration))", "남김 \(formatTime(model.project.keptDuration))")).foregroundStyle(.secondary)
            if let cut = model.targetCut, cut.isDeleted { Text(tr("Deleted", "삭제됨")).foregroundStyle(.red) }
        }
        .font(.system(.caption, design: .monospaced))
        .padding(.bottom, 6)
    }

    private var timelineRow: some View {
        HStack(spacing: 6) {
            Button { model.togglePlay() } label: {
                Image(systemName: model.isPlaying ? "pause.fill" : "play.fill")
                    .font(.title3).frame(width: 40, height: TimelineView.stripHeight)
                    .background(Color(.secondarySystemFill), in: RoundedRectangle(cornerRadius: 8))
            }
            .tint(.primary)
            .accessibilityLabel(model.isPlaying ? tr("Pause", "일시정지") : tr("Play", "재생"))
            TimelineView(model: model)
                .overlay(alignment: .topLeading) { uiTestProbe }
        }
        .padding(.horizontal, 12)
        .background(GeometryReader { geo in Color.clear.onAppear { fitOnce(geo.size.width) } })
    }

    /// Exposes exact numbers to XCUITest (only with `-ui-test`); invisible and ignored otherwise.
    @ViewBuilder private var uiTestProbe: some View {
        if CommandLine.arguments.contains("-ui-test") {
            Color.clear.frame(width: 1, height: 1)
                .accessibilityElement()
                .accessibilityIdentifier("cutlist")
                .accessibilityLabel(model.uiTestState)
        }
    }

    private func fitOnce(_ width: CGFloat) {
        guard viewportWidth == 0 else { return }
        viewportWidth = width
        model.fit(width: width - 40 - 6 - 24)
    }

    private var toolbar: some View {
        HStack(spacing: 0) {
            tool("scissors", tr("Split", "분할"), disabled: false) { model.split() }
            tool(model.targetCut?.isDeleted == true ? "arrow.uturn.backward.circle" : "trash",
                 model.targetCut?.isDeleted == true ? tr("Restore", "복원") : tr("Delete", "삭제"), disabled: model.targetCut == nil) { model.toggleDeleteOfTarget() }
            tool("chevron.left", tr("−1 frame", "이전 프레임"), disabled: false) { model.stepFrame(-1) }
            tool("chevron.right", tr("+1 frame", "다음 프레임"), disabled: false) { model.stepFrame(1) }
            tool("arrow.uturn.backward", tr("Undo", "되돌리기"), disabled: !model.canUndo) { model.undo() }
            tool("arrow.uturn.forward", tr("Redo", "다시 실행"), disabled: !model.canRedo) { model.redo() }
            tool("arrow.left.and.right", tr("Fit", "맞춤"), disabled: false) { model.fit(width: max(viewportWidth - 70, 100)) }
        }
        .padding(.vertical, 6)
        .background(.regularMaterial, in: Capsule())
        .padding(.horizontal, 12)
        .padding(.top, 8)
    }

    private func tool(_ symbol: String, _ title: String, disabled: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 3) {
                Image(systemName: symbol).font(.system(size: 18))
                Text(title).font(.system(size: 10)).lineLimit(1).minimumScaleFactor(0.7)
            }
            .frame(maxWidth: .infinity)
        }
        .tint(.primary)
        .disabled(disabled)
        .opacity(disabled ? 0.35 : 1)
    }

    private func pill(_ title: String, tint: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title).fontWeight(.semibold).padding(.horizontal, 18).padding(.vertical, 9)
                .foregroundStyle(tint ? Color.accentColor : Color.primary)
                .background(.regularMaterial, in: Capsule())
        }
    }
}

private extension View {
    func glassCircle() -> some View {
        self.tint(.primary).background(.regularMaterial, in: Circle())
    }
}

// MARK: - Export progress

struct ExportSheet: View {
    let model: EditorModel

    var body: some View {
        VStack(spacing: 18) {
            switch model.exportStage {
            case .idle:
                EmptyView()
            case .exporting(let p):
                step(tr("Exporting without re-encoding", "재인코딩 없이 내보내는 중"), progress: p)
            case .verifying(let p):
                step(tr("Verifying every frame and sample against the original", "원본과 한 프레임·한 샘플까지 같은지 검증하는 중"), progress: p)
            case .saving:
                step(tr("Saving to your library", "앨범에 저장하는 중"), progress: nil)
            case .done(let notes):
                Image(systemName: "checkmark.seal.fill").font(.system(size: 54)).foregroundStyle(.green)
                Text(tr("Saved to your library", "앨범에 저장했습니다")).font(.title3).fontWeight(.semibold)
                Text(tr("Verified lossless. Your original is untouched.", "검증을 통과한 무손실 영상입니다. 원본은 그대로 남아 있어요.")).font(.footnote).foregroundStyle(.secondary).multilineTextAlignment(.center)
                ForEach(notes, id: \.self) { Text($0).font(.caption).foregroundStyle(.secondary).multilineTextAlignment(.center) }
                Button(tr("OK", "확인")) { model.exportStage = .idle }.buttonStyle(.borderedProminent)
            case .failed(let message):
                Image(systemName: "xmark.octagon.fill").font(.system(size: 48)).foregroundStyle(.red)
                Text(tr("Export failed", "내보내지 못했습니다")).font(.title3).fontWeight(.semibold)
                Text(message).font(.footnote).foregroundStyle(.secondary).multilineTextAlignment(.center)
                Button(tr("Close", "닫기")) { model.exportStage = .idle }.buttonStyle(.bordered)
            }
        }
        .padding(28)
        .presentationDetents([.height(320)])
    }

    private func step(_ title: String, progress: Double?) -> some View {
        VStack(spacing: 14) {
            Text(title).font(.headline).multilineTextAlignment(.center)
            if let progress { ProgressView(value: progress).padding(.horizontal, 20); Text("\(Int(progress * 100))%").font(.caption).foregroundStyle(.secondary) }
            else { ProgressView() }
        }
    }
}
