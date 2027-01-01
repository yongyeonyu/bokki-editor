// Appended only to PreviewPicture.swift in the isolated QA app copy.
import CoreMedia

extension FrameTouchSurface.PictureInput {
    func interruptForQA() {
        changed = true
        touchesCancelled([], with: UIEvent())
        reset()
    }
}

@MainActor func reviewChecks() -> String {
    var errors: [String] = []
    let defaults = UserDefaults.standard
    let previous = defaults.object(forKey: EditorModel.restoreKey)
    defer { defaults.set(previous, forKey: EditorModel.restoreKey) }
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let store = ProjectStore(directory: root)
    var p = EditProject(name:"Review")
    let clip = ClipRef(assetIdentifier:"qa",filename:"qa.mov",creationDate:nil,pixelWidth:1280,pixelHeight:720,duration:RationalTime(value:5,timescale:1))
    p.addClip(clip)
    let key = p.cuts[0].id
    let model = EditorModel(project:p,isNew:false,library:PhotoLibrary(),store:store)
    model.loadState = .ready
    model.beginSheetEdit()
    model.liveEdit(rebuild:false) { $0.setFrame(cutID:key,adjust:ClipAdjust(zoom:2)) }
    model.autosaveNow()
    func reopened() -> EditProject? { ProjectStore(directory: root).projects.first }
    if reopened()?.cuts != p.cuts { errors.append("draft") }
    model.endSheetEdit(keep:true)
    model.autosaveNow()
    if let saved = reopened(), saved.cuts[0].frameAdjust?.zoom == 2, store.history(for:saved)?.undo.last?.cuts == p.cuts {} else { errors.append("history") }
    model.beginSheetEdit()
    model.liveEdit(rebuild:false) { $0.setFrame(cutID:key,adjust:ClipAdjust(zoom:3)) }
    model.autosaveNow()
    model.endSheetEdit(keep:false)
    if reopened()?.cuts.first?.frameAdjust?.zoom != 2 || model.project.cuts.first?.frameAdjust?.zoom != 2 {
        errors.append("rollback")
    }
    for i in 0..<150 {
        var item = p
        item.name = String(i)
        model.undoStack.append(item)
        model.redoStack.append(item)
    }
    if model.undoStack.count != 100 || model.redoStack.count != 100 ||
        model.undoStack.entries.first?.name != "50" || model.redoStack.popLast()?.name != "149" {
        errors.append("undo")
    }
    var many = p
    many.cuts = Array(repeating:p.cuts[0],count:3000)
    for _ in 0..<6 { model.undoStack.append(many) }
    if model.undoStack.count != 3 { errors.append("large") }
    many.cuts = Array(repeating:p.cuts[0],count:12001)
    model.undoStack.append(many)
    if model.undoStack.count != 1 { errors.append("latest") }
    let surface = FrameTouchSurface.Surface(frame:.zero)
    var committed: Bool?
    surface.ended = { keep in committed = keep }
    (surface.gestureRecognizers?.first as? FrameTouchSurface.PictureInput)?.interruptForQA()
    if committed != false { errors.append("cancel") }
    p.setClipFill(clipID:clip.id,fill:true)
    if FinalierExport.editNotes(p).isEmpty { errors.append("handoff") }
    p.setFrame(cutID:key,adjust:ClipAdjust(zoom:2))
    var overrides = p.frameOverrides
    let affected = p.frameGuides(target:CGSize(width:400,height:400),fill:false,overrides:overrides) { _ in CGSize(width:1280,height:720) }
    for id in FrameGuide.resetKeys(for: affected) { overrides[id] = nil }
    p.applyFrameOverrides(overrides)
    if p.pictureFill(for:p.cuts[0]) != nil || p.pictureAdjust(for:p.cuts[0])?.zoom != 2 { errors.append("reset") }
    // A dropped preview slot must never change a project or its undo history.
    let snapshot = model.project
    let beforeCount = model.undoStack.count
    for _ in 0..<12 {
        model.thumbnails[UUID()] = ThumbnailSet(times: Array(repeating: .zero, count: 100),
            images: Array(repeating: UIImage(), count: 100))
    }
    model.trimThumbnails()
    func retained() -> Int { model.thumbnails.values.reduce(0) { $0 + $1.images.compactMap { $0 }.count } }
    let normal = retained()
    model.trimThumbnails(pressure: true)
    if normal > 512 || retained() > 128 || retained() >= normal ||
        model.thumbnails.values.contains(where: { $0.images.first == nil || $0.images[0] == nil }) ||
        model.project != snapshot || model.undoStack.count != beforeCount { errors.append("thumbnails") }

    many.cuts = (0..<300).map { i in
        var cut = p.cuts[0]
        cut.id = UUID()
        cut.isDeleted = i.isMultiple(of: 3)
        return cut
    }
    let geometry = StripGeometry(many, starts: many.timelineStarts())
    var hidden = many
    for i in hidden.cuts.indices { hidden.cuts[i].isDeleted = true }
    for sample in [many, hidden, p, many] {
        model.project = sample
        let keptIDs = Set(sample.cuts.filter { !$0.isDeleted }.map(\.clipID))
        if model.stripClips.kept != keptIDs || model.clipOrder != [clip.id] ||
            model.editDuration != sample.keptDuration || model.referenceClipID != keptIDs.first {
            errors.append("stripVisibility")
        }
        if model.baseTimelineDuration != sample.timelineDuration ||
            model.emptyGaps(.audio).last?.end != sample.timelineDuration.seconds { errors.append("baseDuration") }
        for seconds in [0, 0.1, 4.999, 5, 10, 14.999, 15, 1500] {
            let instant = CMTime(seconds: seconds, preferredTimescale: 24000)
            if model.playbackIndex.keptTime(forTimeline: instant) != sample.keptTime(forTimeline: instant) {
                errors.append("ruler")
            }
            if model.nextPlayableTime(from: instant) != sample.playableTime(from: instant) { errors.append("next") }
        }
    }
    for compressed in [false, true] {
        let mapping = many.timelineMapping(compressDeleted: compressed)
        for center in [0.0, 45.0, 310.0, 850.0, 1499.0] {
            let projection = TimelineProjection(mapping: mapping, playhead: mapping.display(center), width: 390, pps: 30)
            let window = geometry.visible(projection)
            for i in many.cuts.indices {
                let start = geometry.starts[i].seconds
                let a = projection.x(start), b = projection.x(start + many.cuts[i].timelineDuration.seconds)
                if b > a + 0.5 && a <= 390 && b >= 0 && !window.contains(i) { errors.append("strip") }
            }
            if window.count > 10 { errors.append("offscreen") }
        }
    }
    many.cuts[1].transitionOut = 0.5
    if StripGeometry(many, starts: many.timelineStarts()).sequential { errors.append("overlap") }
    return errors.isEmpty ? "pass" : errors.joined(separator:",")
}
