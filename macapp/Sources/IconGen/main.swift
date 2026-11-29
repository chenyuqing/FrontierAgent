// Draws the app icon and writes a complete .iconset directory.
//
// Run with: swift run IconGen <output.iconset>
//
// The icon is generated rather than checked in so it can be changed in one
// place and regenerated at every size. The mark is deliberately geometric: it
// has to stay legible at 16pt in the Dock and the menu bar, where anything
// illustrative turns to mush.

import AppKit
import CoreGraphics
import Foundation

/// One entry in a macOS .iconset. Both scales of each point size are required
/// for `iconutil` to produce a complete .icns.
private struct IconSize {
    let points: Int
    let scale: Int

    var pixels: Int { points * scale }
    var filename: String {
        scale == 1 ? "icon_\(points)x\(points).png" : "icon_\(points)x\(points)@2x.png"
    }
}

private let sizes: [IconSize] = [
    IconSize(points: 16, scale: 1), IconSize(points: 16, scale: 2),
    IconSize(points: 32, scale: 1), IconSize(points: 32, scale: 2),
    IconSize(points: 128, scale: 1), IconSize(points: 128, scale: 2),
    IconSize(points: 256, scale: 1), IconSize(points: 256, scale: 2),
    IconSize(points: 512, scale: 1), IconSize(points: 512, scale: 2),
]

// MARK: - Palette

private let backgroundTop = CGColor(red: 0.11, green: 0.13, blue: 0.20, alpha: 1)
private let backgroundBottom = CGColor(red: 0.05, green: 0.06, blue: 0.10, alpha: 1)
private let markColor = CGColor(red: 1.00, green: 0.72, blue: 0.29, alpha: 1)
private let markDim = CGColor(red: 1.00, green: 0.72, blue: 0.29, alpha: 0.45)

// MARK: - Drawing

/// Draws the icon into `context` at `size`×`size` pixels.
///
/// The mark is two ascending chevrons and a horizon line: forward motion over a
/// frontier. Every measurement is a fraction of `size`, so the 16pt and 1024pt
/// renders are the same drawing rather than two drawings that drift apart.
private func draw(in context: CGContext, size: CGFloat) {
    let rect = CGRect(x: 0, y: 0, width: size, height: size)

    // Rounded-rect background with a vertical gradient. macOS applies its own
    // mask to Dock icons, but drawing the radius keeps standalone previews
    // (Finder's Get Info, the About panel) looking right.
    let radius = size * 0.223  // Apple's continuous-corner ratio, near enough
    let path = CGPath(roundedRect: rect, cornerWidth: radius, cornerHeight: radius,
                      transform: nil)
    context.saveGState()
    context.addPath(path)
    context.clip()

    if let space = CGColorSpace(name: CGColorSpace.sRGB),
       let gradient = CGGradient(colorsSpace: space,
                                colors: [backgroundTop, backgroundBottom] as CFArray,
                                locations: [0, 1]) {
        context.drawLinearGradient(
            gradient,
            start: CGPoint(x: 0, y: size),
            end: CGPoint(x: 0, y: 0),
            options: []
        )
    } else {
        context.setFillColor(backgroundBottom)
        context.fill(rect)
    }

    // Chevron geometry. Line width scales with the canvas and is floored at one
    // pixel so the 16pt render does not lose the stroke entirely.
    let lineWidth = max(1, size * 0.075)
    context.setLineCap(.round)
    context.setLineJoin(.round)
    context.setLineWidth(lineWidth)

    let midX = size * 0.5
    let halfSpan = size * 0.19

    /// One chevron pointing up, apex at `apexY`, drawn in `color`.
    func chevron(apexY: CGFloat, dropTo bottomY: CGFloat, color: CGColor) {
        context.setStrokeColor(color)
        context.beginPath()
        context.move(to: CGPoint(x: midX - halfSpan, y: bottomY))
        context.addLine(to: CGPoint(x: midX, y: apexY))
        context.addLine(to: CGPoint(x: midX + halfSpan, y: bottomY))
        context.strokePath()
    }

    // Upper chevron is dimmed: it reads as the one still being approached.
    chevron(apexY: size * 0.78, dropTo: size * 0.60, color: markDim)
    chevron(apexY: size * 0.58, dropTo: size * 0.40, color: markColor)

    // Horizon line under the mark — the frontier being crossed.
    context.setStrokeColor(markColor)
    context.setLineWidth(lineWidth * 0.8)
    context.beginPath()
    context.move(to: CGPoint(x: midX - halfSpan * 1.25, y: size * 0.265))
    context.addLine(to: CGPoint(x: midX + halfSpan * 1.25, y: size * 0.265))
    context.strokePath()

    context.restoreGState()
}

/// Renders one PNG at `pixels`×`pixels`.
private func renderPNG(pixels: Int) throws -> Data {
    guard let space = CGColorSpace(name: CGColorSpace.sRGB),
          let context = CGContext(
              data: nil, width: pixels, height: pixels,
              bitsPerComponent: 8, bytesPerRow: 0, space: space,
              bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
          )
    else {
        throw IconError.contextCreationFailed(pixels: pixels)
    }

    context.setAllowsAntialiasing(true)
    context.interpolationQuality = .high
    draw(in: context, size: CGFloat(pixels))

    guard let image = context.makeImage() else {
        throw IconError.imageCreationFailed(pixels: pixels)
    }
    let bitmap = NSBitmapImageRep(cgImage: image)
    bitmap.size = NSSize(width: pixels, height: pixels)
    guard let data = bitmap.representation(using: .png, properties: [:]) else {
        throw IconError.pngEncodingFailed(pixels: pixels)
    }
    return data
}

private enum IconError: Error, CustomStringConvertible {
    case contextCreationFailed(pixels: Int)
    case imageCreationFailed(pixels: Int)
    case pngEncodingFailed(pixels: Int)
    case missingArgument

    var description: String {
        switch self {
        case .contextCreationFailed(let pixels):
            return "could not create a \(pixels)px bitmap context"
        case .imageCreationFailed(let pixels):
            return "could not snapshot the \(pixels)px context"
        case .pngEncodingFailed(let pixels):
            return "could not PNG-encode the \(pixels)px image"
        case .missingArgument:
            return "usage: IconGen <output.iconset>"
        }
    }
}

// MARK: - Entry point

do {
    guard CommandLine.arguments.count > 1 else { throw IconError.missingArgument }
    let outputURL = URL(fileURLWithPath: CommandLine.arguments[1])
    try FileManager.default.createDirectory(at: outputURL, withIntermediateDirectories: true)

    for size in sizes {
        let data = try renderPNG(pixels: size.pixels)
        try data.write(to: outputURL.appendingPathComponent(size.filename))
    }
    print("wrote \(sizes.count) PNGs to \(outputURL.path)")
} catch {
    FileHandle.standardError.write("IconGen: \(error)\n".data(using: .utf8)!)
    exit(1)
}
