// Add synthetic camera settings to a disposable JPEG made by make-framing-fixtures.sh.
// Usage: xcrun swift tools/make-camera-photo.swift /path/to/new-fixtures
import Foundation
import ImageIO
import UniformTypeIdentifiers

let folder = URL(fileURLWithPath: CommandLine.arguments[1])
let input = folder.appendingPathComponent("bk7-photo.jpg")
let output = folder.appendingPathComponent("cam-still.jpg")
guard !FileManager.default.fileExists(atPath: output.path),
      let source = CGImageSourceCreateWithURL(input as CFURL, nil),
      let writer = CGImageDestinationCreateWithURL(output as CFURL, UTType.jpeg.identifier as CFString, 1, nil) else {
    fatalError("Requires a new mixed-media fixture folder")
}
// Legacy CAM alias maps to Hanoi. Deliberately different from the default Rome sample.
let text = "BOKKI CAM;lutIdentifier=shotguide-hong_kong_90s;lutRecipeVersion=1;lutScope=full_frame;lutApplied=0;lutIntensity=0.65;outputRole=original"
let exif = [kCGImagePropertyExifUserComment: text]
CGImageDestinationAddImageFromSource(writer, source, 0, [kCGImagePropertyExifDictionary: exif] as CFDictionary)
guard CGImageDestinationFinalize(writer),
      let copy = CGImageSourceCreateWithURL(output as CFURL, nil),
      let properties = CGImageSourceCopyPropertiesAtIndex(copy, 0, nil) as? [String: Any],
      let written = properties[kCGImagePropertyExifDictionary as String] as? [String: Any],
      written[kCGImagePropertyExifUserComment as String] as? String == text else {
    fatalError("Missing CAM tag")
}
let attributes = try FileManager.default.attributesOfItem(atPath: input.path)
try FileManager.default.setAttributes([.modificationDate: attributes[.modificationDate]!], ofItemAtPath: output.path)
print(output.lastPathComponent)
