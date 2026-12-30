import ApplicationServices
import Foundation

func check(_ pass: Bool, _ what: String) {
    if !pass { fatalError(what) }
}
check(Rules.meet(URL(string: "https://meet.google.com/abc-defg-hij")), "Meet host")
for address in [
    "https://meet.google.com.evil.invalid", "https://example.org/?meet.google.com",
    "https://meet.google.com@other.invalid", "http://meet.google.com", "https://meet.google.com.example.org/",
] {
    check(!Rules.meet(URL(string: address)), "Unsafe origin accepted")
}
check(Rules.mic("Turn off microphone (⌘ + d)"), "Mute button")
check(Rules.mic("Turn on microphone (⌘ + d)"), "Unmute button")
for s in [
    "Turn off camera", "Mute microphone for everyone", "Microphone settings", "Leave call",
    "Unmute presenter",
] {
    check(!Rules.mic(s), "Wrong control: \(s)")
}
check(Rules.leave("Leave call") && !Rules.leave("Join now"), "Pre-join guard")
check(Rules.meetTab("Meet - abc-defg-hij") && !Rules.meetTab("Meeting notes"), "Tab guard")
check(
    Rules.callTab("Meet - abc-defg-hij") && !Rules.callTab("Meet - agenda")
        && !Rules.callTab("notes abc-defg-hij"), "Select only a meeting tab")
check(
    Button.matches(page: 12, usage: 233) && !Button.matches(page: 12, usage: 234)
        && !Button.matches(page: 7, usage: 233), "Wrong key")
let button = Button()
var taps = 0
var edgeTime = 0.0
button.pressed = { edgeTime = $0; taps += 1 }
button.input(true, age: 0.48)
check(ProcessInfo.processInfo.systemUptime - edgeTime >= 0.48, "Keep HID time across delayed delivery")
button.input(true)
button.input(false)
button.input(true)
button.input(false)
check(taps == 1, "Debounce repeated events")
Thread.sleep(forTimeInterval: 0.4)
button.input(true)
button.input(false)
check(taps == 2, "Accept next distinct tap")
print("Passed device, debounce, origin, tab, call and mic control checks.")
let suite = "nyc.sweeney.MicRelay.tests." + UUID().uuidString
let storage = UserDefaults(suiteName: suite)!
defer { storage.removePersistentDomain(forName: suite) }
let mappings = Mappings(storage)
check(
    mappings.single(inChat: true) == .voice && mappings.double == .off && mappings.meet,
    "Preserve current behavior on upgrade")
storage.set(Action.flow.rawValue, forKey: "single")
storage.set(Action.dictate.rawValue, forKey: "chat")
check(
    mappings.single(inChat: false) == .flow && mappings.single(inChat: true) == .dictate,
    "Respect foreground override")
check(
    mappings.resolve(.flow, for: .single, skyVisible: true) == .flow,
    "Preserve mappings when Skydive priority is disabled")
storage.set(true, forKey: "skyWhenOpen")
for inChat in [false, true] {
    let base = mappings.single(inChat: inChat)
    check(
        mappings.resolve(base, for: .single, skyVisible: true) == .sky,
        "Visible Skydive takes priority over dictation")
    check(
        mappings.resolve(base, for: .single, skyVisible: false) == base,
        "Restore the foreground action when the panel closes")
}
check(mappings.resolve(.dot, for: .double, skyVisible: true) == .dot, "Preserve the Dot gesture")
check(mappings.resolve(.voice, for: .manual, skyVisible: true) == .voice, "Run Once stays explicit")
storage.set(Action.dot.rawValue, forKey: "double")
let rows = mappings.shortcutRows
check(
    rows.map(\.context) == ["Meet call", "Skydive visible", "ChatGPT active", "Otherwise"],
    "Menu must follow priority order")
check(
    rows.map(\.single) == ["Mute / unmute", "Skydive Voice", "Thread dictation", "Wispr Flow"],
    "Show each effective single tap")
check(
    rows.map(\.double) == ["Mute / unmute", "Call my Dot", "Call my Dot", "Call my Dot"],
    "Only Meet overrides the double tap")
