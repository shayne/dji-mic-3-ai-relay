import AppKit
import ApplicationServices
import Carbon.HIToolbox

enum Rules {
    static func meet(_ url: URL?) -> Bool {
        url?.scheme?.lowercased() == "https" && url?.host?.lowercased() == "meet.google.com"
    }
    static func meetTab(_ title: String) -> Bool {
        let s = title.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return s.hasPrefix("meet - ") || s.hasPrefix("meet – ") || s.hasPrefix("google meet - ")
            || s.hasSuffix(" - google meet") || s.hasSuffix(" - meet") || s.hasPrefix("meet.google.com/")
    }
    static func callTab(_ title: String) -> Bool {
        // An exact, standard meeting code lets us safely select a background tab.
        meetTab(title)
            && title.lowercased().range(of: #"\b[a-z]{3}-[a-z]{4}-[a-z]{3}\b"#, options: .regularExpression)
                != nil
    }
    static func mic(_ label: String) -> Bool {
        let s = label.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
        return [
            "turn on microphone", "turn off microphone", "turn on your microphone",
            "turn off your microphone",
            "mute microphone", "unmute microphone", "mute your microphone", "unmute your microphone",
        ].contains {
            s == $0 || s.hasPrefix($0 + " (") || s.hasPrefix($0 + " [") || s.hasPrefix($0 + ",")
                || s.hasPrefix($0 + "\n")
        }
    }
    static func leave(_ label: String) -> Bool {
        let s = label.lowercased()
        return s == "leave call" || s == "leave the call" || s.hasPrefix("leave call (")
            || s == "leave meeting"
    }
}

extension AXUIElement {
    func value(_ name: String) -> CFTypeRef? {
        var out: CFTypeRef?
        guard AXUIElementCopyAttributeValue(self, name as CFString, &out) == .success else { return nil }
        return out
    }
    func string(_ name: String) -> String { value(name) as? String ?? "" }
    var role: String { string("AXRole") }
    var children: [AXUIElement] { value("AXChildren") as? [AXUIElement] ?? [] }
    var labels: [String] { ["AXTitle", "AXDescription", "AXHelp"].map(string).filter { !$0.isEmpty } }
    var webURL: URL? {
        if let url = value("AXURL") as? URL { return url }
        return URL(string: string("AXURL"))
    }
    func searchButtons() -> [AXUIElement]? {
        let params: [String: Any] = [
            "AXSearchKey": "AXButtonSearchKey", "AXResultsLimit": 300, "AXDirection": "AXDirectionNext",
        ]
        var out: CFTypeRef?
        guard
            AXUIElementCopyParameterizedAttributeValue(
                self, "AXUIElementsForSearchPredicate" as CFString,
                params as CFDictionary, &out) == .success
        else { return nil }
        return out as? [AXUIElement]
    }
    func press() -> Bool { AXUIElementPerformAction(self, "AXPress" as CFString) == .success }
}

enum Route {
    case codex
    case hiddenTab
    case blocked(String)
    case call(AXUIElement, AXUIElement, AXUIElement)
}

struct Meet {
    // A cheap invalidation check for changes while waiting for a second tap.
    // Only hashes live for this gesture. No browser titles are saved.
    typealias Windows = [pid_t: [Int]]
    static func windows(_ apps: [NSRunningApplication]) -> Windows? {
        var state = Windows()
        for app in apps where !app.isTerminated {
            let root = AXUIElementCreateApplication(app.processIdentifier)
            AXUIElementSetMessagingTimeout(root, 0.35)
            guard let windows = root.value("AXWindows") as? [AXUIElement] else { return nil }
            state[app.processIdentifier] = windows.map { window in
                var hash = Hasher()
                hash.combine(CFHash(window))
                hash.combine(window.string("AXTitle"))
                return hash.finalize()
            }
        }
        return state
    }

