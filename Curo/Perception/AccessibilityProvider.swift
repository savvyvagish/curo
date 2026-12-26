import AppKit
import ApplicationServices

protocol AccessibilityReading: AnyObject {
    var onChange: ((String) -> Void)? { get set }
    func read(display: DisplayInfo) -> ComputerState
    func stop()
}

/// Read-only Accessibility. Missing trust and incomplete trees are distinct
/// from an empty UI; neither is evidence that the user's goal is complete.
final class AccessibilityProvider: AccessibilityReading {
    private var observer: AXObserver?
    private var observedPID: pid_t?
    private var registrations: [(AXUIElement, CFString)] = []
    private var watchedNodes: [AXUIElement] = []
    private var batchNode: AXUIElement?
    private var batchValues: [String: CFTypeRef] = [:]
    private var lastExternalApplication: NSRunningApplication? = {
        let front = NSWorkspace.shared.frontmostApplication
        return front?.processIdentifier == ProcessInfo.processInfo.processIdentifier ? nil : front
    }()
    var onChange: ((String) -> Void)?

    static var isAuthorized: Bool { AXIsProcessTrusted() }

    static func openSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
    }

    func read(display: DisplayInfo) -> ComputerState {
        defer { batchNode = nil; batchValues.removeAll(keepingCapacity: true) }
        let front = NSWorkspace.shared.frontmostApplication
        if let front, front.processIdentifier != ProcessInfo.processInfo.processIdentifier {
            lastExternalApplication = front
        }
        // Opening Curo's command panel must not replace the user's target app.
        let app = front?.processIdentifier == ProcessInfo.processInfo.processIdentifier
            ? lastExternalApplication : front
        let pid = app?.processIdentifier ?? 0
        let available = Self.isAuthorized && pid > 0 && pid != ProcessInfo.processInfo.processIdentifier
        guard available else {
            stop()
            return ComputerState(application: app?.localizedName ?? "Unknown", processID: pid,
                windowTitle: "", url: nil, elements: [], accessibilityAvailable: false,
                truncated: false, busy: false)
        }
        let root = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(root, 0.05)
        let window = element(root, kAXFocusedWindowAttribute) ?? element(root, kAXMainWindowAttribute)
        let focused = element(root, kAXFocusedUIElementAttribute)
        watch(root: root, window: window, focused: focused, pid: pid)
        let deadline = ProcessInfo.processInfo.systemUptime + 0.20
        var queue: [(AXUIElement, String, String?, Int)] = [(window ?? root, "0", nil, 0)]
        var elements: [ComputerState.Element] = []
        var index = 0
        var url: String?
        var busy = false
        var incomplete = window == nil
        let windowFrame = window.map(frame) ?? display.bounds
        while index < queue.count && index < 160 && ProcessInfo.processInfo.systemUptime < deadline {
            let (node, id, parent, depth) = queue[index]
            index += 1
            batchNode = nil; batchValues.removeAll(keepingCapacity: true)
            let role = string(node, kAXRoleAttribute)
            // Never read secure input, including its label or descendants.
            if string(node, kAXSubroleAttribute) == kAXSecureTextFieldSubrole as String {
                incomplete = true
                continue
            }
            readBatch(node)
            let name = String((nonempty(string(node, kAXTitleAttribute))
                ?? nonempty(string(node, kAXDescriptionAttribute))
                ?? (role == kAXStaticTextRole as String ? string(node, kAXValueAttribute) : "")).prefix(200))
            let rect = frame(node)
            if (value(node, "AXElementBusy") as? Bool) == true { busy = true }
            if url == nil, let raw = value(node, kAXURLAttribute) as? URL,
               var parts = URLComponents(url: raw, resolvingAgainstBaseURL: false),
               ["http", "https"].contains(parts.scheme ?? "") {
                parts.user = nil; parts.password = nil; parts.query = nil; parts.fragment = nil
                url = parts.string
            }
            if rect.intersects(display.bounds), windowFrame.contains(CGPoint(x: rect.midX, y: rect.midY)),
               (value(node, "AXHidden") as? Bool) != true, rect.width > 0, rect.height > 0 {
                if role == kAXProgressIndicatorRole as String { busy = true }
                var names: CFArray?
                AXUIElementCopyActionNames(node, &names)
                elements.append(.init(id: id, parentID: parent, role: role, name: name,
                    frame: rect, enabled: (value(node, kAXEnabledAttribute) as? Bool) ?? false,
                    focused: focused.map { CFEqual($0, node) } ?? false,
                    selected: (value(node, kAXSelectedAttribute) as? Bool) ?? false,
                    actions: (names as? [String] ?? []).prefix(12).map { $0 }))
            }
            if depth < 12, queue.count < 200 {
                var children: CFArray?
                // A bounded range avoids allocating an entire browser tree.
                if AXUIElementCopyAttributeValues(node, kAXChildrenAttribute as CFString,
                    0, min(40, 200 - queue.count), &children) == .success {
                    let list = children as? [AXUIElement] ?? []
                    if list.count >= min(40, 200 - queue.count) { incomplete = true }
                    for (offset, child) in list.enumerated() {
                        queue.append((child, "\(id).\(offset)", id, depth + 1))
                    }
                }
            } else { incomplete = true }
        }
        return ComputerState(application: app?.localizedName ?? "Unknown", processID: pid,
            windowTitle: String(window.map { string($0, kAXTitleAttribute) }?.prefix(200) ?? ""),
            url: url, elements: elements, accessibilityAvailable: true,
            truncated: incomplete || index < queue.count || queue.count >= 200, busy: busy)
    }

    private func watch(root: AXUIElement, window: AXUIElement?, focused: AXUIElement?, pid: pid_t) {
        let nodes = [root, window, focused].compactMap { $0 }
        if observedPID == pid, nodes.count == watchedNodes.count,
           zip(nodes, watchedNodes).allSatisfy({ CFEqual($0, $1) }) { return }
        // Re-register after each bounded refresh: focused controls/windows may
        // have changed, and notifications do not universally bubble to the app.
        stop()
        var created: AXObserver?
        let callback: AXObserverCallback = { _, element, notification, context in
            guard let context else { return }
            var name = notification as String
            // Only an edit in the focused field can be the user typing. A
            // playback slider or a counter elsewhere changes value on its own.
            if name == kAXValueChangedNotification as String {
                var focused: CFTypeRef?
                let isFocused = AXUIElementCopyAttributeValue(element, kAXFocusedAttribute as CFString, &focused) == .success
                    && (focused as? Bool) == true
                if !isFocused { name += ".unfocused" }
            }
            let reported = name
            MainActor.assumeIsolated {
                Unmanaged<AccessibilityProvider>.fromOpaque(context).takeUnretainedValue().onChange?(reported)
            }
        }
        guard AXObserverCreate(pid, callback, &created) == .success, let created else { return }
        observer = created
        observedPID = pid
        watchedNodes = nodes
        let notifications = [kAXFocusedUIElementChangedNotification, kAXFocusedWindowChangedNotification,
            kAXWindowCreatedNotification, kAXUIElementDestroyedNotification, kAXTitleChangedNotification,
            kAXValueChangedNotification, kAXSelectedChildrenChangedNotification,
            kAXMovedNotification, kAXResizedNotification, "AXLayoutChanged", "AXLoadComplete"]
        for node in nodes {
            for name in notifications {
                let key = name as CFString
                if AXObserverAddNotification(created, node, key, Unmanaged.passUnretained(self).toOpaque()) == .success {
                    registrations.append((node, key))
                }
            }
        }
        CFRunLoopAddSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(created), .commonModes)
    }

    func stop() {
        if let observer {
            for (node, name) in registrations { AXObserverRemoveNotification(observer, node, name) }
            CFRunLoopRemoveSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(observer), .commonModes)
        }
        registrations.removeAll()
        watchedNodes.removeAll()
        observer = nil
        observedPID = nil
    }

    private func value(_ node: AXUIElement, _ key: String) -> CFTypeRef? {
        if let batchNode, CFEqual(batchNode, node), let cached = batchValues[key] { return cached }
        let start = LatencyMetrics.now
        defer { LatencyMetrics.shared.record(.axIPC, since: start) }
        var result: CFTypeRef?
        guard AXUIElementCopyAttributeValue(node, key as CFString, &result) == .success else { return nil }
        return result
    }
    /// One IPC per node for common attributes. Never batch AXValue: editable
    /// values remain unread; static text alone uses the existing guarded read.
    private func readBatch(_ node: AXUIElement) {
        batchNode = nil; batchValues.removeAll(keepingCapacity: true)
        let keys = [kAXTitleAttribute, kAXDescriptionAttribute,
                    kAXPositionAttribute, kAXSizeAttribute, kAXEnabledAttribute, kAXSelectedAttribute,
                    kAXURLAttribute, "AXHidden", "AXElementBusy"]
        var values: CFArray?
        let start = LatencyMetrics.now
        defer { LatencyMetrics.shared.record(.axIPC, since: start) }
        guard AXUIElementCopyMultipleAttributeValues(node, keys as CFArray, [], &values) == .success,
              let list = values as? [AnyObject], list.count == keys.count else { return }
        batchNode = node
        for (key, value) in zip(keys, list) { batchValues[key] = value }
    }
    private func string(_ node: AXUIElement, _ key: String) -> String { value(node, key) as? String ?? "" }
    private func nonempty(_ text: String) -> String? { text.isEmpty ? nil : text }
    private func element(_ node: AXUIElement, _ key: String) -> AXUIElement? {
        guard let raw = value(node, key), CFGetTypeID(raw) == AXUIElementGetTypeID() else { return nil }
        return (raw as! AXUIElement)
    }
    private func frame(_ node: AXUIElement) -> CGRect {
        guard let p = value(node, kAXPositionAttribute), let s = value(node, kAXSizeAttribute),
              CFGetTypeID(p) == AXValueGetTypeID(), CFGetTypeID(s) == AXValueGetTypeID() else { return .zero }
        var point = CGPoint.zero
        var size = CGSize.zero
        guard AXValueGetValue(p as! AXValue, .cgPoint, &point),
              AXValueGetValue(s as! AXValue, .cgSize, &size) else { return .zero }
        return CGRect(origin: point, size: size)
    }
}
