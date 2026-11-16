import BOKKICore
import CoreGraphics

/// The selected clip's picture, edited on the preview: a crop box on the uncropped picture (crop mode), and two-finger
/// rotation and zoom. Each crop session and each two-finger gesture is one undo step.
extension EditorModel {
    /// Sets the target clip's adjustment inside an edit session (no undo step of its own).
    func liveSetClipAdjust(_ adjust: ClipAdjust) {
        guard let clipID = targetCut?.clipID, adjust != targetClipAdjust else { return }
        liveEdit { $0.setClipAdjust(clipID: clipID, adjust: adjust) }
    }

    /// Shows the whole picture (no crop, no free rotation or zoom) with the crop box on it.
    func beginCrop() {
        guard targetCut != nil, !pictureCropMode else { return }
        let original = targetClipAdjust
        cropOriginal = original
        beginSheetEdit()
        liveSetClipAdjust(ClipAdjust(quarterTurns: original.quarterTurns, isFlipped: original.isFlipped))
        pictureCropMode = true
    }

    /// The crop that crop mode starts from, as the box shows it (sides of the turned and mirrored picture).
    var cropBoxInsets: PictureInsets {
        guard let original = cropOriginal else { return PictureInsets() }
        return PictureInsets(seen: original).displayed(turns: targetClipAdjust.quarterTurns, flipped: targetClipAdjust.isFlipped)
    }

    /// A quarter turn or a mirror in crop mode (the box starts over on the turned picture).
    func cropTurn() {
        var a = targetClipAdjust; a = a.turned(clockwise: true); liveSetClipAdjust(a)
        cropOriginal = cropOriginal.map { var o = $0; o.cropLeft = 0; o.cropRight = 0; o.cropTop = 0; o.cropBottom = 0; return o }
    }
    func cropMirror() {
        var a = targetClipAdjust; a.isFlipped.toggle(); liveSetClipAdjust(a)
    }

    /// Leaves crop mode: keeps the box (`insets`, as shown) with the turn and mirror set in crop mode and the free
    /// rotation and zoom from before, or puts everything back.
    func endCrop(insets: PictureInsets?, keep: Bool) {
        guard pictureCropMode else { return }
        pictureCropMode = false
        defer { cropOriginal = nil }
        guard keep, let insets, let original = cropOriginal else { endSheetEdit(keep: false); return }
        let shown = targetClipAdjust
        let seen = insets.seen(turns: shown.quarterTurns, flipped: shown.isFlipped)
        liveSetClipAdjust(ClipAdjust(quarterTurns: shown.quarterTurns, isFlipped: shown.isFlipped, cropLeft: seen.left, cropRight: seen.right,
                                     cropTop: seen.top, cropBottom: seen.bottom, angle: original.angle, zoom: original.zoom))
        endSheetEdit(keep: true)
    }

    /// Everything back to the picture as filmed (one undo step).
    func resetPicture() {
        if pictureCropMode { liveSetClipAdjust(ClipAdjust()); cropOriginal = ClipAdjust() } else { setTargetClipAdjust(ClipAdjust()) }
    }

    // MARK: two fingers

    func pictureGestureBegan() { beginSheetEdit() }

    /// `angle` in degrees and `zoom` relative to where the gesture started (`base`). The angle sticks to the quarter
    /// turns within 3°.
    func pictureGestureChanged(base: ClipAdjust, rotation: Double, magnification: Double) {
        var angle = base.angle + rotation
        while angle > 180 { angle -= 360 }
        while angle < -180 { angle += 360 }
        if let near = [-180.0, -90, 0, 90, 180].first(where: { abs($0 - angle) < 3 }) { angle = near }
        var next = base
        next = ClipAdjust(quarterTurns: base.quarterTurns, isFlipped: base.isFlipped, cropLeft: base.cropLeft, cropRight: base.cropRight,
                          cropTop: base.cropTop, cropBottom: base.cropBottom, angle: angle, zoom: base.zoom * magnification)
        liveSetClipAdjust(next)
    }

    func pictureGestureEnded() { endSheetEdit(keep: true) }
}

/// The four sides cut away, as fractions of a picture.
struct PictureInsets: Equatable {
    var left = 0.0, top = 0.0, right = 0.0, bottom = 0.0

    init(left: Double = 0, top: Double = 0, right: Double = 0, bottom: Double = 0) {
        (self.left, self.top, self.right, self.bottom) = (left, top, right, bottom)
    }
    init(seen a: ClipAdjust) { self.init(left: a.cropLeft, top: a.cropTop, right: a.cropRight, bottom: a.cropBottom) }

    /// From the picture as filmed to the picture as shown: mirrored first, then turned clockwise (`JoinLayout.adjusted`).
    /// A clockwise quarter turn takes the left side to the top, the top to the right, and so on.
    func displayed(turns: Int, flipped: Bool) -> PictureInsets {
        var i = flipped ? PictureInsets(left: right, top: top, right: left, bottom: bottom) : self
        for _ in 0..<(((turns % 4) + 4) % 4) { i = PictureInsets(left: i.bottom, top: i.left, right: i.top, bottom: i.right) }
        return i
    }

    /// Back from the shown picture to the filmed one.
    func seen(turns: Int, flipped: Bool) -> PictureInsets {
        var i = self
        for _ in 0..<(((turns % 4) + 4) % 4) { i = PictureInsets(left: i.top, top: i.right, right: i.bottom, bottom: i.left) }
        return flipped ? PictureInsets(left: i.right, top: i.top, right: i.left, bottom: i.bottom) : i
    }
}
