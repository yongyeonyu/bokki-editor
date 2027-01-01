import Foundation

public enum StudioAnalysis {
    /// Compare 10 ms envelopes. Limit work per reference and reject silent and repetitive matches.
    public static func lag(reference: [Float], camera: [Float], start: Int, guess: Int = 0) -> Int? {
        guard start >= 0, start < reference.count, abs(Double(guess)) < 1e8 else { return nil }
        let count = min(800, min(reference.count, camera.count) * 3 / 4)
        guard count >= 150 else { return nil }
        let from = min(reference.count - count, max(0, start - 200, -guess))
        let l = max(0, from + guess - 1500), r = min(camera.count - count, from + guess + 1500)
        guard l <= r else { return nil }
        var x = reference[from..<(from + count)].map(Double.init)
        let n = Double(count), mean = x.reduce(0,+) / n
        for i in x.indices { x[i] -= mean }
        let power = x.reduce(0) { $0 + $1 * $1 }
        guard power > n * 1e-6 else { return nil }
        var scores = [(Int, Double)]()
        for j in l...r {
            if Task.isCancelled { return nil }
            var sum = 0.0, square = 0.0, cross = 0.0
            for i in x.indices {
                let y = Double(camera[j + i])
                sum += y
                square += y * y
                cross += y * x[i]
            }
            let variance = square - sum * sum / n
            guard variance > n * 1e-6 else { continue }
            scores.append((j - from, cross / sqrt(power * variance)))
        }
        guard let best = scores.max(by: { $0.1 < $1.1 }), best.1 > 0.65,
              !scores.contains(where: { abs($0.0 - best.0) > 6 && $0.1 > best.1 - 0.08 }) else { return nil }
        return best.0
    }

    public static func onsets(_ rms: [Double]) -> [Int] {
        guard let peak = rms.max(), peak > 0.0001 else { return [] }
        var floor = 0.0, hits = [Int]()
        for (i, value) in rms.enumerated() {
            if value > max(peak * 0.09, floor * 1.85), i - (hits.last ?? -22) >= 22 {
                hits.append(i)
            }
            floor += (value - floor) * 0.12
        }
        return hits
    }

    public static func tempo(_ hits: [Int]) -> Double? {
        guard hits.count >= 4 else { return nil }
        let intervals = zip(hits.dropFirst(), hits).map { $0 - $1 }.filter { (25...120).contains($0) }
        guard intervals.count >= 3 else { return nil }
        var bins = [Int](repeating: 0, count: 121)
        for interval in intervals { bins[interval] += 1 }
        guard let mode = bins.indices.max(by: { bins[$0] < bins[$1] }) else { return nil }
        let near = intervals.filter { abs($0 - mode) <= 2 }
        guard near.count * 2 >= intervals.count else { return nil }
        return 6000 * Double(near.count) / Double(near.reduce(0, +))
    }
}
