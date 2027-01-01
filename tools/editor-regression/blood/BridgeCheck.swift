#if canImport(BokkiEditorBlood)
import BokkiEditorBlood
#endif

@main
struct BridgeCheck {
    static func main() {
        let pcm = (0..<16019).map { Int16(truncatingIfNeeded: $0 * 997) } + [Int16.min, 0]
        for width in [1, 3, 80, 256] {
            let reference = stride(from: 0, to: pcm.count, by: width).map { i -> Float in
                let magnitude = pcm[i..<min(i + width, pcm.count)].map { abs(Int($0)) }.max()!
                return Float(min(32767, magnitude)) / 32767
            }
            for block in [1, 79, 80, 81, 1024, pcm.count] {
                var peaks = EditorWavePeaks(width: width)
                for i in stride(from: 0, to: pcm.count, by: block) {
                    peaks.append(pcm[i..<min(i + block, pcm.count)])
                }
                precondition(peaks.finish() == reference)
                precondition(peaks.finish().isEmpty)
            }
        }
        precondition(EditorSignalChecks.slow(34.001) && !EditorSignalChecks.slow(34))
        precondition(EditorSignalChecks.numbered(rate: 240, frames: 240, wrong: 0, unreadable: 0, pts: 0.0001, skew: 0.002))
        precondition(!EditorSignalChecks.numbered(rate: 120, frames: 120, wrong: 1, unreadable: 0, pts: 0, skew: 0))
        #if canImport(BokkiEditorBlood)
        var peak: Int16 = 7
        var count: UInt64 = 1
        var output: Float = 0
        let samples: [Int16] = [.min, -2, 9]
        let ok = samples.withUnsafeBufferPointer { pcm in
            editorqa_peaks(pcm.baseAddress!, pcm.count, 3, &peak, &count, &output, 1)
        }
        precondition(ok && peak == 9 && count == 1 && output == 1)
        precondition(editorqa_gap_class(34.0) == 0 && editorqa_gap_class(34.001) == 1)
        precondition(editorqa_gap_class(.nan) == 2)
        precondition(editorqa_rate_ok(240, 240, 0, 0, 0.1, 2))
        precondition(!editorqa_rate_ok(120, 119, 0, 0, 0, 0))
        print("Blood bridge and 24 PCM comparisons passed")
        #else
        print("Swift fallback and 24 PCM comparisons passed")
        #endif
    }
}