storage.set(Action.off.rawValue, forKey: "double")
check(mappings.shortcutRows.allSatisfy { $0.double == "Off" }, "Do not offer a disabled double tap")
storage.set(true, forKey: "skipMeet")
storage.set(false, forKey: "skyWhenOpen")
storage.removeObject(forKey: "chat")
check(
    mappings.shortcutRows == [ShortcutRow(id: .fallback, single: "Wispr Flow", double: "Off")],
    "Skip disabled and inherited rules")
check(
    mappings.preview(.codex, inChat: true, skyVisible: true) == .active(.fallback),
    "Skip disabled overrides in the highlight")
storage.set(Action.flow.rawValue, forKey: "chat")
storage.set(true, forKey: "skyWhenOpen")
storage.set(false, forKey: "skipMeet")
check(
    mappings.preview(.codex, inChat: true, skyVisible: false) == .active(.chat),
    "Identify the chat rule even if its action matches the default")
check(
    mappings.preview(.codex, inChat: true, skyVisible: true) == .active(.sky),
    "Visible Skydive wins over foreground chat")
check(
    mappings.preview(.blocked("Check Meet"), inChat: true, skyVisible: true) == .blocked("Check Meet"),
    "Do not predict an action on a blocked route")
let placeholder = AXUIElementCreateSystemWide()
check(
    mappings.preview(.call(placeholder, placeholder, placeholder), inChat: true, skyVisible: true)
        == .active(.meet), "Meet wins over visible Skydive")
check(
    !SkyVoice.hasPanel([]) && !SkyVoice.hasPanel(["Stop Skydive", "Continue"]),
    "Ignore a background process or task controls alone")
