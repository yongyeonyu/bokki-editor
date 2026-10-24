import AVFoundation
import BOKKICore
import Foundation
import Observation

/// `-import-probe <path>`: runs the whole external-format path on one file without touching the library —
/// AVFoundation probe, FFmpeg bridge probe, normalization to H.264, then a probe of the result — and shows the
/// steps on screen (also written to `Documents/import.log`). Used to prove a format really opens on a device.
@MainActor
@Observable
final class ImportProbeRunner {
    private(set) var text = ""

    private static var logURL: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent("import.log")
    }

    private func line(_ value: String) {
        text += value + "\n"
        let url = Self.logURL
        let data = Data((value + "\n").utf8)
        if let handle = try? FileHandle(forWritingTo: url) {
            handle.seekToEndOfFile(); handle.write(data); try? handle.close()
        } else {
            try? data.write(to: url)
        }
    }

    func run(path: String) async {
        try? FileManager.default.removeItem(at: Self.logURL)
        let url = URL(fileURLWithPath: path)
        line("import-probe \(Date())")
        let size = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
        line("file: \(url.lastPathComponent) \(size) bytes, ext \(url.pathExtension)")

        if let native = await FormatProbe.probe(url) {
            line("avfoundation: \(native.summary), \(String(format: "%.2fs", native.duration)), audio \(native.audio.map(\.displayName))")
            line("route: native — no conversion needed")
            return
        }
        line("avfoundation: cannot open")

        #if canImport(TaptionFFmpegDecodeBridge)
        guard let video = FFmpegDecodeBridge.probeVideo(url) else {
            line("bridge: cannot open either — \(FFmpegDecodeBridge.probeFailure(url))")
            return
        }
        let audio = FFmpegDecodeBridge.probeAudio(url)
        let format = SourceFormat(
            container: VideoContainer.forExtension(url.pathExtension),
            video: VideoCodec(bridgeName: video.codecName),
            audio: audio.map { [AudioCodec(bridgeName: $0.codecName)] } ?? [],
            width: video.width, height: video.height, frameRate: video.frameRate,
            duration: video.duration, frameCount: video.frameCount
        )
        line("bridge: \(format.summary), \(video.frameCount) frames, \(String(format: "%.2fs", video.duration)), pixel \(video.pixelFormatName)")
        if let audio { line("bridge audio: \(audio.codecName) \(audio.sampleRate) Hz \(audio.channelCount) ch, \(audio.sampleCount) samples") }
        let route = FormatCatalog.route(format, nativeReadable: false)
        line("route: \(route)")

        let destination = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent("import-probe.mp4")
        let started = Date()
        final class Last: @unchecked Sendable { var percent = -1 }
        let last = Last()
        do {
            _ = try await VideoNormalizer.normalize(url, to: destination) { progress in
                let percent = Int(progress * 100)
                guard percent != last.percent else { return }
                last.percent = percent
                Task { @MainActor in self.line("  progress \(percent)%") }
            }
            let outSize = (try? destination.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
            line("normalized in \(String(format: "%.1fs", Date().timeIntervalSince(started))): \(outSize) bytes")
            if let result = await FormatProbe.probe(destination) {
                line("result: \(result.summary), \(String(format: "%.2fs", result.duration)), audio \(result.audio.map(\.displayName))")
            } else {
                line("result: the normalized file cannot be read back — FAILED")
            }
        } catch {
            line("normalize failed: \(error.localizedDescription)")
        }
        #else
        line("bridge: not in this build")
        #endif
    }
}
