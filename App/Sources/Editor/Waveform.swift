import AVFoundation

enum Waveform {
    static let bucketsPerSecond = 100

    /// Peak amplitude (0...1) per 10 ms of the first audio track, decoded cheaply at 8 kHz mono.
    static func peaks(of asset: AVURLAsset) async -> [Float] {
        guard let track = try? await asset.loadTracks(withMediaType: .audio).first else { return [] }
        return await Task.detached(priority: .utility) { () -> [Float] in
            guard let reader = try? AVAssetReader(asset: asset) else { return [] }
            let output = AVAssetReaderTrackOutput(track: track, outputSettings: [
                AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: 8000, AVNumberOfChannelsKey: 1,
                AVLinearPCMBitDepthKey: 16, AVLinearPCMIsFloatKey: false, AVLinearPCMIsBigEndianKey: false, AVLinearPCMIsNonInterleaved: false,
            ])
            guard reader.canAdd(output) else { return [] }
            reader.add(output)
            guard reader.startReading() else { return [] }

            let bucket = 8000 / bucketsPerSecond
            var result: [Float] = []
            var peak: Int16 = 0, count = 0
            while let sample = output.copyNextSampleBuffer(), let block = CMSampleBufferGetDataBuffer(sample) {
                let length = CMBlockBufferGetDataLength(block)
                var chunk = [Int16](repeating: 0, count: length / 2)
                CMBlockBufferCopyDataBytes(block, atOffset: 0, dataLength: length, destination: &chunk)
                for value in chunk {
                    peak = max(peak, value == Int16.min ? Int16.max : abs(value))
                    count += 1
                    if count == bucket { result.append(Float(peak) / Float(Int16.max)); peak = 0; count = 0 }
                }
            }
            if count > 0 { result.append(Float(peak) / Float(Int16.max)) }
            return result
        }.value
    }
}