for control in [
    "Speak to Skydive", "Expand voice input", "Mute microphone", "Unmute microphone",
    "Cancel voice connection",
] {
    check(SkyVoice.hasPanel([control]), "Recognize a visible Skydive control: \(control)")
}
let gesture = Gesture()
var actions = [Action]()
var preparations = 0
func tap(_ second: Action) {
    gesture.tap(single: .voice, double: second) {
        preparations += 1
        return { a, _ in actions.append(a) }
    }
}
tap(.off)
check(actions == [.voice], "Default must be immediate")
tap(.dot)
check(preparations == 2 && actions == [.voice], "First tap must prepare without acting")
RunLoop.current.run(until: Date(timeIntervalSinceNow: 1.02))
tap(.dot)
RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.32))
check(preparations == 2 && actions == [.voice, .dot], "A pair shares one lookup and sends only Dot")
tap(.sky)
gesture.cancel()
tap(.flow)
RunLoop.current.run(until: Date(timeIntervalSinceNow: 1.34))
check(actions == [.voice, .dot, .voice], "Cancel pending action and preserve a real single tap")
let start = try Flow.command(Data(#"{"prefs":{"activeDictationSession":null}}"#.utf8))
let stop = try Flow.command(Data(#"{"prefs":{"activeDictationSession":{"startTimestamp":1}}}"#.utf8))
check(start == "start-hands-free" && stop == "stop-hands-free", "Wispr commands follow live state")
check((try? Flow.command(Data("invalid".utf8))) == nil, "Do not start on invalid state")
print("Passed mapping, timing, cancellation and Flow checks.")
check(
    DotCall.callLabel(["Open Sample in Codex", "Call Sample", "Dictate"]) == "Call Sample",
    "Recognize paired companion controls")
check(DotCall.callLabel(["Call Other", "Open Sample in Codex"]) == nil, "Do not call a mismatched contact")
check(
    DotCall.callLabel(["Open Sample in Codex", "Open Other in ChatGPT", "Call Sample", "Call Other"]) == nil,
    "Reject ambiguous panels")
let ongoing: Set<String> = ["Open Sample in ChatGPT", "End call", "Mute microphone"]
check(DotCall.buttonLabel(ongoing, ending: true) == "End call", "Recognize end call on active panel")
check(DotCall.buttonLabel(ongoing, ending: false) == nil, "Never hang up during call start")
check(
    DotCall.buttonLabel(["Open Sample in Codex", "Call Sample"], ending: true) == nil,
    "Never redial during hangup")
check(DotCall.buttonLabel(["End call"], ending: true) == nil, "Reject isolated hangup control")
print("Passed Dot target and hang-up checks.")
check(
    SkyVoice.action(["Stop Skydive", "Continue", "Speak to Skydive"], opening: false) == "Speak to Skydive",
    "Start voice without resuming the task")
check(
    SkyVoice.action(["Expand voice input"], opening: false) == "Expand voice input",
    "Reveal the mic in a collapsed session")
check(SkyVoice.action(["Mute microphone"], opening: true) == nil, "Leave a newly connected mic live")
check(
    SkyVoice.action(["Mute microphone", "Stop Skydive"], opening: false) == "Mute microphone",
    "Mute without stopping")
check(SkyVoice.action(["Unmute microphone"], opening: false) == "Unmute microphone", "Resume a muted mic")
check(
    SkyVoice.action(["Cancel voice connection", "Speak to Skydive"], opening: false) == nil,
    "Leave the connection attempt alone")
check(
    SkyVoice.action(["Stop Skydive", "Continue"], opening: false) == nil,
    "Never treat task controls as voice controls")
print("Passed Skydive voice and task isolation checks.")

// One complete two-slot meter report, with no receiver or transmitter identifiers.
let packet: [UInt8] = [
    85, 30, 4, 138, 90, 2, 102, 106, 0, 91, 3, 3, 14, 0,
    5, 1, 0, 0, 0, 1, 3, 5, 2, 0, 0, 0, 1, 2, 106, 236,
]
var parser = ReceiverFrames()
var parsed = MeterHistory()
var reports = 0
func received(_ tick: UInt16, _ data: ArraySlice<UInt8>) {
    reports += 1
    parsed.observe(data, at: Double(tick) * 0.001)
}
var bad = packet
bad[20] ^= 1
parser.consume((bad + packet.prefix(11))[...], emit: received)
check(reports == 0, "Never use corrupt or incomplete data")
parser.consume(packet.dropFirst(11), emit: received)
check(reports == 1 && parsed.state == .both, "Recover a split meter frame")

func meter(_ slot: UInt8, _ value: UInt8) -> [UInt8] { [5, slot, 0, 0, 0, 1, value] }
func replay(_ x: UInt8, _ y: UInt8) -> TapSource {
    var history = MeterHistory()
    for i in 0..<25 {
        let hit = (19...22).contains(i)
        history.observe((meter(1, hit ? x : 14) + meter(2, hit ? y : 6))[...], at: Double(i) / 10)
    }
    return history.classify(at: 2.5)
}
check(replay(14, 6) == .uncertain && replay(30, 22) == .uncertain, "Ignore bias and shared noise")
check(replay(36, 6) == .transmitter(1) && replay(14, 24) == .transmitter(2), "Find either mic")
for slot in 1...2 {
    var history = MeterHistory()
    for i in 0...10 { history.observe(meter(UInt8(slot), 0)[...], at: Double(i) / 10) }
    check(history.state == .one(slot) && history.classify(at: 1.05) == .solo, "Silent solo mic")
    check(history.classify(at: 1.4) == .uncertain, "Never rely on stale solo status")
    history.observe((meter(1, 2) + meter(2, 2))[...], at: 1.5)
    check(history.classify(at: 1.55) == .uncertain, "Skip transition taps")
}
storage.set(Action.dictate.rawValue, forKey: "chat")
check(!mappings.dual && mappings.mic(slot: 2) == .a, "Opt in to separate mic actions")
check(mappings.binding(.a, inChat: true) == (.dictate, .single), "Inherit the app-specific single tap")
check(mappings.binding(.b, inChat: true) == (.dot, .fixed), "B calls Dot even in chat")
storage.set(true, forKey: "swapMics")
storage.set("", forKey: "micB")
storage.set(Action.off.rawValue, forKey: "micA")
check(
    mappings.mic(slot: 1) == .a && mappings.binding(.a, inChat: false) == (.off, .fixed),
    "Swapping assignments preserves fixed Off")
check(
    mappings.dualRows.contains { $0.id == .chat && $0.single == "Off" && $0.double == "Thread dictation" },
    "Dual menu agrees with the active app rule")
print("Passed USB framing, solo transitions, confidence and dual mapping checks.")
