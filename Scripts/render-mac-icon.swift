import Foundation
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers

// Flattened iOS exports already have rounded corners. Fit the intact artwork
// into the macOS icon canvas (824px artwork in 1024px); add transparent padding
// only, without a second mask, shadow, colour treatment or crop.
let sourceURL = URL(fileURLWithPath: CommandLine.arguments[1])
let outputURL = URL(fileURLWithPath: CommandLine.arguments[2])
guard let source = CGImageSourceCreateWithURL(sourceURL as CFURL, nil),
      let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else { fatalError("Cannot read icon export") }
for (points, scale) in [(16,1),(16,2),(32,1),(32,2),(128,1),(128,2),(256,1),(256,2),(512,1),(512,2)] {
    let pixels = points * scale
    guard let context = CGContext(data: nil, width: pixels, height: pixels, bitsPerComponent: 8,
        bytesPerRow: 0, space: image.colorSpace ?? CGColorSpace(name: CGColorSpace.sRGB)!,
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { fatalError("Cannot create icon canvas") }
    let edge = CGFloat(pixels) * 824 / 1024
    let inset = (CGFloat(pixels) - edge) / 2
    context.interpolationQuality = .high
    context.draw(image, in: CGRect(x: inset, y: inset, width: edge, height: edge))
    let suffix = scale == 2 ? "@2x" : ""
    let url = outputURL.appendingPathComponent("icon_\(points)x\(points)\(suffix).png")
    guard let result = context.makeImage(),
          let destination = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil)
    else { fatalError("Cannot write icon canvas") }
    CGImageDestinationAddImage(destination, result, nil)
    guard CGImageDestinationFinalize(destination) else { fatalError("Cannot finalize icon") }
}
