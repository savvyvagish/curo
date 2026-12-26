import Foundation

/// Codable mirrors of the OpenAI **Responses API** wire format.
///
/// Confined to the OpenAI adapter, so no OpenAI field name reaches shared Curo
/// code. If OpenAI changes the shape, this file changes and `ScreenAnalysis`
/// does not.
///
/// Endpoint: `POST https://api.openai.com/v1/responses`
/// Auth:     `Authorization: Bearer <key>`
enum OpenAIWire {

    // MARK: - Request

    struct Request: Encodable {
        let model: String
        /// Disable retrievable response storage; not a zero-retention guarantee.
        let store = false
        /// The Responses API's name for the system prompt.
        let instructions: String
        let input: [Message]
        /// Structured outputs live under `text.format` here, not the
        /// `response_format` used by Chat Completions.
        let text: TextConfig
        /// How much the model deliberates before answering. Omitting the field
        /// is not neutral — OpenAI applies `medium` server-side — so Curo always
        /// sends it rather than inheriting a default it did not choose.
        let reasoning: ReasoningConfig

        /// Routes requests sharing a cacheable prefix to the same cache.
        ///
        /// Every Curo request begins with the same ~6,200-token system
        /// instruction, so that prefix is cacheable in principle. In practice
        /// it was only being cached about 40% of the time; supplying a stable
        /// key raised that to about 67% in a 12-request comparison.
        ///
        /// Carries no user data — a fixed string, deliberately, so nothing
        /// about the goal or the screen can leak into a routing hint.
        let promptCacheKey: String

        enum CodingKeys: String, CodingKey {
            case model, store, instructions, input, text, reasoning
            case promptCacheKey = "prompt_cache_key"
        }

        struct ReasoningConfig: Encodable {
            let effort: String
        }
    }

    struct Message: Encodable {
        let role: String
        let content: [ContentItem]
    }

    enum ContentItem: Encodable {
        case text(String)
        /// Images are supplied as a data URI, with a detail level controlling
        /// how much resolution the model actually receives.
        case image(dataURI: String, detail: String)

        enum CodingKeys: String, CodingKey {
            case type, text, image_url, detail
        }

        func encode(to encoder: any Encoder) throws {
            var container = encoder.container(keyedBy: CodingKeys.self)
            switch self {
            case .text(let value):
                try container.encode("input_text", forKey: .type)
                try container.encode(value, forKey: .text)
            case .image(let dataURI, let detail):
                try container.encode("input_image", forKey: .type)
                try container.encode(dataURI, forKey: .image_url)
                try container.encode(detail, forKey: .detail)
            }
        }
    }

    struct TextConfig: Encodable {
        let format: Format

        struct Format: Encodable {
            let type = "json_schema"
            let name: String
            let schema: JSONSchema
            /// Strict mode: the model is constrained to the schema rather than
            /// merely asked to follow it.
            let strict = true

            enum CodingKeys: String, CodingKey { case type, name, schema, strict }
        }
    }

    // MARK: - Response

    struct Response: Decodable {
        let id: String?
        let model: String?
        let status: String?
        let output: [OutputItem]?
        let usage: Usage?
        /// Present on some responses as a convenience aggregate.
        let outputText: String?

        enum CodingKeys: String, CodingKey {
            case id, model, status, output, usage
            case outputText = "output_text"
        }

        /// The structured JSON the schema produced, from whichever field carries it.
        var jsonText: String? {
            if let outputText, !outputText.isEmpty { return outputText }
            let joined = (output ?? [])
                .flatMap { $0.content ?? [] }
                .filter { $0.type == "output_text" }
                .compactMap(\.text)
                .joined()
            return joined.isEmpty ? nil : joined
        }
    }

    struct OutputItem: Decodable {
        let type: String?
        let content: [Content]?
    }

    struct Content: Decodable {
        let type: String?
        let text: String?
    }

    struct Usage: Decodable {
        let inputTokens: Int?
        let outputTokens: Int?
        let totalTokens: Int?
        /// Reasoning tokens are billed and generated as part of `outputTokens`,
        /// but only this breakdown reveals them. They are the whole point of
        /// measuring effort: they generate serially, so they cost wall-clock in
        /// a way input tokens do not.
        let outputTokensDetails: OutputTokensDetails?

        /// How much of the input was served from OpenAI's prompt cache. Without
        /// this, "caching is working" is an assumption rather than a reading.
        let inputTokensDetails: InputTokensDetails?

        struct InputTokensDetails: Decodable {
            let cachedTokens: Int?

            enum CodingKeys: String, CodingKey {
                case cachedTokens = "cached_tokens"
            }
        }

        struct OutputTokensDetails: Decodable {
            let reasoningTokens: Int?

            enum CodingKeys: String, CodingKey {
                case reasoningTokens = "reasoning_tokens"
            }
        }

        enum CodingKeys: String, CodingKey {
            case inputTokens = "input_tokens"
            case outputTokens = "output_tokens"
            case totalTokens = "total_tokens"
            case outputTokensDetails = "output_tokens_details"
            case inputTokensDetails = "input_tokens_details"
        }
    }

    struct ErrorEnvelope: Decodable {
        struct Payload: Decodable {
            let message: String?
            let type: String?
            let code: String?
        }
        let error: Payload?
    }

    /// The JSON body the strict schema produces.
    ///
    /// Every field is present because strict mode requires it; optionality is
    /// carried by `null`, which decodes straight into Swift optionals.
    struct SchemaPayload: Decodable {
        let taskState: String
        /// Raw, so an unfamiliar value costs the observation rather than the
        /// whole response.
        let previousOutcome: String?
        let screenSummary: String
        let goalInterpretation: String
        let nextStep: Step?
        let confidence: Double
        let message: String?

        struct Step: Decodable {
            let instruction: String
            /// Left as a raw string on purpose. Decoding straight into
            /// `Interaction` would make an unrecognised value throw and lose the
            /// whole response; the adapter resolves it instead, so a bad value
            /// costs a fallback rather than the step.
            let interaction: String?
            let target: Target?
            /// Populated only for a drag. Same shape as `target`, because both
            /// anchors share one coordinate contract.
            let endTarget: Target?
            let expectedEffect: String?

            enum CodingKeys: String, CodingKey {
                case instruction, interaction, target
                case endTarget = "end_target"
                case expectedEffect = "expected_effect"
            }
        }

        struct Target: Decodable {
            let label: String
            let semanticDescription: String
            let x: Double
            let y: Double
            let width: Double
            let height: Double

            enum CodingKeys: String, CodingKey {
                case label, x, y, width, height
                case semanticDescription = "semantic_description"
            }
        }

        enum CodingKeys: String, CodingKey {
            case confidence, message
            case taskState = "task_state"
            case previousOutcome = "previous_outcome"
            case screenSummary = "screen_summary"
            case goalInterpretation = "goal_interpretation"
            case nextStep = "next_step"
        }
    }
}
