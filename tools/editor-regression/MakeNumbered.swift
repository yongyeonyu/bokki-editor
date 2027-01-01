// Mac helper for the isolated test app. Do not add to an app target.
import Foundation
import BOKKIVerifyKit

@main struct MakeNumbered {
    static func main() async throws {
        let folder = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
        for rate in [120, 240] {
            let file = folder.appendingPathComponent("numbered-\(rate).mov")
            let spec = VerifyVideoMaker.Spec(clip: 3, hevc: false, sampleRate: 48000, seconds: 2,
                                            name: "Numbered", width: 1920, height: 1080, fps: rate)
            try await VerifyVideoMaker.make(spec, to: file)
            let decoded = try await ContentAnalyzer.analyze(file)
            guard decoded.frames.count == rate * 2 && decoded.undecodableFrames == 0,
                  decoded.frames.enumerated().allSatisfy({ i, frame in
                      frame.clip == 3 && frame.index == i && abs(frame.time - Double(i) / Double(rate)) <= 0.0001
                  }),
                  decoded.bursts.count == 4,
                  decoded.bursts.enumerated().allSatisfy({ i, tone in
                      tone.clip == 3 && tone.burst == i && abs(tone.time - Double(i) * 0.5) <= 0.008
                  }) else { throw NSError(domain: "Numbered source failed validation", code: rate) }
            print("source \(rate) frames=\(decoded.frames.count) tones=\(decoded.bursts.count) verified")
        }
    }
}
