import AVFoundation
import BOKKICore
import SwiftUI

struct SpeechStudio: View {
    let model: EditorModel
    @Environment(\.dismiss) private var dismiss
    @State private var key = SpeechKey.read()
    @State private var voices: [ElevenLabs.Voice] = []
    @State private var selection = ""
    @State private var text = ""
    @State private var message = ""
    @State private var running: Task<Void, Never>?
    @State private var file: URL?
    @State private var player: AVAudioPlayer?
    @State private var mode: Int

    init(model: EditorModel) {
        self.model = model
        _mode = State(initialValue: model.page == .captions ? 0 : 1)
    }
    @State private var includeLayers = false
    @State private var preparedProject: EditProject?
    @State private var playing = false
    @State private var position = 0.0
    @State private var seeking = false
    private enum Entry { case key, text }
    @FocusState private var entry: Entry?
    @State private var confirm = false
    @State private var recorder: AVAudioRecorder?

    var body: some View {
        NavigationStack {
            Form {
                if model.page == .sound {
                    Picker(tr("Tool", "도구"), selection: $mode) {
                        Text(tr("Narrator", "AI 내레이션")).tag(1)
                        Text(tr("Record", "직접 녹음")).tag(2)
                    }.pickerStyle(.segmented).disabled(recorder != nil || running != nil)
                }
                if mode == 0 {
                    Section {
                        Toggle(tr("Include added audio", "추가한 소리도 포함"), isOn: Binding(
                            get: { includeLayers },
                            set: { value in
                                guard value != includeLayers, running == nil else { return }
                                clean()
                                message = ""
                                includeLayers = value
                            }
                        )).accessibilityIdentifier("captionLayers")
                        Text(includeLayers
                             ? tr("Includes music, recordings, effects and overlay audio.", "음악, 녹음, 효과음과 겹친 영상의 소리까지 포함해요.")
                             : tr("Only the main video sound, at the volume you set.", "기본 영상의 소리만 설정한 음량으로 담아요."))
                            .font(.footnote)
                        if preparedProject == nil {
                            Button(tr("Prepare audio on device", "기기에서 소리 준비하기")) {
                                run { try await prepare() }
                            }.accessibilityIdentifier("prepareCaptionAudio")
                        } else {
                            listen
                        }
                    } header: { Text(tr("1. Review before sending", "1. 보낼 소리 확인")) }
                    footer: {
                        Text(tr("Removed scenes are skipped. Listen without a key. Audio is sent only after you confirm.",
                                "지운 장면은 제외해요. 키 없이 미리 들을 수 있고, 전송은 직접 선택할 때만 해요."))
                    }.disabled(running != nil)
                }
                if mode != 2 {
                    account
                    if mode == 1 {
                        Section {
                            Picker(tr("Voice", "목소리"), selection: $selection) {
                                Text(tr("Select", "선택")).tag("")
                                ForEach(voices) { voice in Text(voice.name).tag(voice.id) }
                            }
                            TextField(tr("Narration", "읽을 글"), text: $text, axis: .vertical).lineLimit(2...8)
                                .accessibilityIdentifier("speechText").focused($entry, equals: .text)
                        }.disabled(running != nil)
                    }
                } else {
                    Button(recorder == nil ? tr("Start recording", "녹음 시작") : tr("Finish recording", "녹음 끝내기")) {
                        if recorder != nil { finishRecording() } else { run { try await record() } }
                    }.disabled(running != nil)
                }
            }
            .scrollDismissesKeyboard(.interactively)
            .safeAreaInset(edge: .bottom, spacing: 0) {
                VStack(spacing: 8) {
                    if !message.isEmpty { Text(message).font(.footnote) }
                    if running != nil {
                        HStack {
                            if mode == 0 && preparedProject == nil {
                                ProgressView(tr("Preparing audio on device…", "기기에서 소리 준비 중…"))
                                    .accessibilityIdentifier("preparingCaptionAudio")
                            } else {
                                ProgressView()
                            }
                            Button(tr("Cancel request", "요청 취소")) { running?.cancel() }
                        }
                    } else if mode != 0, let file {
                        listen
                        Button {
                            stopListening()
                            run {
                                let before = model.project.audioList.count
                                await model.addMusic(from: file, named: mode == 2 ? tr("Recording", "녹음") : tr("Narration", "내레이션"))
                                if model.project.audioList.count > before { dismiss() }
                                else { message = model.errorMessage ?? tr("Move the playhead and try again.", "재생 위치를 옮겨 다시 시도하세요.") }
                            }
                        } label: {
                            Text(tr("Insert at playhead", "현재 위치에 넣기")).frame(maxWidth: .infinity)
                        }.accessibilityIdentifier("insertSpeech").buttonStyle(.borderedProminent)
                    } else if mode != 2 {
                        Text(disclosure).font(.footnote).foregroundStyle(.secondary)
                        Button {
                            entry = nil
                            stopListening()
                            confirm = true
                        } label: {
                            Text(mode == 0 ? tr("Create captions", "자동 자막 만들기") : tr("Generate voice", "음성 만들기"))
                                .frame(maxWidth: .infinity)
                        }.buttonStyle(.borderedProminent).accessibilityIdentifier("generateSpeech")
                            .disabled(cleanKey.isEmpty || (mode == 0 ? preparedProject == nil :
                                selection.isEmpty || text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty))
                    }
                }
                .padding(.horizontal).padding(.vertical, 10)
                .background(.regularMaterial)
            }
            .alert(tr("Send to ElevenLabs?", "ElevenLabs에 전송할까요?"), isPresented: $confirm) {
                Button(tr("Cancel", "취소"), role: .cancel) {}
                Button(tr("Send to ElevenLabs", "ElevenLabs에 전송")) { run { try await generate() } }
            } message: {
                Text(disclosure)
            }
            .toolbar { Button(tr("Close", "닫기")) { dismiss() } }
            .navigationTitle(tr("Voice & captions", "음성·자동 자막")).navigationBarTitleDisplayMode(.inline)
            .onChange(of: mode) { _, _ in clean(); message = "" }
            .onChange(of: text) { _, _ in clean() }
            .onChange(of: selection) { _, _ in clean() }
            .onDisappear { running?.cancel(); clean() }
            .task(id: playing) {
                while playing, let player, !Task.isCancelled {
                    if !seeking { position = player.currentTime }
                    if !player.isPlaying { playing = false; position = 0; break }
                    try? await Task.sleep(for: .milliseconds(150))
                }
            }
        }
        .preferredColorScheme(.dark)
    }

