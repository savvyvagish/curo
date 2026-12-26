import Foundation

/// A minimal encodable JSON Schema, shared by both provider adapters.
///
/// Hand-rolled rather than pulled from a dependency: the schemas are two fixed
/// documents, and a library would be more code than the thing it replaces.
///
/// Two knobs exist purely for OpenAI's strict structured-output mode, which is
/// stricter than Gemini's:
///
/// - `additionalProperties` — OpenAI **requires** `false` on every object.
/// - `nullable` — OpenAI requires *every* property to appear in `required`, so
///   an optional field is expressed as a nullable union (`["object", "null"]`)
///   rather than by omission.
///
/// Both default to off, so Gemini's schema serialises exactly as it did before
/// OpenAI existed.
indirect enum JSONSchema: Encodable {
    case string(description: String? = nil, nullable: Bool = false)
    case number(description: String? = nil, minimum: Double? = nil, maximum: Double? = nil)
    case integer(description: String? = nil)
    case stringEnum(values: [String], description: String? = nil, nullable: Bool = false)
    case array(items: JSONSchema, description: String? = nil, minItems: Int? = nil, maxItems: Int? = nil)
    case object(
        properties: [String: JSONSchema],
        required: [String],
        description: String? = nil,
        additionalProperties: Bool? = nil,
        nullable: Bool = false
    )

    enum CodingKeys: String, CodingKey {
        case type, description, properties, required, items, `enum`
        case minimum, maximum, minItems, maxItems, additionalProperties
    }

    /// Emits either `"type": "x"` or `"type": ["x", "null"]`.
    private func encodeType(
        _ name: String,
        nullable: Bool,
        into container: inout KeyedEncodingContainer<CodingKeys>
    ) throws {
        if nullable {
            try container.encode([name, "null"], forKey: .type)
        } else {
            try container.encode(name, forKey: .type)
        }
    }

    func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)

        switch self {
        case .string(let description, let nullable):
            try encodeType("string", nullable: nullable, into: &container)
            try container.encodeIfPresent(description, forKey: .description)

        case .number(let description, let minimum, let maximum):
            try encodeType("number", nullable: false, into: &container)
            try container.encodeIfPresent(description, forKey: .description)
            try container.encodeIfPresent(minimum, forKey: .minimum)
            try container.encodeIfPresent(maximum, forKey: .maximum)

        case .integer(let description):
            try encodeType("integer", nullable: false, into: &container)
            try container.encodeIfPresent(description, forKey: .description)

        case .stringEnum(let values, let description, let nullable):
            try encodeType("string", nullable: nullable, into: &container)
            // The enum constraint must admit JSON null as well as the strings;
            // the literal string "null" is a different value.
            var allowedValues = container.nestedUnkeyedContainer(forKey: .enum)
            for value in values { try allowedValues.encode(value) }
            if nullable { try allowedValues.encodeNil() }
            try container.encodeIfPresent(description, forKey: .description)

        case .array(let items, let description, let minItems, let maxItems):
            try encodeType("array", nullable: false, into: &container)
            try container.encode(items, forKey: .items)
            try container.encodeIfPresent(description, forKey: .description)
            try container.encodeIfPresent(minItems, forKey: .minItems)
            try container.encodeIfPresent(maxItems, forKey: .maxItems)

        case .object(let properties, let required, let description, let additionalProperties, let nullable):
            try encodeType("object", nullable: nullable, into: &container)
            try container.encode(properties, forKey: .properties)
            try container.encode(required, forKey: .required)
            try container.encodeIfPresent(description, forKey: .description)
            try container.encodeIfPresent(additionalProperties, forKey: .additionalProperties)
        }
    }
}
