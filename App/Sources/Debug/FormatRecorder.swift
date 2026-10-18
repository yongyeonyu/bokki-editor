#if DEBUG
import AVFoundation
import Photos
import UIKit

/// `-recordformats` (debug builds only): films a few seconds with the camera hardware in every format the camera offers
/// (cameras x resolutions x frame rates x codecs x colour), saves each movie to Photos like the Camera app does, and keeps
/// a copy in `Documents/formats/` (so a Mac can check the very same files). The log, `Documents/formats.log`, says what was
/// filmed and what the camera refused. Afterwards `-corpus-new <stamp>` (see CorpusRunner) cuts and joins exactly these.
///
/// Needs: camera and microphone access (asked once), the screen on, and a scene that moves in front of the camera.
final class FormatRecorder: NSObject, AVCaptureFileOutputRecordingDelegate, @unchecked Sendable {
    struct Plan {
        var name: String
        var device: AVCaptureDevice
        var format: AVCaptureDevice.Format
        var fps: Double
        var codec: AVVideoCodecType
        var colorSpace: AVCaptureColorSpace
    }

    private let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
    private var folder: URL { docs.appendingPathComponent("formats", isDirectory: true) }
    private var finished: CheckedContinuation<URL?, Never>?

    private func log(_ text: String) {
        let url = docs.appendingPathComponent("formats.log")
        let line = text + "\n"
        if let handle = try? FileHandle(forWritingTo: url) { handle.seekToEndOfFile(); handle.write(Data(line.utf8)); try? handle.close() }
        else { try? line.write(to: url, atomically: true, encoding: .utf8) }
    }

    @MainActor
    func run(library: PhotoLibrary, seconds: Double = 3) async {
        let fm = FileManager.default
        try? fm.removeItem(at: docs.appendingPathComponent("formats.log"))
        try? fm.removeItem(at: docs.appendingPathComponent("formats.done"))
        try? fm.removeItem(at: folder)
        try? fm.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? "done".write(to: docs.appendingPathComponent("formats.done"), atomically: true, encoding: .utf8) }
        let stamp = Date()
        let video = await AVCaptureDevice.requestAccess(for: .video), audio = await AVCaptureDevice.requestAccess(for: .audio)
        log("start \(stamp) \(UIDevice.current.model) iOS \(UIDevice.current.systemVersion); camera access \(video), microphone access \(audio)")
        guard video else { log("no camera access"); return }
        try? "\(stamp.timeIntervalSince1970)".write(to: docs.appendingPathComponent("formats.stamp"), atomically: true, encoding: .utf8)