    private var cleanKey: String { key.trimmingCharacters(in: .whitespacesAndNewlines) }

    private var account: some View {
        Section(mode == 0 ? tr("2. ElevenLabs account", "2. ElevenLabs 계정") : "ElevenLabs") {
            DisclosureGroup(tr("Connect your account", "개인 계정 연결 방법")) {
                Text(mode == 0
                     ? tr("Create a key with Speech to Text access and a credit limit. Paste it below. Loading voices is optional.",
                          "키를 만들 때 Speech to Text 권한과 크레딧 한도를 설정하고 아래에 붙여 넣으세요. 자막은 목소리 목록 없이도 만들 수 있어요.")
                     : tr("Allow Voices read and Text to Speech. Set a credit limit, paste the key and load voices. Choose one and type your script.",
                          "Voices 읽기와 Text to Speech 권한, 크레딧 한도를 설정하세요. 키를 넣고 목소리를 불러온 뒤 하나를 골라 글을 입력하세요."))
                Link(tr("Manage API keys", "API 키 관리 열기"), destination: URL(string: "https://elevenlabs.io/app/settings/api-keys")!)
            }
            SecureField("API Key", text: $key).textInputAutocapitalization(.never).autocorrectionDisabled().focused($entry, equals: .key)
                .onChange(of: key) { _, _ in voices = []; selection = "" }
            if mode == 1 {
                Button(tr("Load voices", "목소리 불러오기")) {
                    run {
                        let list = try await ElevenLabs(key: cleanKey).voices()
                        try Task.checkCancellation()
                        voices = list
                        selection = list.first?.id ?? ""
                    }
                }.accessibilityIdentifier("loadVoices").disabled(cleanKey.isEmpty)
            }
            if !cleanKey.isEmpty {
                Button(tr("Save key on this device", "이 기기 키체인에 키 저장")) {
                    run { try SpeechKey.save(cleanKey); message = tr("Saved", "키를 저장했어요.") }
                }
            }
            Button(tr("Forget key", "저장한 키 삭제"), role: .destructive) {
                run {
                    try SpeechKey.save("")
                    key = ""
                    voices = []
                    message = tr("Disconnected", "연결을 해제했어요.")
                }
            }
        }.disabled(running != nil)
    }

    @ViewBuilder private var listen: some View {
        if let player {
            let duration = player.duration
            Button(playing ? tr("Pause", "일시 정지") : tr("Listen", "미리 듣기")) {
                if playing { stopListening() }
                else {
                    player.currentTime = position >= duration ? 0 : position
                    playing = player.play()
                }
            }.accessibilityIdentifier("listenSpeech")
            if duration > 0 {
                Slider(value: $position, in: 0...duration) { editing in
                    seeking = editing
                    if !editing { player.currentTime = position }
                }.accessibilityLabel(tr("Listen from", "들을 위치"))
                Text(String(format: "%.1f / %.1f s", position, duration))
                    .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
            }
        }
    }

