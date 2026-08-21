import Foundation

/// Codable mirrors of the Gemini **Interactions API** wire format.
///
/// Kept in one file and used nowhere outside `GeminiClient`, so the rest of Curo
/// never sees a provider's field names. If Google changes the shape, this file
/// changes and `ScreenAnalysis` does not.
///
/// Endpoint: `POST https://generativelanguage.googleapis.com/v1beta/interactions`
/// Auth:     `x-goog-api-key: <key>`
enum GeminiWire {

    // MARK: - Request

    struct Request: Encodable {
        let model: String
        let systemInstruction: String
        let input: [InputItem]
        let responseFormat: ResponseFormat

        enum CodingKeys: String, CodingKey {
            case model
            case systemInstruction = "system_instruction"
            case input
            case responseFormat = "response_format"
        }
    }

    /// The API takes a heterogeneous array of typed input items rather than the
    /// legacy `contents`/`parts` nesting.
    enum InputItem: Encodable {
        case text(String)
        case image(base64: String, mimeType: String)

        enum CodingKeys: String, CodingKey {
            case type, text, data
            case mimeType = "mime_type"
        }

        func encode(to encoder: any Encoder) throws {
            var container = encoder.container(keyedBy: CodingKeys.self)
            switch self {
            case .text(let text):
                try container.encode("text", forKey: .type)
                try container.encode(text, forKey: .text)
            case .image(let base64, let mimeType):
                try container.encode("image", forKey: .type)
                try container.encode(base64, forKey: .data)
                try container.encode(mimeType, forKey: .mimeType)
            }
        }
    }

    /// Forces the model to emit JSON conforming to a schema, rather than parsing
    /// prose and hoping. This is what makes the response safe to decode.
    struct ResponseFormat: Encodable {
        let type = "text"
        let mimeType = "application/json"
        let schema: JSONSchema

        enum CodingKeys: String, CodingKey {
            case type
            case mimeType = "mime_type"
            case schema
        }
    }

    // MARK: - Response

    struct Response: Decodable {
        let id: String?
        let status: String?
        let model: String?
        /// Concatenated text of the final model output — the documented
        /// convenience field, and the primary path Curo reads.
        let outputText: String?
        /// Fallback path, in case `output_text` is absent on some responses.
        let steps: [Step]?
        let usage: Usage?

        enum CodingKeys: String, CodingKey {
            case id, status, model, steps, usage
            case outputText = "output_text"
        }

        /// The JSON payload the schema produced, from whichever field carries it.
        var jsonText: String? {
            if let outputText, !outputText.isEmpty { return outputText }
            return steps?
                .filter { $0.type == "model_output" }
                .flatMap { $0.content ?? [] }
                .compactMap(\.text)
                .joined()
                .nilIfEmpty
        }
    }

    struct Step: Decodable {
        let type: String?
        let content: [Content]?
    }

    struct Content: Decodable {
        let type: String?
        let text: String?
    }

    struct Usage: Decodable {
        let totalTokens: Int?
        let totalInputTokens: Int?
        let totalOutputTokens: Int?

        enum CodingKeys: String, CodingKey {
            case totalTokens = "total_tokens"
            case totalInputTokens = "total_input_tokens"
            case totalOutputTokens = "total_output_tokens"
        }
    }

    /// Google's error envelope, used to turn a status code into something a
    /// person can act on.
    struct ErrorEnvelope: Decodable {
        struct Payload: Decodable {
            let code: Int?
            let message: String?
            let status: String?
        }
        let error: Payload?
    }
}

private extension String {
    var nilIfEmpty: String? { isEmpty ? nil : self }
}
