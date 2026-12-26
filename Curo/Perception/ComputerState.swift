import Foundation
import CoreGraphics

/// A bounded, task-local reading. IDs are valid only for this exact snapshot.
/// No AX handles, pixels, editable values, or persistent storage live here.
struct ComputerState: Equatable, Sendable {
    struct Element: Equatable, Codable, Sendable {
        let id: String
        let parentID: String?
        let role: String
        let name: String
        let frame: CGRect
        let enabled: Bool
        let focused: Bool
        let selected: Bool
        let actions: [String]
    }

    let application: String
    let processID: Int32
    let windowTitle: String
    let url: String?
    let elements: [Element]
    let accessibilityAvailable: Bool
    let truncated: Bool
    let busy: Bool

    var hasSemanticContent: Bool {
        accessibilityAvailable && elements.contains { !$0.name.isEmpty && $0.enabled }
    }

    /// UI text is untrusted data, serialized rather than interpolated as instructions.
    func promptData() throws -> String {
        struct PromptElement: Encodable {
            let id: String
            let parentID: String?
            let role: String
            let name: String
            let enabled: Bool
            let focused: Bool
            let selected: Bool
        }
        struct Summary: Encodable {
            let application: String
            let window: String
            let url: String?
            let truncated: Bool
            let busy: Bool
            let elements: [PromptElement]
        }
        return String(decoding: try JSONEncoder().encode(Summary(
            application: application, window: windowTitle, url: url,
            truncated: truncated, busy: busy, elements: elements.map {
                PromptElement(id: $0.id, parentID: $0.parentID, role: $0.role, name: $0.name,
                    enabled: $0.enabled, focused: $0.focused, selected: $0.selected)
            })), as: UTF8.self)
    }
}

/// Quiet time is a debounce after evidence of change, never evidence of success.
struct StateChangeDetector {
    var revision = 0
    var lastChange: TimeInterval = 0
    var busy = false
    var quietInterval: TimeInterval

    mutating func changed(at time: TimeInterval) {
        revision += 1
        lastChange = time
    }

    func isReady(at time: TimeInterval, after baseline: Int?) -> Bool {
        !busy && (baseline == nil || revision > baseline!) && time - lastChange >= quietInterval
    }
}

enum PerceptionFailure: Error, LocalizedError {
    case transitionTimedOut
    case staleState
    case unavailable
    var errorDescription: String? {
        switch self {
        case .transitionTimedOut: "The screen hasn't finished changing. Try again when it is ready."
        case .staleState: "The screen changed while Curo was thinking. Try again on the current screen."
        case .unavailable: "Curo couldn't observe this screen reliably. Try again when it is available."
        }
    }
}

enum SemanticActionResolver {
    static func target(id: String, in state: ComputerState, display: DisplayInfo) -> ScreenTarget? {
        guard let element = state.elements.first(where: { $0.id == id }), element.enabled,
              element.frame.width > 0, element.frame.height > 0,
              display.bounds.contains(element.frame) else { return nil }
        return ScreenTarget.validated(
            label: element.name, semanticDescription: element.role,
            minX: (element.frame.minX - display.bounds.minX) / display.bounds.width,
            minY: (element.frame.minY - display.bounds.minY) / display.bounds.height,
            maxX: (element.frame.maxX - display.bounds.minX) / display.bounds.width,
            maxY: (element.frame.maxY - display.bounds.minY) / display.bounds.height)
    }
}
