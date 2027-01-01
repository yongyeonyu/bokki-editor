import BokkiEncoderCore
import CoreGraphics
import Foundation

/// The size and quality the export is brought to when the user picks a canvas shape or a preset. Every cut is then re-encoded
/// into this frame (the codec, colour and sound format still follow the reference clip), so nothing is a stream copy.
public struct OutputSpec: Sendable, Equatable {
    /// How a picture that does not have the canvas's shape is placed: whole picture with black bars (`fit`), or the canvas
    /// filled and the overflow cropped (`fill`).
    public enum Fit: String, Sendable, CaseIterable { case fit, fill }

    /// Shape of the canvas.
    public enum Canvas: String, Sendable, CaseIterable {
        case original, portrait, square, landscape, fourFive, threeFour
        /// width : height, nil for the reference clip's own shape
        public var ratio: Double? {
            switch self {
            case .original: nil
            case .portrait: 9.0 / 16.0
            case .fourFive: 4.0 / 5.0
            case .threeFour: 3.0 / 4.0
            case .square: 1
            case .landscape: 16.0 / 9.0
            }
        }
    }

    /// Size and quality preset.
    public enum Preset: String, Sendable, CaseIterable {
        case original, uhd2160, hd1080, hd720, small
        /// Shorter side of the frame in pixels (1080p: 1080), nil for the reference clip's own
        public var shortSide: Double? {
            switch self {
            case .original: nil
            case .uhd2160: 2160
            case .hd1080: 1080
            case .hd720: 720
            case .small: 480
            }
        }
        /// Bits per pixel per frame, nil to scale the reference clip's bitrate with the picture size
        public var bitsPerPixel: Double? {
            switch self {
            case .original: nil
            case .uhd2160: 0.09
            case .hd1080: 0.09
            case .hd720: 0.1
            case .small: 0.06
            }
        }
    }

    /// Display size of the output in pixels (even numbers).
    public typealias Codec = EncoderOutputPolicy.Codec
    public var codec: Codec = .source
    public var width: Int
    public var height: Int
    public var fit: Fit
    public var bitsPerPixel: Double?
    /// Output frame rate (24, 30, 60 ...); nil keeps the reference clip's.
    public var frameRate: Double?

    public init(width: Int, height: Int, fit: Fit, bitsPerPixel: Double?, frameRate: Double? = nil) {
        self.width = width; self.height = height; self.fit = fit; self.bitsPerPixel = bitsPerPixel; self.frameRate = frameRate
    }

    /// The spec for a choice, or nil when the choice leaves the export exactly as it would be (original canvas and preset).
    /// `reference` is the display size of the reference clip. The frame's shorter side is the preset's (never more than the reference's own).
    public static func make(canvas: Canvas, preset: Preset, fit: Fit, reference: CGSize,
                            frameRate: Double? = nil, codec: Codec = .source) -> OutputSpec? {
        guard canvas != .original || preset != .original || frameRate != nil || codec != .source,
              reference.width > 0, reference.height > 0 else { return nil }
        let size = EncoderOutputPolicy.dimensions(reference: reference, ratio: canvas.ratio, shortSide: preset.shortSide)
        var spec = OutputSpec(width: Int(size.width), height: Int(size.height), fit: fit, bitsPerPixel: preset.bitsPerPixel, frameRate: frameRate)
        spec.codec = codec
        return spec
    }

    public var size: CGSize { CGSize(width: width, height: height) }
}

/// The frame an edit was given (the canvas sheet's choice), kept with the project so the edit opens in the same frame.
/// The values are the raw names of `OutputSpec.Canvas`, `.Preset` and `.Fit`; a name this build does not know reads as the default.
public struct OutputChoice: Codable, Hashable, Sendable {
    public var canvas: String
    public var preset: String
    public var fit: String
    public var frameRate: Double?

    public init(canvas: OutputSpec.Canvas, preset: OutputSpec.Preset, fit: OutputSpec.Fit, frameRate: Double?) {
        self.canvas = canvas.rawValue; self.preset = preset.rawValue; self.fit = fit.rawValue; self.frameRate = frameRate
    }
}
