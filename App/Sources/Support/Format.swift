import CoreMedia
import Foundation

/// 1:23.45 — minutes, seconds and hundredths.
func formatTime(_ time: CMTime) -> String {
    let s = max(time.seconds.isFinite ? time.seconds : 0, 0)
    let m = Int(s) / 60
    return String(format: "%d:%05.2f", m, s - Double(m * 60))
}

func formatDuration(_ seconds: Double) -> String {
    let total = Int(seconds.rounded())
    return String(format: "%d:%02d", total / 60, total % 60)
}

extension CMTime {
    static func + (a: CMTime, b: CMTime) -> CMTime { CMTimeAdd(a, b) }
    static func - (a: CMTime, b: CMTime) -> CMTime { CMTimeSubtract(a, b) }
    static func < (a: CMTime, b: CMTime) -> Bool { CMTimeCompare(a, b) < 0 }
    static func <= (a: CMTime, b: CMTime) -> Bool { CMTimeCompare(a, b) <= 0 }
    static func > (a: CMTime, b: CMTime) -> Bool { CMTimeCompare(a, b) > 0 }
    static func >= (a: CMTime, b: CMTime) -> Bool { CMTimeCompare(a, b) >= 0 }
    func clamped(_ lo: CMTime, _ hi: CMTime) -> CMTime { CMTimeMinimum(CMTimeMaximum(self, lo), hi) }
}
