// Optional native kernels. Only builds explicitly linked to the generated
// module use Blood. The ordinary Xcode target needs no extra toolchain.
#if canImport(BokkiEditorBlood)
import BokkiEditorBlood
#elseif EDITOR_BLOOD_REQUIRED
#error("Missing generated BokkiEditorBlood module for this SDK")
#endif

struct EditorWavePeaks {
    private let width: Int
    private var peak: Int16 = 0
    private var used = 0
    private var values: [Float] = []
    #if canImport(BokkiEditorBlood)
    private var scratch: [Float] = []
    #endif

    init(width: Int) {
        precondition(width > 0)
        self.width = width
    }

    mutating func append(_ samples: ArraySlice<Int16>) {
        guard !samples.isEmpty else { return }
        #if canImport(BokkiEditorBlood)
        let n = (used + samples.count) / width
        if n > 0 {
            if scratch.count < n { scratch = Array(repeating: 0, count: n) }
            var nextPeak = peak
            var nextUsed = UInt64(used)
            let size = UInt64(width)
            let success = scratch.withUnsafeMutableBufferPointer { dst in
                samples.withUnsafeBufferPointer { src in
                    editorqa_peaks(src.baseAddress!, src.count, size, &nextPeak, &nextUsed, dst.baseAddress!, n)
                }
            }
            // State is committed only after a completed call. A trap returns false.
            if success && nextUsed < size && nextPeak >= 0 {
                values.append(contentsOf: scratch.prefix(n))
                peak = nextPeak
                used = Int(nextUsed)
                return
            }
        }
        #endif
        for value in samples {
            peak = max(peak, value == Int16.min ? Int16.max : abs(value))
            used += 1
            if used == width {
                values.append(Float(peak) / Float(Int16.max))
                peak = 0
                used = 0
            }
        }
    }

    mutating func finish() -> [Float] {
        if used > 0 { values.append(Float(peak) / Float(Int16.max)) }
        used = 0
        peak = 0
        let result = values
        values = []
        return result
    }
}

// Called by the isolated regression probes after each observation window.
enum EditorSignalChecks {
    static func slow(_ ms: Double) -> Bool {
        #if canImport(BokkiEditorBlood)
        let status = editorqa_gap_class(ms)
        if blood_last_trap_code() == 0 { return status != 0 }
        #endif
        return !ms.isFinite || ms < 0 || ms > 34
    }

    static func numbered(rate: Int, frames: Int, wrong: Int, unreadable: Int, pts: Double, skew: Double) -> Bool {
        guard rate == 120 || rate == 240, frames >= 0, wrong >= 0, unreadable >= 0,
              pts.isFinite, skew.isFinite, pts >= 0, skew >= 0 else { return false }
        #if canImport(BokkiEditorBlood)
        let ok = editorqa_rate_ok(UInt64(rate), UInt64(frames), UInt64(wrong), UInt64(unreadable), pts * 1000, skew * 1000)
        if blood_last_trap_code() == 0 { return ok }
        #endif
        return frames == rate && wrong == 0 && unreadable == 0 && pts <= 0.0001 && skew <= 0.002
    }
}