        // Apple Log takes the app down on the 18 Pro Max (reproduced twice, at its first 1080p30 take): skipped until that is understood.
        // 4K HLG hangs the 18 Pro Max's capture (its 30 fps take never starts), so those are skipped on that phone for now.
        let plans = Self.plans().filter { !$0.name.contains("applelog") && !$0.name.contains("prores-log") && !($0.name.contains("3840x2160") && $0.name.contains("hlg")) }
        log("\(plans.count) formats to film")
        var made = 0
        for (n, plan) in plans.enumerated() {
            let label = String(format: "%02d %@", n + 1, plan.name)
            guard let url = await film(plan, seconds: seconds, audio: audio) else { log("REFUSED \(label)"); continue }
            let asset = AVURLAsset(url: url)
            let track = try? await asset.loadTracks(withMediaType: .video).first
            let codec = (try? await track?.load(.formatDescriptions).first).map { Self.code(CMFormatDescriptionGetMediaSubType($0)) } ?? "?"
            let size = (try? await track?.load(.naturalSize)) ?? .zero
            let fps = (try? await track?.load(.nominalFrameRate)) ?? 0
            let bytes = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
            log(String(format: "FILMED %@: %@ %dx%d %.2f fps, %.1f s, %.1f MB", label, codec, Int(size.width), Int(size.height), fps, (try? await asset.load(.duration).seconds) ?? 0, Double(bytes) / 1_048_576))
            let keep = folder.appendingPathComponent(String(format: "%02d-%@.mov", n + 1, plan.name))
            try? fm.copyItem(at: url, to: keep)
            do { _ = try await library.saveVideo(at: url, like: nil); made += 1 } catch { log("SAVE FAILED \(label): \(error)") }
            try? fm.removeItem(at: url)
        }
        log("done: \(made) of \(plans.count) saved to Photos; files in Documents/formats")
    }

    /// The formats worth filming: not every combination, but every kind of file the Camera app can make.
    static func plans() -> [Plan] {
        var result: [Plan] = []
        let types: [AVCaptureDevice.DeviceType] = [.builtInWideAngleCamera, .builtInUltraWideCamera, .builtInTelephotoCamera]
        let discovery = AVCaptureDevice.DiscoverySession(deviceTypes: types, mediaType: .video, position: .unspecified)
        var devices = discovery.devices
        if let front = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .front) { devices.append(front) }
        func size(_ f: AVCaptureDevice.Format) -> (Int, Int) { let d = CMVideoFormatDescriptionGetDimensions(f.formatDescription); return (Int(d.width), Int(d.height)) }
        func supports(_ f: AVCaptureDevice.Format, _ fps: Double) -> Bool { f.videoSupportedFrameRateRanges.contains { $0.minFrameRate <= fps && fps <= $0.maxFrameRate } }
        for device in devices {
            let position = device.position == .front ? "front" : (device.deviceType == .builtInUltraWideCamera ? "ultra" : device.deviceType == .builtInTelephotoCamera ? "tele" : "wide")
            let main = position == "wide"
            // resolutions and frame rates: every pair the camera has, with HEVC and SDR
            for (w, h) in [(1280, 720), (1920, 1080), (3840, 2160)] {
                let formats = device.formats.filter { size($0) == (w, h) }
                for fps in [24.0, 25, 30, 60, 120, 240] {
                    // the plain (SDR, non-binned) format for this pair
                    guard let f = formats.first(where: { supports($0, fps) && !$0.isVideoHDRSupported }) ?? formats.first(where: { supports($0, fps) }) else { continue }
                    // front/ultra/tele: the common rates only
                    if !main && ![24, 30, 60].contains(fps) { continue }
                    if !main && w == 1280 { continue }
                    result.append(Plan(name: "\(position)-\(w)x\(h)-\(Int(fps))-hevc", device: device, format: f, fps: fps, codec: .hevc, colorSpace: .sRGB))
                }
            }
            guard main else { continue }
            // codec: H.264 ("Most Compatible")
            for (w, h, fps) in [(1920, 1080, 30.0), (3840, 2160, 30.0), (3840, 2160, 60.0)] {
                if let f = device.formats.first(where: { size($0) == (w, h) && supports($0, fps) }) {
                    result.append(Plan(name: "wide-\(w)x\(h)-\(Int(fps))-h264", device: device, format: f, fps: fps, codec: .h264, colorSpace: .sRGB))
                }
            }
            // colour: HLG HDR (Dolby Vision on the cameras that make it), Apple Log
            for (w, h, fps) in [(1920, 1080, 30.0), (3840, 2160, 30.0), (3840, 2160, 60.0)] {
                for (colorName, space) in [("hlg", AVCaptureColorSpace.HLG_BT2020), ("applelog", AVCaptureColorSpace.appleLog)] {
                    if let f = device.formats.first(where: { size($0) == (w, h) && supports($0, fps) && $0.supportedColorSpaces.contains(space) }) {
                        result.append(Plan(name: "wide-\(w)x\(h)-\(Int(fps))-\(colorName)", device: device, format: f, fps: fps, codec: .hevc, colorSpace: space))
                    }
                }
            }
            // ProRes (where the camera offers it)
            for (w, h, fps) in [(1920, 1080, 30.0), (3840, 2160, 30.0)] {
                if let f = device.formats.first(where: { size($0) == (w, h) && supports($0, fps) && $0.supportedColorSpaces.contains(.appleLog) }) {
                    result.append(Plan(name: "wide-\(w)x\(h)-\(Int(fps))-prores", device: device, format: f, fps: fps, codec: .proRes422, colorSpace: .sRGB))
                    result.append(Plan(name: "wide-\(w)x\(h)-\(Int(fps))-prores-log", device: device, format: f, fps: fps, codec: .proRes422, colorSpace: .appleLog))
                }
            }
        }
        return result
    }

    private static func code(_ type: FourCharCode) -> String {
        String(bytes: [UInt8((type >> 24) & 255), UInt8((type >> 16) & 255), UInt8((type >> 8) & 255), UInt8(type & 255)], encoding: .ascii) ?? "?"
    }

    private func film(_ plan: Plan, seconds: Double, audio: Bool) async -> URL? {
        let session = AVCaptureSession()
        let output = AVCaptureMovieFileOutput()
        do {
            // The input goes in first, with the input-priority preset; the format and the frame duration are set afterwards
            // (setting them before adding the input is silently reset, which filmed everything at the format's top rate).
            session.beginConfiguration()
            session.sessionPreset = .inputPriority
            guard session.canAddOutput(output) else { session.commitConfiguration(); log("  \(plan.name): no output"); return nil }
            session.addInput(try AVCaptureDeviceInput(device: plan.device))
            if audio, let mic = AVCaptureDevice.default(for: .audio), let input = try? AVCaptureDeviceInput(device: mic), session.canAddInput(input) { session.addInput(input) }
            session.addOutput(output)
            if let connection = output.connection(with: .video) {
                guard output.availableVideoCodecTypes.contains(plan.codec) else { session.commitConfiguration(); log("  \(plan.name): codec \(plan.codec.rawValue) not offered"); return nil }
                output.setOutputSettings([AVVideoCodecKey: plan.codec], for: connection)
            }
            session.commitConfiguration()
            try plan.device.lockForConfiguration()
            plan.device.activeFormat = plan.format
            if plan.format.supportedColorSpaces.contains(plan.colorSpace) { plan.device.activeColorSpace = plan.colorSpace }
            else if plan.colorSpace != .sRGB { plan.device.unlockForConfiguration(); log("  \(plan.name): colour space not offered"); return nil }
            let frame = CMTime(value: 1, timescale: CMTimeScale(plan.fps))
            plan.device.activeVideoMinFrameDuration = frame
            plan.device.activeVideoMaxFrameDuration = frame
            plan.device.unlockForConfiguration()
        } catch { log("  \(plan.name): setup failed: \(error.localizedDescription)"); return nil }

        await Task.detached { session.startRunning() }.value
        defer { session.stopRunning() }
        try? await Task.sleep(nanoseconds: 1_200_000_000)               // let exposure settle
        let active = plan.device.activeVideoMinFrameDuration
        if abs(1 / active.seconds - plan.fps) > 0.5 { log("  \(plan.name): camera runs at \(String(format: "%.2f", 1 / active.seconds)) fps, asked \(plan.fps)") }
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("format-\(UUID().uuidString).mov")
        return await withCheckedContinuation { (c: CheckedContinuation<URL?, Never>) in
            finished = c
            output.startRecording(to: url, recordingDelegate: self)
            DispatchQueue.main.asyncAfter(deadline: .now() + seconds) { output.stopRecording() }
        }
    }

    func fileOutput(_ output: AVCaptureFileOutput, didFinishRecordingTo outputFileURL: URL, from connections: [AVCaptureConnection], error: Error?) {
        finished?.resume(returning: error == nil || FileManager.default.fileExists(atPath: outputFileURL.path) ? outputFileURL : nil)
        finished = nil
    }
}
#endif