    static func apps() -> [NSRunningApplication] {
        NSWorkspace.shared.runningApplications.filter {
            let id = $0.bundleIdentifier ?? ""
            return id == "com.google.Chrome" || id == "com.apple.Safari"
                || id.hasPrefix("com.google.Chrome.app.")
        }
    }
    // Only walk the browser's frame and tab strip. Never descend into unrelated sites.
    private static func pages(_ window: AXUIElement, until deadline: TimeInterval) -> (
        pages: [AXUIElement], hidden: [AXUIElement], timedOut: Bool
    ) {
        var queue = [window]
        var seen = 0
        var pages = [AXUIElement]()
        var hidden = [AXUIElement]()
        while let element = queue.popLast() {
            seen += 1
            if seen > 1800 || ProcessInfo.processInfo.systemUptime > deadline { return (pages, hidden, true) }
            let role = element.role
            if role == "AXWebArea" {
                if Rules.meet(element.webURL) { pages.append(element) }
                continue
            }
            if role == "AXRadioButton" || role == "AXTab" {
                if element.labels.contains(where: Rules.meetTab) {
                    let selected =
                        (element.value("AXSelected") as? Bool) ?? (element.value("AXValue") as? Bool) ?? false
                    if !selected { hidden.append(element) }
                }
                continue
            }
            if [
                "AXButton", "AXStaticText", "AXTextField", "AXTextArea", "AXImage", "AXMenuBar", "AXMenu",
                "AXToolbar", "AXTable", "AXOutline",
            ].contains(role) {
                continue
            }
            queue.append(contentsOf: element.children)
        }
        return (pages, hidden, false)
    }
    private static func controls(_ page: AXUIElement, until deadline: TimeInterval) -> (
        mic: [AXUIElement], leave: [AXUIElement]
    ) {
        var buttons = page.searchButtons() ?? []
        if buttons.isEmpty {
            var queue = page.children
            var seen = 0
            while let el = queue.popLast() {
                seen += 1
                if seen > 1800 || ProcessInfo.processInfo.systemUptime > deadline { return ([], []) }
                switch el.role {
                case "AXButton", "AXCheckBox", "AXToggleButton": buttons.append(el)
                case "AXWebArea", "AXStaticText", "AXImage", "AXTextField", "AXTextArea": break
                default: queue.append(contentsOf: el.children)
                }
            }
        }
        var mic = [AXUIElement]()
        var leave = [AXUIElement]()
        for button in buttons {
            if ProcessInfo.processInfo.systemUptime > deadline { return ([], []) }
            let labels = button.labels
            if labels.contains(where: Rules.leave) { leave.append(button) }
            if labels.contains(where: Rules.mic) { mic.append(button) }
        }
        return (mic, leave)
    }
    static func route(_ apps: [NSRunningApplication], selectHidden: Bool = false) -> Route {
        let deadline = ProcessInfo.processInfo.systemUptime + 2.5
        var calls = [Route]()
        var hidden = [AXUIElement]()
        var unclear = false
        for app in apps where !app.isTerminated {
            let root = AXUIElementCreateApplication(app.processIdentifier)
            AXUIElementSetMessagingTimeout(root, 0.35)
            if app.bundleIdentifier?.hasPrefix("com.google.Chrome") == true
                && (root.value("AXEnhancedUserInterface") as? Bool) != true
            {
                AXUIElementSetAttributeValue(root, "AXEnhancedUserInterface" as CFString, kCFBooleanTrue)
            }
            guard let windows = root.value("AXWindows") as? [AXUIElement] else {
                if app.activationPolicy == .regular && !app.isTerminated { unclear = true }
                continue
            }
            for window in windows {
                let result = pages(window, until: deadline)
                if result.timedOut { return .blocked("Browser busy · try again") }
                hidden.append(contentsOf: result.hidden)
                if result.pages.isEmpty && Rules.meetTab(window.string("AXTitle")) { unclear = true }
                for page in result.pages {
                    let pair = controls(page, until: deadline)
                    if pair.leave.count == 1 && pair.mic.count == 1 {
                        calls.append(.call(page, pair.mic[0], pair.leave[0]))
                    } else if !pair.leave.isEmpty || (page.webURL?.path.count ?? 0) > 2 {
                        unclear = true
                    }
                }
            }
        }
        if calls.count > 1 { return .blocked("Multiple Meet calls · choose one") }
        if let unique = calls.first { return unique }
        if !hidden.isEmpty {
            if !selectHidden { return .hiddenTab }
            if !Task.isCancelled, !unclear, hidden.count == 1, let tab = hidden.first,
                tab.labels.contains(where: Rules.callTab), tab.press()
            {
                // Only the tab strip was trusted for navigation. Revalidate the actual
                // page origin, presence of a call, and its microphone before acting.
                Thread.sleep(forTimeInterval: 0.28)
                if case .call(let page, let mic, let leave) = route(apps) { return .call(page, mic, leave) }
            }
            return .blocked("Select the Meet tab and try again")
        }
        if unclear { return .blocked("Couldn’t verify a call · check Meet") }
        return .codex
    }
    static func toggle(_ page: AXUIElement, _ mic: AXUIElement, _ leave: AXUIElement) -> String {
        guard Rules.meet(page.webURL), leave.labels.contains(where: Rules.leave),
            mic.labels.contains(where: Rules.mic), mic.value("AXEnabled") as? Bool != false, mic.press()
        else {
            return "Couldn’t press Meet microphone"
        }
        return "Pressed Meet microphone"
    }
}
