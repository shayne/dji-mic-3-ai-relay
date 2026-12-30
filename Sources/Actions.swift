import AppKit
import Carbon.HIToolbox

enum Action: String, CaseIterable, Identifiable {
    case voice = "ChatGPT Voice"
    case dot = "Call my Dot"
    case sky = "Skydive Voice"
    case dictate = "Dictate in current thread"
    case flow = "Wispr Flow"
    case off = "Off"
    var id: String { rawValue }
    var icon: String {
        switch self {
        case .voice: return "waveform"
        case .dot: return "phone"
        case .sky: return "sparkles"
        case .dictate: return "text.cursor"
        case .flow: return "mic"
        case .off: return "minus.circle"
        }
    }
    var hint: String {
        switch self {
        case .voice: return "Start or stop voice in ChatGPT."
        case .dot: return "Call your Dot from the menu bar. Tap again to hang up."
        case .sky: return "Toggle the microphone in Skydive."
        case .dictate: return "Toggle dictation in the current ChatGPT composer. Review before sending."
        case .flow: return "Start or stop hands-free dictation where your cursor is."
        case .off: return "Leave this gesture unassigned."
        }
    }
}

enum Flow {
    private struct File: Decodable {
        struct Session: Decodable {}
        struct Prefs: Decodable { let activeDictationSession: Session? }
        let prefs: Prefs
    }
    static func command(_ data: Data) throws -> String {
        let active = try JSONDecoder().decode(File.self, from: data).prefs.activeDictationSession != nil
        return active ? "stop-hands-free" : "start-hands-free"
    }
    static func toggle(_ done: @escaping (String) -> Void) {
        let id = "com.electron.wispr-flow"
        let config = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(
            "Library/Application Support/Wispr Flow/config.json")
        guard let target = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) else {
            done("Wispr Flow not installed")
            return
        }
        let options = NSWorkspace.OpenConfiguration()
        options.activates = false
        guard !NSRunningApplication.runningApplications(withBundleIdentifier: id).isEmpty else {
            NSWorkspace.shared.openApplication(at: target, configuration: options) { _, err in
                DispatchQueue.main.async {
                    done(err == nil ? "Flow opened · tap again when ready" : "Couldn’t open Flow")
                }
            }
            return
        }
        guard let cmd = try? command(Data(contentsOf: config)),
            let url = URL(string: "wispr-flow://" + cmd)
        else {
            done("Couldn’t check Flow · try again")
            return
        }
        NSWorkspace.shared.open([url], withApplicationAt: target, configuration: options) { _, err in
            DispatchQueue.main.async {
                done(
                    err != nil
                        ? "Couldn’t reach Flow"
                        : (cmd.hasPrefix("stop") ? "Sent Flow stop" : "Sent Flow start"))
            }
        }
    }
}

enum Codex {
    static let id = "com.openai.codex"
    private static func running(_ id: String) -> NSRunningApplication? {
        NSRunningApplication.runningApplications(withBundleIdentifier: id).first
    }
    private static func key(_ app: NSRunningApplication, _ code: Int, _ flags: CGEventFlags) -> Bool {
        guard app.bundleIdentifier == id, !app.isTerminated, app.isActive,
            NSWorkspace.shared.frontmostApplication?.processIdentifier == app.processIdentifier,
            AXIsProcessTrusted(), let source = CGEventSource(stateID: .privateState),
            let down = CGEvent(keyboardEventSource: source, virtualKey: CGKeyCode(code), keyDown: true),
            let up = CGEvent(keyboardEventSource: source, virtualKey: CGKeyCode(code), keyDown: false)
        else { return false }
        for event in [down, up] {
            event.flags = flags
            event.postToPid(app.processIdentifier)
        }
        return true
    }
    static func run(_ action: Action, valid: @escaping () -> Bool, done: @escaping (String) -> Void) {
        guard valid() else {
            done("Cancelled")
            return
        }
        if action == .flow {
            Flow.toggle(done)
            return
        }
        if action == .dot {
            DotCall.toggle(valid, done)
            return
        }
        if action == .off {
            done("Unassigned")
            return
        }
        if action == .sky {
            SkyVoice.toggle(valid, done)
            return
        }
        func deliver(_ app: NSRunningApplication) {
            guard valid(), app.bundleIdentifier == id, !app.isTerminated else {
                done("ChatGPT unavailable")
                return
            }
            let needsActivation = !app.isActive
            if needsActivation { app.activate(options: [.activateAllWindows]) }
            func ready(_ tries: Int) {
                guard valid() else {
                    done("Cancelled")
                    return
                }
                if !app.isActive || !app.isFinishedLaunching {
                    guard tries > 0 else {
                        done("Bring ChatGPT forward and retry")
                        return
                    }
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { ready(tries - 1) }
                    return
                }
                switch action {
                case .voice:
                    done(
                        key(app, kVK_ANSI_V, [.maskControl, .maskShift])
                            ? "Sent ChatGPT Voice shortcut" : "Voice shortcut unavailable")
                case .dictate:
                    done(
                        key(app, kVK_ANSI_D, [.maskCommand, .maskShift])
                            ? "Sent thread dictation shortcut" : "Dictation unavailable")
                default: done("No action")
                }
            }
            if needsActivation {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.16) { ready(20) }
            } else {
                ready(20)
            }
        }
        if let app = running(id) {
            deliver(app)
        } else if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) {
            NSWorkspace.shared.openApplication(at: url, configuration: .init()) { app, _ in
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.8) {
                    guard let app else {
                        done("Couldn’t open ChatGPT")
                        return
                    }
                    deliver(app)
                }
            }
        } else {
            done("ChatGPT not installed")
        }
    }
}
