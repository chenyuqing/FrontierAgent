import AppKit
import ImageIO
import Foundation

// The user's dog artwork, cropped to the upper square to emphasize its face.
let root = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
let input = CommandLine.arguments.count > 2 ? URL(fileURLWithPath: CommandLine.arguments[2]) : root.deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Design/dog.png")
guard let source = CGImageSourceCreateWithURL(input as CFURL, nil), let original = CGImageSourceCreateImageAtIndex(source, 0, nil) else { fatalError("Cannot read dog artwork") }
let edge = min(original.width, original.height)
let crop = CGRect(x: (original.width - edge) / 2, y: 0, width: edge, height: edge)
guard let face = original.cropping(to: crop) else { fatalError("Cannot crop dog artwork") }
guard let context = CGContext(data: nil, width: 1024, height: 1024, bitsPerComponent: 8, bytesPerRow: 4096, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { fatalError("Cannot create icon bitmap") }
context.interpolationQuality = .high
context.setFillColor(CGColor(red: 0.98, green: 0.96, blue: 0.91, alpha: 1))
context.fill(CGRect(x: 0, y: 0, width: 1024, height: 1024))
context.draw(face, in: CGRect(x: 0, y: 0, width: 1024, height: 1024))
guard let image = context.makeImage(), let destination = CGImageDestinationCreateWithURL(root.appendingPathComponent("AppIcon.png") as CFURL, "public.png" as CFString, 1, nil) else { fatalError("Cannot write icon") }
CGImageDestinationAddImage(destination, image, nil)
guard CGImageDestinationFinalize(destination) else { fatalError("Icon write failed") }
