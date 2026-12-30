import AppKit
import ApplicationServices

// Read only allow-listed button names. Never walk embedded browser documents or
// use coordinates to press a control in a moving window.
struct Controls {
    static let skyID = "com.openai.sky.dive"
    static let known: Set<String> = [
        "Open Skydive", "Hide Skydive", "Stop Skydive",
        "Expand voice input", "Speak to Skydive", "Unmute microphone", "Mute microphone",
        "Cancel voice connection", "Stop and hide composer", "Stop Skydive and Hide Composer",
        "Start voice chat", "Start Voice Chat", "Dictate", "Your dot", "Open your dot", "Call",
    ]
    private(set) var matches = [String: [AXUIElement]]()
    private(set) var complete = true
    private(set) var documents = 0
    func unique(_ key: String) -> AXUIElement? {
        guard complete, let hits = matches[key], hits.count == 1,
            hits[0].value("AXEnabled") as? Bool != false
        else { return nil }
        return hits[0]
    }
    static func press(_ element: AXUIElement, label: String) -> Bool {
        element.role == "AXButton" && element.labels.contains(label)
            && element.value("AXEnabled") as? Bool != false && element.press()
    }
    mutating func add(_ button: AXUIElement) {
        for name in Set(button.labels).intersection(Self.known) { matches[name, default: []].append(button) }
    }
    init(_ app: NSRunningApplication) {
        let root = AXUIElementCreateApplication(app.processIdentifier)
        AXUIElementSetMessagingTimeout(root, 0.35)
        let native = app.bundleIdentifier == Self.skyID
        if native {
            if root.value("AXEnhancedUserInterface") as? Bool != true {
                AXUIElementSetAttributeValue(root, "AXEnhancedUserInterface" as CFString, kCFBooleanTrue)
            }
        } else {
            for k in ["AXEnhancedUserInterface", "AXManualAccessibility"] {
                let before = (root.value(k) as? Bool) == true
                if !before { AXUIElementSetAttributeValue(root, k as CFString, kCFBooleanTrue) }
            }
        }
        var pending = [(AXUIElement, Bool)]()
        if native {
            pending = ((root.value("AXWindows") as? [AXUIElement]) ?? []).map { ($0, false) }
        } else if let win = root.value("AXFocusedWindow") ?? root.value("AXMainWindow"),
            CFGetTypeID(win) == AXUIElementGetTypeID()
        {
            pending = [(win as! AXUIElement, false)]
        } else {
            complete = false
            return
        }
        let deadline = ProcessInfo.processInfo.systemUptime + 2
        var visited = 0
        while let (node, inDoc) = pending.popLast() {
            visited += 1
            if visited > 16000 || ProcessInfo.processInfo.systemUptime > deadline {
                complete = false
                break
            }
            let role = node.role
            if role == "AXWebArea" {
                if native || inDoc { continue }
                documents += 1
            }
            if role == "AXButton" {
                if native || inDoc { add(node) }
                continue
            }
            if [
                "AXStaticText", "AXImage", "AXTextField", "AXTextArea", "AXMenu", "AXMenuBar", "AXLink",
                "AXCode", "AXListMarker",
            ].contains(role) {
                continue
            }
            let childDoc = inDoc || role == "AXWebArea"
            pending.append(contentsOf: node.children.reversed().map { ($0, childDoc) })
        }
    }
}
