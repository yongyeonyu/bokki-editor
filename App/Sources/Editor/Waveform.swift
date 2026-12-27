import AVFoundation

enum Waveform {
    static let bucketsPerSecond = 100

    /// How tall a bar is, 0...1, for a peak (0...1) at `gain`: on a decibel scale from -48 dB, the way editors draw sound,
    /// so speech and quiet room sound show as clear shapes instead of a flat dotted line (a linear scale left everyday
    /// sound at a few percent). Above 1 the sound clips.
    static func level(_ peak: Float, gain: Double = 1) -> Double {
        let value = Double(peak) * gain
        guard value > 0 else { return 0 }
        return max(0, 1 + 20 * log10(value) / 48)
    }

    /// Peak amplitude (0...1) per 10 ms of the first audio track, decoded cheaply at 8 kHz mono.
    static func peaks(of asset: AVURLAsset) async -> [Float] {
        guard !Task.isCancelled, let track = try? await asset.loadTracks(withMediaType: .audio).first else { return [] }
        guard let reader = try? AVAssetReader(asset: asset) else { return [] }
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: [
            AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: 8000, AVNumberOfChannelsKey: 1,
            AVLinearPCMBitDepthKey: 16, AVLinearPCMIsFloatKey: false, AVLinearPCMIsBigEndianKey: false, AVLinearPCMIsNonInterleaved: false,
        ])
        guard reader.canAdd(output) else { return [] }
        output.alwaysCopiesSampleData = false
        reader.add(output)
        guard reader.startReading() else { return [] }

        let bucket = 8000 / bucketsPerSecond
        var result: [Float] = []
        var peak: Int16 = 0, count = 0
        var chunk: [Int16] = []
        while let sample = output.copyNextSampleBuffer(), let block = CMSampleBufferGetDataBuffer(sample) {
            if Task.isCancelled {
                reader.cancelReading()
                return []
            }
            let length = CMBlockBufferGetDataLength(block)
            guard length > 0, length.isMultiple(of: MemoryLayout<Int16>.stride) else { return [] }
            let samples = length / MemoryLayout<Int16>.stride
            if samples > chunk.count { chunk = Array(repeating: 0, count: samples) }
            let status = chunk.withUnsafeMutableBytes { bytes in
                CMBlockBufferCopyDataBytes(block, atOffset: 0, dataLength: length, destination: bytes.baseAddress!)
            }
            guard status == noErr else { return [] }
            for value in chunk.prefix(samples) {
                peak = max(peak, value == Int16.min ? Int16.max : abs(value))
                count += 1
                if count == bucket { result.append(Float(peak) / Float(Int16.max)); peak = 0; count = 0 }
            }
        }
        if count > 0 { result.append(Float(peak) / Float(Int16.max)) }
        return result
    }
}
