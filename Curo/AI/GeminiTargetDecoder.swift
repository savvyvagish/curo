import Foundation

/// Decodes Gemini's native bounding-box format into Curo's contract.
///
/// Lives in the Gemini adapter deliberately: `ScreenTarget` must not know how
/// any particular vendor represents a box.
///
/// Gemini emits `box_2d` as `[ymin, xmin, ymax, xmax]`, integers normalised to
/// **0–1000** — Y first, and not 0–1. Curo requests exactly that rather than
/// asking for 0–1 x-first values, because it is the format the model is trained
/// to produce; making the model renormalise invites arithmetic errors from the
/// model itself. The reordering happens here, once, where it is tested.
///
/// This behaviour is unchanged from the original Phase 2 implementation; only
/// its location moved.
enum GeminiTargetDecoder {

    /// Gemini's normalisation range.
    static let coordinateScale = 1000.0

    static func decode(
        box: [Int],
        label: String,
        semanticDescription: String
    ) -> ScreenTarget? {
        guard box.count == 4 else { return nil }

        return ScreenTarget.validated(
            label: label,
            semanticDescription: semanticDescription,
            minX: Double(box[1]) / coordinateScale,   // xmin is index 1
            minY: Double(box[0]) / coordinateScale,   // ymin is index 0
            maxX: Double(box[3]) / coordinateScale,   // xmax is index 3
            maxY: Double(box[2]) / coordinateScale    // ymax is index 2
        )
    }
}
