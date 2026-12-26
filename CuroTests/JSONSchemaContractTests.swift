import Foundation
import Testing

@testable import Curo

@Suite("JSON schema serialization contract")
struct JSONSchemaContractTests {
    @Test("Nullable enum emits JSON null, preserving every string verbatim")
    func nullableEnum() throws {
        let schema = JSONSchema.stringEnum(values: ["as_expected", "unexpected"], nullable: true)
        let data = try JSONEncoder().encode(schema)
        let json = try #require(JSONSerialization.jsonObject(with: data) as? NSDictionary)
        let expected = try #require(JSONSerialization.jsonObject(with: Data(
            #"{"type":["string","null"],"enum":["as_expected","unexpected",null]}"#.utf8)) as? NSDictionary)
        #expect(json == expected)
    }

    @Test("Nonnullable enum retains names, casing and omitted metadata")
    func nonnullableEnum() throws {
        let data = try JSONEncoder().encode(JSONSchema.stringEnum(values: ["Mixed_Case", "null"]))
        let json = try #require(JSONSerialization.jsonObject(with: data) as? NSDictionary)
        let expected = try #require(JSONSerialization.jsonObject(with: Data(
            #"{"type":"string","enum":["Mixed_Case","null"]}"#.utf8)) as? NSDictionary)
        #expect(json == expected)
    }

    @Test("Both providers retain all nonnullable task states; Gemini fields remain optional")
    func providerContracts() throws {
        for schema in [OpenAIScreenAnalysisSchema.schema, ScreenAnalysisSchema.schema] {
            let json = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(schema)) as? [String: Any])
            let properties = try #require(json["properties"] as? [String: Any])
            let state = try #require(properties["task_state"] as? [String: Any])
            #expect(state["type"] as? String == "string")
            #expect(state["enum"] as? [String] == ["needs_action", "completed", "blocked", "uncertain"])
        }
        let gemini = try #require(JSONSerialization.jsonObject(
            with: JSONEncoder().encode(ScreenAnalysisSchema.schema)) as? [String: Any])
        #expect(gemini["required"] as? [String] == ["task_state", "screen_summary", "goal_interpretation", "confidence"])
        #expect(gemini["additionalProperties"] == nil)
        let properties = try #require(gemini["properties"] as? [String: Any])
        #expect(properties["previous_outcome"] == nil)
        #expect((properties["next_step"] as? [String: Any])?["type"] as? String == "object")
    }
}
