import AppKit

// Draws the placeholder app icon (a film strip with a playhead). Usage: swift tools/make_icon.swift <out.png>
let size = 1024
let space = CGColorSpaceCreateDeviceRGB()
let ctx = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                    bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
let gradient = CGGradient(colorsSpace: space, colors: [
    CGColor(red: 0.10, green: 0.16, blue: 0.30, alpha: 1), CGColor(red: 0.04, green: 0.07, blue: 0.14, alpha: 1)] as CFArray, locations: [0, 1])!
ctx.drawLinearGradient(gradient, start: CGPoint(x: 0, y: 1024), end: CGPoint(x: 1024, y: 0), options: [])

func rounded(_ r: CGRect, _ radius: CGFloat, fill: CGColor) {
    ctx.setFillColor(fill); ctx.addPath(CGPath(roundedRect: r, cornerWidth: radius, cornerHeight: radius, transform: nil)); ctx.fillPath()
}
let strip = CGRect(x: 112, y: 372, width: 800, height: 280)
rounded(strip, 36, fill: CGColor(red: 0.93, green: 0.94, blue: 0.96, alpha: 1))
let tileColors = [CGColor(red: 0.45, green: 0.62, blue: 0.40, alpha: 1), CGColor(red: 0.55, green: 0.66, blue: 0.48, alpha: 1),
                  CGColor(red: 0.50, green: 0.52, blue: 0.55, alpha: 1), CGColor(red: 0.40, green: 0.56, blue: 0.36, alpha: 1)]
for i in 0..<4 { rounded(CGRect(x: 136 + CGFloat(i) * 192, y: 396, width: 176, height: 232), 20, fill: tileColors[i]) }
// dimmed (deleted) tile
rounded(CGRect(x: 136 + 2 * 192, y: 396, width: 176, height: 232), 20, fill: CGColor(red: 1, green: 1, blue: 1, alpha: 0.72))
// selection outline
ctx.setStrokeColor(CGColor(red: 1.0, green: 0.80, blue: 0.0, alpha: 1)); ctx.setLineWidth(22)
ctx.addPath(CGPath(roundedRect: CGRect(x: 136 + 2 * 192 - 6, y: 390, width: 188, height: 244), cornerWidth: 26, cornerHeight: 26, transform: nil)); ctx.strokePath()
// playhead
rounded(CGRect(x: 488, y: 312, width: 48, height: 400), 24, fill: CGColor(red: 1, green: 1, blue: 1, alpha: 1))
let data = NSBitmapImageRep(cgImage: ctx.makeImage()!).representation(using: .png, properties: [:])!
try data.write(to: URL(fileURLWithPath: CommandLine.arguments[1]))
print("wrote", CommandLine.arguments[1])
