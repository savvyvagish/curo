import AppKit
import Testing
@testable import Curo

@Suite("Conditional guidance cache")
struct GuidancePlanCacheTests {
    let display = DisplayInfo(id: 1, name: "Fixture", bounds: CGRect(x: 0, y: 0, width: 1000, height: 800), scaleFactor: 2)
    func state(name: String = "Next", enabled: Bool = true, duplicates: Bool = false,
               busy: Bool = false, truncated: Bool = false, pid: Int32 = 10,
               window: String = "Portal", url: String? = "https://example.test/") -> ComputerState {
        let element = ComputerState.Element(id: "fresh-id", parentID: nil, role: "AXButton", name: name,
            frame: CGRect(x: 20, y: 30, width: 50, height: 30), enabled: enabled, focused: false, selected: false, actions: [])
        return ComputerState(application: "Fixture", processID: pid, windowTitle: window, url: url,
            elements: duplicates ? [element, element] : [element], accessibilityAvailable: true, truncated: truncated, busy: busy)
    }
    func plan(confidence: Double = 1) throws -> SemanticPlan {
        let json = """
        {"state":"needs_action","summary":"Fixture","instruction":"Open menu","interaction":"click","targetID":"old-id","endTargetID":null,
        "expectedEffect":"Next appears","expectedRole":"AXButton","expectedName":"Next","previousOutcome":null,"confidence":\(confidence),
        "continuations":[{"role":"AXButton","name":"Next","windowTitle":"Portal","url":"https://example.test/","instruction":"Continue",
        "interaction":"click","expectedRole":"AXButton","expectedName":"Done","expectedEffect":"Done appears"}]}
        """
        return try JSONDecoder().decode(SemanticPlan.self, from: Data(json.utf8))
    }
    func cache() throws -> GuidancePlanCache {
        var cache = GuidancePlanCache()
        cache.install(try plan(), goal: "Goal", state: state(), now: 0)
        return cache
    }
    @Test("Resolves exact fresh geometry once, without an API or old ID")
    func resolves() throws {
        var cache = try cache()
        let (_, analysis) = try #require(cache.resolve(goal: "Goal", state: state(), display: display, now: 1))
        #expect(analysis.nextStep?.instruction == "Continue")
        #expect(analysis.nextStep?.target?.normalizedBounds.minX == 0.02)
        #expect(analysis.previousOutcome == .asExpected)
        cache.consume()
        #expect(cache.resolve(goal: "Goal", state: state(), display: display, now: 1) == nil)
    }
    @Test("Missing, disabled, duplicate, busy, partial, switched and navigated UI require AI", arguments: 0..<8)
    func invalidState(kind: Int) throws {
        let invalid = [state(name: "Missing"), state(enabled: false), state(duplicates: true), state(busy: true),
            state(truncated: true), state(pid: 11), state(window: "Other"), state(url: "https://other.test/")][kind]
        #expect(try cache().resolve(goal: "Goal", state: invalid, display: display, now: 1) == nil)
    }
    @Test("Expired, reset, different goal, or low confidence plans cannot advance")
    func invalidLifetime() throws {
        var cache = try cache()
        #expect(cache.resolve(goal: "Other", state: state(), display: display, now: 1) == nil)
        #expect(cache.resolve(goal: "Goal", state: state(), display: display, now: 121) == nil)
        cache.clear()
        #expect(cache.resolve(goal: "Goal", state: state(), display: display, now: 1) == nil)
        cache.install(try plan(confidence: 0.6), goal: "Goal", state: state(), now: 0)
        #expect(cache.steps.isEmpty)
        cache.install(try plan(), goal: "Goal", state: state(truncated: true), now: 0)
        #expect(cache.steps.isEmpty)
    }
    @Test("Semantic payload keeps verification facts while omitting pixel geometry and action names")
    func compactPayload() throws {
        let object = try #require(JSONSerialization.jsonObject(with: Data(state().promptData().utf8)) as? [String: Any])
        let elements = try #require(object["elements"] as? [[String: Any]])
        let element = try #require(elements.first)
        #expect(element["id"] as? String == "fresh-id")
        #expect(element["enabled"] as? Bool == true)
        #expect(element["frame"] == nil && element["actions"] == nil)
    }
}
