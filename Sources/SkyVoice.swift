import AppKit

enum SkyVoice {
    // The helper lives on after the panel closes. Check the current Space
    // before querying its voice buttons. This reads no titles or screen pixels.
    private static func onScreen(_ app: NSRunningApplication) -> Bool {
        guard !app.isHidden, !app.isTerminated,
            let windows = CGWindowListCopyWindowInfo(
                [.optionOnScreenOnly, .excludeDesktopElements],
                kCGNullWindowID) as? [[String: Any]]
        else { return false }
        return windows.contains {
            ($0[kCGWindowOwnerPID as String] as? Int32) == app.processIdentifier
                && ($0[kCGWindowAlpha as String] as? Double ?? 1) > 0
        }
    }
    static func hasPanel(_ names: Set<String>) -> Bool {
        names.contains("Cancel voice connection") || action(names, opening: false) != nil
    }
    static func visibleApp() -> NSRunningApplication? {
        NSRunningApplication.runningApplications(withBundleIdentifier: Controls.skyID).first(where: onScreen)
    }
    static func hasPanel(in application: NSRunningApplication?) -> Bool {
        guard let app = application else { return false }
        return hasPanel(Set(Controls(app).matches.keys))
    }
    static func panelVisible() -> Bool { hasPanel(in: visibleApp()) }
    static func action(_ names: Set<String>, opening: Bool) -> String? {
        if names.contains("Cancel voice connection") { return nil }
        for label in ["Mute microphone", "Unmute microphone", "Speak to Skydive", "Expand voice input"]
        where names.contains(label) {
            if opening && label == "Mute microphone" { return nil }
            return label
        }
        return nil
    }
    static func toggle(
        _ valid: @escaping () -> Bool, _ done: @escaping (String) -> Void, visibleOnly: Bool = false
    ) {
        func find(_ attempt: Int, opening: Bool, expanded: Bool = false) {
            guard valid() else {
                done("Cancelled")
                return
            }
            if let app = NSRunningApplication.runningApplications(withBundleIdentifier: Controls.skyID).first
            {
                if visibleOnly && !onScreen(app) {
                    done("Skydive panel closed")
                    return
                }
                let controls = Controls(app)
                let names = Set(controls.matches.keys)
                if let label = action(names, opening: opening) {
                    if label == "Expand voice input" {
                        if !expanded, let hit = controls.matches[label]?.first {
                            _ = Controls.press(hit, label: label)
                        }
                        guard attempt < 26 else {
                            done("Open the Skydive voice panel")
                            return
                        }
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.26) {
                            find(attempt + 1, opening: opening, expanded: true)
                        }
                        return
                    }
                    guard let hit = controls.unique(label) else {
                        done("Check the Skydive mic button")
                        return
                    }
                    let sent = Controls.press(hit, label: label)
                    done(sent ? "Skydive · \(label)" : "Check Skydive microphone")
                    return
                }
                if names.contains("Cancel voice connection") || names.contains("Mute microphone") {
                    done("Skydive voice is starting")
                    return
                }
                if expanded && attempt >= 26 {
                    done("Check the Skydive panel")
                    return
                }
                if expanded || (!opening && attempt < 4) {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) {
                        find(attempt + 1, opening: opening, expanded: expanded)
                    }
                    return
                }
            }
            if !opening {
                guard !visibleOnly else {
                    done("Skydive panel closed")
                    return
                }
                guard let target = NSWorkspace.shared.urlForApplication(withBundleIdentifier: Codex.id),
                    let url = URL(string: "codex://skydive")
                else {
                    done("Skydive unavailable")
                    return
                }
                let options = NSWorkspace.OpenConfiguration()
                options.activates = false
                NSWorkspace.shared.open([url], withApplicationAt: target, configuration: options) {
                    _, error in
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
                        if error != nil { done("Couldn’t open Skydive") } else { find(0, opening: true) }
                    }
                }
                return
            }
            guard attempt < 30 else {
                done("Skydive microphone not available")
                return
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { find(attempt + 1, opening: true) }
        }
        find(0, opening: false)
    }
}
