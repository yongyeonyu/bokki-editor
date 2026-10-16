import AVFoundation

/// Writes an `EditPlan` as a new movie without re-encoding.
///
/// Kept ranges are placed on an `AVMutableComposition` and written with the passthrough preset.
/// For a cut that starts between keyframes AVFoundation keeps the samples from the previous keyframe
/// (flagged DoNotDisplay) and hides them with an edit list, so the cut is frame-exact while every
/// stored sample stays byte-identical to the original. Several segments become several edit-list
/// entries over one continuous sample table.
public enum CutExporter {
    /// Returns human-readable notes about anything that could not be carried over (never silent loss).
    @discardableResult
    public static func export(
        plan: EditPlan,
        destination: URL,
        container: OutputContainer = .mov,
        progress: @escaping @Sendable (Double) -> Void
    ) async throws -> [String] {
        guard !plan.segments.isEmpty else { throw CoreError(tr("There is nothing to export.", "내보낼 구간이 없습니다.")) }
        for s in plan.segments {
            guard CMTimeCompare(s.start.cmTime, .zero) >= 0, CMTimeCompare(s.end.cmTime, s.start.cmTime) > 0 else {
                throw CoreError(tr("Invalid segment start/end in \(s.source.lastPathComponent)", "구간의 시작/끝이 올바르지 않습니다: \(s.source.lastPathComponent)"))
            }
            guard FileManager.default.isReadableFile(atPath: s.source.path) else {
                throw CoreError(tr("Can't read the source file: \(s.source.path)", "원본 파일을 읽을 수 없습니다: \(s.source.path)"))
            }
        }
        guard !FileManager.default.fileExists(atPath: destination.path) else {
            throw CoreError(tr("The output file already exists: \(destination.path)", "출력 파일이 이미 존재합니다: \(destination.path)"))
        }

        let sources = plan.sources
        let issues = try await Compatibility.check(sources)
        guard issues.isEmpty else {
            throw CoreError(tr("These videos can't be joined without re-encoding.\n", "무손실로 이어붙일 수 없는 조합입니다.\n") + issues.joined(separator: "\n"))
        }
        try await requireFrameAligned(plan)

        var notes: [String] = []
        let copyMetadataTracks: Bool
        if container == .mov {
            copyMetadataTracks = try await Compatibility.sameMetadataLayout(sources)
            if !copyMetadataTracks { notes.append(tr("The videos have different auxiliary metadata tracks, so those tracks (mebx) were not copied.", "영상마다 보조 메타데이터 트랙 구성이 달라 보조 트랙(mebx)은 복사하지 않았습니다.")) }
        } else {
            copyMetadataTracks = false
            notes.append(tr("MP4 output can't hold capture metadata or auxiliary tracks (mebx).", "MP4 출력에는 촬영 메타데이터와 보조 트랙(mebx)이 담기지 않습니다."))
        }

        var assets: [URL: AVURLAsset] = [:]
        var tracksBySource: [URL: [AVMediaType: [AVAssetTrack]]] = [:]
        for url in sources {
            let asset = AVURLAsset(url: url)
            assets[url] = asset
            var byType: [AVMediaType: [AVAssetTrack]] = [:]
            for type in [AVMediaType.video, .audio] + (copyMetadataTracks ? [.metadata] : []) {
                byType[type] = try await asset.loadTracks(withMediaType: type)
            }
            tracksBySource[url] = byType
        }

        let composition = AVMutableComposition()
        let template = tracksBySource[sources[0]]!
        var pairs: [(type: AVMediaType, index: Int, track: AVMutableCompositionTrack)] = []
        for type in [AVMediaType.video, .audio, .metadata] {
            for (index, source) in (template[type] ?? []).enumerated() {
                guard let track = composition.addMutableTrack(withMediaType: type, preferredTrackID: kCMPersistentTrackID_Invalid) else { continue }
                if type == .video {
                    track.preferredTransform = try await source.load(.preferredTransform)
                    track.naturalTimeScale = try await source.load(.naturalTimeScale)
                }
                if let tag = try? await source.load(.extendedLanguageTag) { track.extendedLanguageTag = tag }
                pairs.append((type, index, track))
            }
        }

        var cursor = CMTime.zero
        for segment in plan.segments {
            let byType = tracksBySource[segment.source]!
            for pair in pairs {
                guard let source = byType[pair.type]?[safe: pair.index] else {
                    throw CoreError(tr("\(segment.source.lastPathComponent) has no \(pair.type.rawValue) track \(pair.index + 1).", "\(segment.source.lastPathComponent)에 \(pair.type.rawValue) 트랙 \(pair.index + 1)이 없습니다."))
                }
                try pair.track.insertTimeRange(segment.range, of: source, at: cursor)
            }
            cursor = CMTimeAdd(cursor, segment.duration)
        }

        guard let session = AVAssetExportSession(asset: composition, presetName: AVAssetExportPresetPassthrough) else {
            throw CoreError(tr("Couldn't create the export session.", "내보내기 세션을 만들 수 없습니다."))
        }
        session.outputURL = destination
        session.outputFileType = container.fileType
        session.shouldOptimizeForNetworkUse = false
        if container == .mov, let first = assets[sources[0]] {
            session.metadata = try await first.load(.metadata)
        }

        let poller = Task.detached {
            while !Task.isCancelled {
                progress(Double(session.progress))
                try? await Task.sleep(nanoseconds: 100_000_000)
            }
        }
        await withTaskCancellationHandler {
            await session.export()
        } onCancel: {
            session.cancelExport()
        }
        poller.cancel()

        if Task.isCancelled || session.status == .cancelled {
            try? FileManager.default.removeItem(at: destination)
            throw CancellationError()
        }
        guard session.status == .completed else {
            try? FileManager.default.removeItem(at: destination)
            throw session.error ?? CoreError(tr("Export failed.", "내보내기에 실패했습니다."))
        }

        // Keep Finder's dates from the first source clip.
        if let attrs = try? FileManager.default.attributesOfItem(atPath: sources[0].path) {
            var copied: [FileAttributeKey: Any] = [:]
            if let created = attrs[.creationDate] { copied[.creationDate] = created }
            if let modified = attrs[.modificationDate] { copied[.modificationDate] = modified }
            try? FileManager.default.setAttributes(copied, ofItemAtPath: destination.path)
        }
        progress(1)
        return notes
    }

