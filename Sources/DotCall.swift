import AppKit

enum DotCall {
    static let id = "com.openai.sky.app"
    // Match the companion's own identity inside the same panel, never a contact,
    // transcript link, or a generic Call button in the main ChatGPT window.
    static func callLabel(_ labels: Set<String>) -> String? {
        let candidates = labels.filter { label in
            guard label.hasPrefix("Call "), label.count > 5 else { return false }
            return labels.contains("Open \(label.dropFirst(5)) in Codex")
                || labels.contains("Open \(label.dropFirst(5)) in ChatGPT")
        }
        return candidates.count == 1 ? candidates.first : nil
    }
    static func buttonLabel(_ labels: Set<String>, ending: Bool) -> String? {
        if ending {
            guard labels.contains("End call"),
                !labels.isDisjoint(with: ["Mute microphone", "Unmute microphone"]),
                labels.contains(where: {
                    $0.hasPrefix("Open ") && ($0.hasSuffix(" in ChatGPT") || $0.hasSuffix(" in Codex"))
                })
            else { return nil }
            return "End call"
        }
        guard !labels.contains("End call") else { return nil }
        return callLabel(labels)
    }
    private static func target(_ root: AXUIElement, ending: Bool) -> (AXUIElement, String)? {
        var results = [(AXUIElement, String)]()
        for window in (root.value("AXWindows") as? [AXUIElement]) ?? [] {
            var stack = [window]
            var controls = [AXUIElement]()
            var seen = 0
            while let el = stack.popLast() {
                seen += 1
                if seen > 450 { break }
                switch el.role {
                case "AXButton": controls.append(el)
                case "AXWebArea", "AXLink", "AXTextArea", "AXStaticText", "AXTextField", "AXTable", "AXList",
                    "AXScrollArea":
                    break
                default: stack.append(contentsOf: el.children)
                }
            }
            let labels = Set(controls.flatMap(\.labels))
            guard let key = buttonLabel(labels, ending: ending), !labels.contains("Hang up") else { continue }
            for control in controls where control.labels.contains(key) { results.append((control, key)) }
        }
        return results.count == 1 ? results.first : nil
    }
    static func toggle(_ valid: @escaping () -> Bool, _ done: @escaping (String) -> Void) {
        guard let app = NSRunningApplication.runningApplications(withBundleIdentifier: id).first else {
            done("Enable Dot in the ChatGPT menu bar")
            return
        }
        let root = AXUIElementCreateApplication(app.processIdentifier)
        AXUIElementSetMessagingTimeout(root, 0.45)
        guard let bar = root.value("AXExtrasMenuBar"), CFGetTypeID(bar) == AXUIElementGetTypeID() else {
            done("Dot menu unavailable")
            return
        }
        let items = (bar as! AXUIElement).children.filter {
            $0.role == "AXMenuBarItem" && !$0.labels.allSatisfy { $0 != "Dot" && $0 != "Dot, voice call" }
        }
        guard items.count == 1 else {
            done("Can’t identify Dot menu")
            return
        }
        let ending = items[0].labels.contains("Dot, voice call")
        let expected = ending ? "Dot, voice call" : "Dot"
        func inspect(_ count: Int) {
            guard valid(), !app.isTerminated else {
                done("Dot cancelled")
                return
            }
            guard items[0].labels.contains(expected) else {
                done("Dot call state changed")
                return
            }
            if let (hit, label) = target(root, ending: ending) {
                guard hit.value("AXEnabled") as? Bool != false else {
                    done("Dot isn’t ready to call")
                    return
                }
                // A timeout can also mean the call has already opened. Never retry the call.
                let ok = Controls.press(hit, label: label)
                done(
                    ok
                        ? (ending ? "Pressed End call in Dot" : "Pressed Call in menu bar Dot")
                        : "Check Dot for call status")
                return
            }
            if count == 0 {
                // Some versions return cannotComplete while the popover opens.
                _ = items[0].press()
            }
            if count >= 12 {
                done(ending ? "Check Dot · call may still be active" : "Check Dot · no call placed")
                return
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.18) { inspect(count + 1) }
        }
        inspect(0)
    }
}
