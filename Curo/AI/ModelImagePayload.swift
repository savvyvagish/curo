import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// Maps between the original screenshot's pixels and the pixels the model
/// actually saw.
///
/// Recorded even when nothing was resized. An identity transform that is
/// *explicitly* identity is very different from an assumption that no resizing
/// ever happens: the moment a request has to be shrunk to fit a size limit, the
/// conversion is already in place and every downstream coordinate stays correct.
struct ImageTransform: Equatable {

    /// Model image pixels ÷ screenshot pixels. `(1, 1)` when untouched.
    let scale: CGSize

    static let identity = ImageTransform(scale: CGSize(width: 1, height: 1))

    var isIdentity: Bool { scale.width == 1 && scale.height == 1 }

    func modelPoint(fromScreenshotPixel point: CGPoint) -> CGPoint {
        CGPoint(x: point.x * scale.width, y: point.y * scale.height)
    }

    func screenshotPixel(fromModelPoint point: CGPoint) -> CGPoint {
        guard scale.width != 0, scale.height != 0 else { return point }
        return CGPoint(x: point.x / scale.width, y: point.y / scale.height)
    }

    func screenshotRect(fromModelRect rect: CGRect) -> CGRect {
        guard scale.width != 0, scale.height != 0 else { return rect }
        return CGRect(
            x: rect.minX / scale.width,
            y: rect.minY / scale.height,
            width: rect.width / scale.width,
            height: rect.height / scale.height
        )
    }
}

/// A screenshot encoded for transmission, with the metadata needed to interpret
/// any coordinates the model returns about it.
struct ModelImagePayload {

    let base64Data: String
    let mimeType: String

    /// Pixel size of the image the model received.
    let pixelSize: CGSize

    /// Relationship back to the original screenshot.
    let transform: ImageTransform

    /// Encoded byte count before base64, for diagnostics and limit checks.
    let byteCount: Int
}

/// Turns a `CapturedScreen` into bytes any provider can read.
///
/// Shared by both adapters: the encoding itself is provider-neutral, and only
/// the size ceiling differs, which is why that arrives as a parameter.
enum ScreenEncoder {

    /// PNG, at the capture's native resolution.
    ///
    /// PNG rather than JPEG deliberately: screenshots are flat colour and sharp
    /// text, exactly the content JPEG damages most, and its artefacts land
    /// hardest on the small UI affordances Curo needs the model to read. Lossless
    /// also means no recompression step can shift an edge and move a target.
    ///
    /// No downscaling is applied. The capture goes as-is so nothing distorts the
    /// coordinate relationship, and `ImageTransform.identity` records that.
    ///
    /// - Parameter maximumBytes: the calling provider's request ceiling. Passed
    ///   in rather than hardcoded, because the limits differ substantially —
    ///   Gemini caps inline requests at 20MB, OpenAI at 512MB — and baking one
    ///   vendor's number into the shared encoder would silently misjudge the
    ///   other.
    static func encode(
        _ screen: CapturedScreen,
        maximumBytes: Int
    ) throws -> ModelImagePayload {
        let data = NSMutableData()

        guard let destination = CGImageDestinationCreateWithData(
            data as CFMutableData,
            UTType.png.identifier as CFString,
            1,
            nil
        ) else {
            throw AIError.invalidResponse(diagnostic: "could not create a PNG encoder")
        }

        CGImageDestinationAddImage(destination, screen.image, nil)

        guard CGImageDestinationFinalize(destination) else {
            throw AIError.invalidResponse(diagnostic: "the screenshot could not be encoded as PNG")
        }

        let bytes = data as Data

        guard bytes.count < maximumBytes else {
            throw AIError.invalidResponse(
                diagnostic: """
                    encoded screenshot is \(bytes.count / 1_048_576)MB, above the \
                    provider's \(maximumBytes / 1_048_576)MB request limit
                    """
            )
        }

        return ModelImagePayload(
            base64Data: bytes.base64EncodedString(),
            mimeType: "image/png",
            pixelSize: screen.pixelSize,
            transform: .identity,
            byteCount: bytes.count
        )
    }
}