    private func stopListening() {
        player?.pause()
        playing = false
    }

    private var disclosure: String {
        if mode == 1 {
            return tr("Send this text and the voice selection to ElevenLabs? Your account may be charged.",
                      "입력한 글과 목소리 선택을 ElevenLabs에 보냅니다. 개인 계정에서 비용이 발생할 수 있어요.")
        }
        return includeLayers
            ? tr("Send the preview including added audio to ElevenLabs? Your account may be charged.",
                 "추가한 소리까지 포함한 미리듣기 파일을 ElevenLabs에 보냅니다. 개인 계정에서 비용이 발생할 수 있어요.")
            : tr("Send just the main video audio to ElevenLabs? Your account may be charged.",
                 "기본 영상의 소리만 ElevenLabs에 보냅니다. 개인 계정에서 비용이 발생할 수 있어요.")
    }

    private func prepare() async throws {
        clean()
        let snapshot = model.project
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID()).m4a")
        do {
            try await model.writeCaptionAudio(url, includeLayers: includeLayers)
            try Task.checkCancellation()
            guard snapshot == model.project else { throw CancellationError() }
            player = try AVAudioPlayer(contentsOf: url)
            file = url
            preparedProject = snapshot
        } catch {
            try? FileManager.default.removeItem(at: url)
            throw error
        }
    }

    private func run(_ work: @escaping @MainActor () async throws -> Void) {
        guard running == nil else { return }
        message = ""
        running = Task { @MainActor in
            defer { running = nil }
            do { try await work() }
            catch { message = Task.isCancelled ? tr("Cancelled", "취소했어요.") : error.localizedDescription }
        }
    }

    private func clean() {
        stopListening()
        position = 0
        seeking = false
        preparedProject = nil
        player = nil
        if let recorder {
            recorder.stop()
            try? FileManager.default.removeItem(at: recorder.url)
            self.recorder = nil
            resetAudio()
        }
        if let file { try? FileManager.default.removeItem(at: file) }
        file = nil
    }

    private func resetAudio() {
        let session = AVAudioSession.sharedInstance()
        try? session.setActive(false, options: .notifyOthersOnDeactivation)
        try? session.setCategory(.playback)
    }

    private func record() async throws {
        guard await AVAudioApplication.requestRecordPermission() else {
            throw PhotoError.unsupported(tr("Allow microphone access in Settings.", "설정에서 마이크 사용을 허용해 주세요."))
        }
        try Task.checkCancellation()
        clean()
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID()).m4a")
        let session = AVAudioSession.sharedInstance()
        do {
            try session.setCategory(.playAndRecord, options: [.defaultToSpeaker])
            try session.setActive(true)
            let recording = try AVAudioRecorder(url: url, settings: [AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: 44100, AVNumberOfChannelsKey: 1])
            guard recording.record() else { throw PhotoError.saveFailed }
            recorder = recording
        } catch { resetAudio(); try? FileManager.default.removeItem(at: url); throw error }
    }

    private func finishRecording() {
        guard let recorder else { return }
        recorder.stop()
        self.recorder = nil
        resetAudio()
        file = recorder.url
        player = try? AVAudioPlayer(contentsOf: recorder.url)
    }

    private func generate() async throws {
        stopListening()
        let api = ElevenLabs(key: cleanKey)
        if mode == 1 {
            clean()
            guard let voice = voices.first(where: { $0.id == selection }) else { return }
            let data = try await api.speak(text, voice: voice)
            try Task.checkCancellation()
            let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID()).\(api.narrationExtension)")
            let preview = try AVAudioPlayer(data: data)
            try data.write(to: url, options: .atomic)
            file = url
            player = preview
        } else {
            guard let snapshot = preparedProject, let url = file, snapshot == model.project else {
                clean()
                throw PhotoError.unsupported(tr("The edit changed. Prepare the audio again.", "편집 내용이 바뀌었어요. 소리를 다시 준비해 주세요."))
            }
            let result = try await api.captions(audio: url)
            try Task.checkCancellation()
            guard snapshot == model.project else { clean(); throw CancellationError() }
            let srt = try snapshot.speechSRT(from: result)
            guard !srt.isEmpty else { throw PhotoError.unsupported(tr("No speech found.", "인식할 수 있는 말소리가 없어요.")) }
            let overlaps = snapshot.srtOverlapCount(srt)
            dismiss()
            if overlaps > 0 { model.pendingSRT = (srt, overlaps) }
            else { model.finishSRTImport(srt, overlap: .keepExisting) }
        }
    }
}
