import Foundation

/// Decodes OpenAI's bounding-box output into Curo's contract.
///
/// Unlike Gemini, OpenAI's models have no single trained box convention to
/// request, so Curo's OpenAI schema asks for the contract directly: `x`, `y`,
/// `width`, `height` as fractions 0–1, x-first, origin top-left. That makes the
/// schema itself the specification, which is the most reliable option available
/// when the model has no native format of its own.
///
/// This decoder therefore converts **x/y/width/height → min/max**, where the
/// Gemini decoder converts **y-first min/max 0–1000 → x-first 0–1**. The two
/// formats are genuinely different, which is the whole reason each provider owns
/// its own decoder.
enum OpenAITargetDecoder {

    static func decode(
        x: Double,
        y: Double,
        width: Double,
        height: Double,
        label: String,
        semanticDescription: String,
        confidence: Double? = nil
    ) -> ScreenTarget? {
        ScreenTarget.validated(
            label: label,
            semanticDescription: semanticDescription,
            minX: x,
            minY: y,
            maxX: x + width,
            maxY: y + height,
            confidence: confidence
        )
    }
}