    /// Every cut-in/out must sit exactly on a video frame boundary (use `FrameGrid` to place cuts).
    static func requireFrameAligned(_ plan: EditPlan) async throws {
        var grids: [URL: FrameGrid] = [:]
        for url in plan.sources { grids[url] = try await FrameGrid.load(url) }
        for s in plan.segments {
            let grid = grids[s.source]!
            let startOK = CMTimeCompare(s.start.cmTime, .zero) == 0 || grid.times.contains { CMTimeCompare($0, s.start.cmTime) == 0 }
            let endOK = CMTimeCompare(s.end.cmTime, grid.end) >= 0 || grid.times.contains { CMTimeCompare($0, s.end.cmTime) == 0 }
            if !startOK || !endOK {
                throw CoreError(tr("A cut isn't on a frame boundary (\(s.source.lastPathComponent)). Snap it with FrameGrid and try again.", "컷 위치가 프레임 경계가 아닙니다 (\(s.source.lastPathComponent)). FrameGrid로 위치를 맞춘 뒤 다시 시도하세요."))
            }
        }
    }
}

extension EditPlan {
    /// Moves every cut to the nearest video-frame boundary of its source.
    public func snappedToFrames() async throws -> EditPlan {
        var grids: [URL: FrameGrid] = [:]
        for url in sources { grids[url] = try await FrameGrid.load(url) }
        return EditPlan(segments: segments.map { s in
            let g = grids[s.source]!
            let start = CMTimeCompare(s.start.cmTime, .zero) == 0 ? CMTime.zero : g.nearest(s.start.cmTime)
            let end = CMTimeCompare(s.end.cmTime, g.end) >= 0 ? g.end : g.nearest(s.end.cmTime)
            return CutSegment(source: s.source, start: RationalTime(start), end: RationalTime(end))
        })
    }
}

extension Array {
    subscript(safe index: Int) -> Element? { indices.contains(index) ? self[index] : nil }
}
