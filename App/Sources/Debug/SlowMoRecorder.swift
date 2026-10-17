#if DEBUG
import AVFoundation
import Photos

/// `-recordslomo` (debug builds only): records a few seconds at the camera's highest frame rate (240 fps where available),
/// saves the movie to Photos, and logs what Photos and PhotoKit make of it (slow-motion subtype, AVAsset class).
/// Result: `Documents/slomo.log`.
final class SlowMoRecorder: NSObject, AVCaptureFileOutputRecordingDelegate, @unchecked Sendable {
    private let session = AVCaptureSession()
    private let output = AVCaptureMovieFileOutput()
    private var finished: CheckedContinuation<URL?, Never>?
    private let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]

    private func log(_ text: String) {
        let url = docs.appendingPathComponent("slomo.log")
        let line = text + "\n"
        if let handle = try? FileHandle(forWritingTo: url) { handle.seekToEndOfFile(); handle.write(Data(line.utf8)); try? handle.close() }
        else { try? line.write(to: url, atomically: true, encoding: .utf8) }
    }

    @MainActor
    func run(library: PhotoLibrary, seconds: Double = 4) async {
        try? FileManager.default.removeItem(at: docs.appendingPathComponent("slomo.log"))
        try? FileManager.default.removeItem(at: docs.appendingPathComponent("slomo.done"))
        defer { try? "done".write(to: docs.appendingPathComponent("slomo.done"), atomically: true, encoding: .utf8) }
        let video = await AVCaptureDevice.requestAccess(for: .video), audio = await AVCaptureDevice.requestAccess(for: .audio)
        log("camera access \(video), microphone access \(audio)")
        guard video else { log("no camera access"); return }
        guard let device = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .back) else { log("no back camera"); return }

        // the best format: highest frame rate, then the largest picture up to 1080p
        var best: (AVCaptureDevice.Format, Double)?
        for format in device.formats {
            let dims = CMVideoFormatDescriptionGetDimensions(format.formatDescription)
            guard dims.width <= 1920, let rate = format.videoSupportedFrameRateRanges.map(\.maxFrameRate).max() else { continue }
            if best == nil || rate > best!.1 || (rate == best!.1 && dims.width > CMVideoFormatDescriptionGetDimensions(best!.0.formatDescription).width) { best = (format, rate) }
        }
        guard let (format, rate) = best else { log("no format"); return }
        let dims = CMVideoFormatDescriptionGetDimensions(format.formatDescription)
        log("format \(dims.width)x\(dims.height) up to \(rate) fps")

        do {
            try device.lockForConfiguration()
            device.activeFormat = format
            let frame = CMTime(value: 1, timescale: CMTimeScale(rate))
            device.activeVideoMinFrameDuration = frame
            device.activeVideoMaxFrameDuration = frame
            device.unlockForConfiguration()
            session.beginConfiguration()
            session.sessionPreset = .inputPriority
            session.addInput(try AVCaptureDeviceInput(device: device))
            if audio, let mic = AVCaptureDevice.default(for: .audio) { session.addInput(try AVCaptureDeviceInput(device: mic)) }
            session.addOutput(output)
            session.commitConfiguration()
        } catch { log("setup failed: \(error)"); return }

        await Task.detached { [session] in session.startRunning() }.value
        try? await Task.sleep(nanoseconds: 1_500_000_000)
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("slomo-test.mov")
        try? FileManager.default.removeItem(at: url)
        let recorded: URL? = await withCheckedContinuation { c in
            finished = c
            output.startRecording(to: url, recordingDelegate: self)
            DispatchQueue.main.asyncAfter(deadline: .now() + seconds) { self.output.stopRecording() }
        }
        session.stopRunning()
        guard let recorded else { log("recording failed"); return }
        let asset = AVURLAsset(url: recorded)
        if let track = try? await asset.loadTracks(withMediaType: .video).first {
            log("recorded file: \(String(format: "%.2f", (try? await asset.load(.duration).seconds) ?? 0)) s, nominal \((try? await track.load(.nominalFrameRate)) ?? 0) fps")
        }
        do {
            let id = try await library.saveVideo(at: recorded, like: nil)
            log("saved to Photos: \(id)")
            guard let saved = library.asset(id: id) else { return }
            log("PHAsset subtypes raw value \(saved.mediaSubtypes.rawValue) (highFrameRate=\(saved.mediaSubtypes.contains(.videoHighFrameRate)))")
            let options = PHVideoRequestOptions()
            options.version = .current
            options.deliveryMode = .highQualityFormat
            options.isNetworkAccessAllowed = true
            let description: String = await withCheckedContinuation { c in
                PHImageManager.default().requestAVAsset(forVideo: saved, options: options) { av, _, _ in
                    c.resume(returning: av.map { "\(type(of: $0)) duration \($0.duration.seconds)" } ?? "nil")
                }
            }
            log("requestAVAsset(.current): \(description)")
        } catch { log("saving failed: \(error)") }
    }

    func fileOutput(_ output: AVCaptureFileOutput, didFinishRecordingTo outputFileURL: URL, from connections: [AVCaptureConnection], error: Error?) {
        finished?.resume(returning: error == nil || FileManager.default.fileExists(atPath: outputFileURL.path) ? outputFileURL : nil)
        finished = nil
    }
}
#endif
