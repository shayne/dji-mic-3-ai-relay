import AppKit
import ServiceManagement
import Sparkle
import SwiftUI

final class Relay: NSObject, NSApplicationDelegate, NSMenuDelegate, NSWindowDelegate {
    let audio = Audio(), button = Button()
    private let updates = SPUStandardUpdaterController(
        startingUpdater: false, updaterDelegate: nil, userDriverDelegate: nil)
    private let map = Mappings(), tapsInProgress = Gesture(), feedback = Feedback()
    private let monitor = MicMonitor()
    private var monitoring = false
    private var tapGeneration = 0
    private var panel: NSWindow?
    private var testing: Bool { panel != nil }
    private var testDown: TimeInterval?
    private var pulse = 0
    private var item: NSStatusItem!
    private var menu = NSMenu()
    private var previewTimer: Timer?
    private var previewPending = false
    private var previewGeneration = 0
    private var active = false, busy = false, locked = false
    private var access = false, last = "Ready for a tap", taps = 0
    private var routeHint = "Not checked yet"
    private var loginIssue: String?
    private var cookie = 0
    private var routeTask: Task<Void, Never>?
    private var lastTapMilliseconds: Int?
    private var paused: Bool {
        get { UserDefaults.standard.bool(forKey: "paused") }
        set { UserDefaults.standard.set(newValue, forKey: "paused") }
    }
    private var login: Bool { SMAppService.mainApp.status == .enabled }
    private let file = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("MicRelay/status.json")
    func applicationDidFinishLaunching(_ notification: Notification) {
        if NSRunningApplication.runningApplications(withBundleIdentifier: Bundle.main.bundleIdentifier!).count
            > 1
        {
            NSApp.terminate(nil)
            return
        }
        try? FileManager.default.createDirectory(
            at: file.deletingLastPathComponent(), withIntermediateDirectories: true,
            attributes: [.posixPermissions: 0o700])
        item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        menu.delegate = self
        item.menu = menu
        updates.startUpdater()
        button.edge = { [weak self] high, t in
            guard let self, self.testing else { return }
            if high {
                self.testDown = t
            } else if let start = self.testDown {
                self.pulse = Int(((t - start) * 1000).rounded())
            }
        }
        monitor.changed = { [weak self] state in
            guard let self, self.monitoring else { return }
            self.tapsInProgress.cancel()
            self.feedback.mics = state
            self.update()
        }
        button.pressed = { [weak self] timestamp in self?.tap(at: timestamp) }
        button.changed = { [weak self] in
            self?.cancelPending()
            self?.update()
        }
        audio.changed = { [weak self] in self?.update() }
        audio.start()
        let center = DistributedNotificationCenter.default()
        center.addObserver(
            self, selector: #selector(lock), name: .init("com.apple.screenIsLocked"), object: nil)
        center.addObserver(
            self, selector: #selector(unlock), name: .init("com.apple.screenIsUnlocked"), object: nil)
        NSWorkspace.shared.notificationCenter.addObserver(
            self, selector: #selector(wake), name: NSWorkspace.didWakeNotification, object: nil)
        let first = !UserDefaults.standard.bool(forKey: "didSetup")
        if !UserDefaults.standard.bool(forKey: "didCheckLogin") {
            UserDefaults.standard.set(true, forKey: "didCheckLogin")
            let state = SMAppService.mainApp.status
            if state == .notRegistered || state == .notFound {
                do { try SMAppService.mainApp.register() } catch { loginIssue = error.localizedDescription }
            }
        }
        UserDefaults.standard.set(true, forKey: "didSetup")
        refresh()
        if first && !access && !paused { request() }
        if CommandLine.arguments.contains("--settings") { configure() }
        Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in self?.refresh() }
    }
    func applicationWillTerminate(_ notification: Notification) {
        monitor.shutdown()
        button.stop()
        audio.restore()
        try? FileManager.default.removeItem(at: file)
    }
    private func cancelPending() {
        tapGeneration += 1
        cookie += 1
        routeTask?.cancel()
        routeTask = nil
        busy = false
        tapsInProgress.cancel()
    }
    @objc func lock() {
        locked = true
        cancelPending()
        syncMonitor()
    }
    @objc func unlock() {
        locked = false
        update()
    }
    @objc func wake() {
        cancelPending()
        monitor.setEnabled(false)
        monitoring = false
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) {
            self.button.stop()
            self.active = false
            self.refresh()
            self.audio.reconcile()
        }
    }
    private func refresh() {
        let old = access
        access = AXIsProcessTrusted()
        if access != old || active != (access && !paused) || menu.items.isEmpty {
            sync()
        }
    }
    private func sync() {
        let should = access && !paused
        if should != active {
            active = should
            cancelPending()
            if should {
                button.start()
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) {
                    if self.taps == 0 && !self.testing { self.probe() }
                }
            } else {
                button.stop()
            }
        }
        update()
        if menu.items.isEmpty { populate() }
    }
    private func syncMonitor() {
        let should = active && !locked && map.dual && button.state == "Button connected"
        guard should != monitoring else { return }
        monitoring = should
        feedback.mics = should ? .checking : .disabled
        monitor.setEnabled(should)
    }
    private func update() {
        syncMonitor()
        let found = audio.receiver
        let source = found == nil ? "Disconnected" : (found == audio.current ? "Default input" : "Available")
        let status = paused ? "Button paused" : (!access ? "Allow Accessibility" : button.state)
        let ready = active && status == "Button connected"
        feedback.buttonStatus = status
        feedback.input = source
        feedback.lastResult = last
        feedback.connected = ready
        let symbol =
            paused ? "mic.slash" : (!access ? "exclamationmark.triangle" : "mic")
        let icon =
            ready ? RelayMark.image : NSImage(systemSymbolName: symbol, accessibilityDescription: "Mic Relay")
        icon?.isTemplate = true
        item.button?.image = icon
        item.button?.toolTip = "Mic Relay · \(source)\n\(status) · \(last)"
        // Contains only app health and counters. No window titles, URLs, keystrokes or audio.
        var snapshot: [String: Any] = [
            "dualEnabled": map.dual, "micStatus": feedback.connection,
            "input": source, "access": access, "button": status, "taps": taps, "test": testing,
            "single": map.single(inChat: false).rawValue, "double": map.double.rawValue,
            "inChat": map.single(inChat: true).rawValue, "meet": map.meet, "skyWhenOpen": map.skyWhenOpen,
            "last": last, "probe": routeHint, "login": login, "pid": getpid(),
            "loginState": SMAppService.mainApp.status.rawValue, "loginIssue": loginIssue ?? "",
        ]
        snapshot["lastTapMilliseconds"] = lastTapMilliseconds
        if let data = try? JSONSerialization.data(withJSONObject: snapshot, options: .sortedKeys) {
            try? data.write(to: file, options: .atomic)
        }
    }
    private func add(
        _ title: String, _ icon: String? = nil, _ action: Selector? = nil, _ checked: Bool = false
    ) {
        let row = NSMenuItem(title: title, action: action, keyEquivalent: "")
        if let icon { row.image = NSImage(systemSymbolName: icon, accessibilityDescription: nil) }
        row.target = self
        if checked { row.state = .on }
        menu.addItem(row)
    }
    private func populate() {
        menu.removeAllItems()
        let summary = MenuSummary(feedback: feedback, mappings: map, testing: testing)
        let view = NSHostingView(rootView: summary)
        view.setFrameSize(view.fittingSize)
        let overview = NSMenuItem()
        overview.title = "Mic Relay"
        overview.view = view
        menu.addItem(overview)
        let rx = audio.receiver
        if !access {
            add("Allow Accessibility…", "lock.open", #selector(request))
        }
        menu.addItem(.separator())
        add("Button Settings…", "slider.horizontal.3", #selector(configure))
        menu.items.last?.keyEquivalent = ","
        if active && !testing {
            add("Run Once", "play.circle")
            let commands = NSMenu()
            menu.items.last?.submenu = commands
            for action in Action.allCases where action != .off {
                let row = NSMenuItem(
                    title: action.rawValue, action: #selector(runOnce(_:)), keyEquivalent: "")
                row.target = self
                row.toolTip = action.hint
                row.image = NSImage(systemSymbolName: action.icon, accessibilityDescription: nil)
                commands.addItem(row)
            }
            add(
                feedback.mics == .both ? "Test mic buttons…" : "Check button action", "checkmark.circle",
                #selector(test))
        }
        menu.addItem(.separator())
        add("Prefer DJI when connected", nil, #selector(preference), audio.prefer)
        if rx != nil && rx != audio.current { add("Use DJI now", "mic", #selector(choose)) }
        add("Pause button", nil, #selector(pause), paused)
        add("Open at login", nil, #selector(toggleLogin), login)
        if SMAppService.mainApp.status == .requiresApproval {
            add("Approve in Login Items…", nil, #selector(settings))
        }
        menu.addItem(.separator())
        add(
            "Check for Updates…", "arrow.triangle.2.circlepath",
            #selector(SPUStandardUpdaterController.checkForUpdates(_:)))
        menu.items.last?.target = updates
        add(
            "Check automatically", nil, #selector(toggleUpdates),
            updates.updater.automaticallyChecksForUpdates)
        menu.addItem(.separator())
        add("Quit Mic Relay", nil, #selector(quit))
        menu.items.last?.keyEquivalent = "q"
    }
    @objc private func toggleUpdates() { updates.updater.automaticallyChecksForUpdates.toggle() }
    func menuNeedsUpdate(_ menu: NSMenu) { populate() }
    func menuWillOpen(_ menu: NSMenu) {
        previewTimer?.invalidate()
        previewGeneration += 1
        previewPending = false
        feedback.preview = .checking
        refreshPreview()
        let timer = Timer(timeInterval: 1.0, repeats: true) { [weak self] _ in self?.refreshPreview() }
        timer.tolerance = 0.12
        previewTimer = timer
        RunLoop.main.add(timer, forMode: .common)
    }
    func menuDidClose(_ menu: NSMenu) {
        previewTimer?.invalidate()
        previewTimer = nil
        previewGeneration += 1
        feedback.preview = .checking
    }
    // Menu tracking has its own run loop. Keep the read-only preview independent
    // of the physical button's busy flag, cancellation and hidden-tab handling.
    private func refreshPreview() {
        guard !previewPending else { return }
        guard active, !locked, !testing, feedback.connected else {
            feedback.preview = .blocked("Button unavailable")
            return
        }
        previewPending = true
        let generation = previewGeneration
        let mappings = map
        let apps = mappings.meet ? Meet.apps() : []
        let chat = inChat
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let result = mappings.preview(
                Meet.route(apps, selectHidden: false), inChat: chat,
                skyVisible: SkyVoice.panelVisible())
            RunLoop.main.perform(inModes: [.default, .eventTracking]) { [weak self] in
                guard let self, self.previewGeneration == generation else { return }
                self.previewPending = false
                if self.inChat != chat {
                    self.feedback.preview = .checking
                    self.refreshPreview()
                } else if self.feedback.preview != result {
                    self.feedback.preview = result
                }
            }
        }
    }
    @objc private func choose() { audio.reconcile(force: true) }
    @objc private func preference() {
        audio.prefer.toggle()
        update()
    }
    @objc private func quit() { NSApp.terminate(nil) }
    @objc private func pause() {
        paused.toggle()
        sync()
    }
    @objc private func settings() { SMAppService.openSystemSettingsLoginItems() }
    @objc private func toggleLogin() {
        do {
            if login { try SMAppService.mainApp.unregister() } else { try SMAppService.mainApp.register() }
            loginIssue = nil
        } catch {
            last = "Check Login Items"
            settings()
        }
        update()
    }
    @objc private func request() {
        let key = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
        _ = AXIsProcessTrustedWithOptions([key: true] as CFDictionary)
        if NSApp.currentEvent != nil,
            let url = URL(
                string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")
        {
            NSWorkspace.shared.open(url)
        }
    }
    @objc private func test() { probe(true) }
    @objc private func configure() {
        if let panel {
            NSApp.activate(ignoringOtherApps: true)
            panel.makeKeyAndOrderFront(nil)
            return
        }
        cancelPending()
        feedback.message = "Tap the link button. No actions will run."
        let view = ButtonSettings(
            feedback: feedback, dismiss: { [weak self] in self?.panel?.close() },
            resetTiming: { [weak self] in
                self?.cancelPending()
                self?.feedback.message = "Tap the link button. No actions will run."
                self?.update()
            })
        let win = NSWindow(contentViewController: NSHostingController(rootView: view))
        win.title = "Mic Relay"
        win.styleMask = [.titled, .closable]
        win.isReleasedWhenClosed = false
        win.delegate = self
        panel = win
        win.center()
        NSApp.activate(ignoringOtherApps: true)
        win.makeKeyAndOrderFront(nil)
        update()
    }
    func windowWillClose(_ notification: Notification) {
        cancelPending()
        panel = nil
        update()
    }
    @objc private func runOnce(_ row: NSMenuItem) {
        guard !testing, let action = Action(rawValue: row.title) else { return }
        tapsInProgress.cancel()
        route(action, perform: true, show: false, trigger: .manual)
    }
    private var inChat: Bool { NSWorkspace.shared.frontmostApplication?.bundleIdentifier == Codex.id }
    private func probe(_ show: Bool = false) {
        if feedback.mics == .both {
            if show { configure() }
            return
        }
        route(map.single(inChat: inChat), perform: false, show: show)
    }
    private func tap(at timestamp: TimeInterval) {
        guard active && !locked else { return }
        let start = ProcessInfo.processInfo.systemUptime
        taps += 1
        if testing { feedback.message = "Tap detected…" }
        let chat = inChat
        if monitoring {
            let generation = tapGeneration
            monitor.identify(at: timestamp) { [weak self] source in
                guard let self, self.tapGeneration == generation, self.active, !self.locked else { return }
                switch source {
                case .solo:
                    self.soloTap(start, chat: chat)
                case .transmitter(let slot):
                    self.tapsInProgress.cancel()
                    let mic = self.map.mic(slot: slot)
                    let (action, trigger) = self.map.binding(mic, inChat: chat)
                    if self.testing {
                        let choice = self.map.resolve(
                            action, for: trigger, skyVisible: SkyVoice.panelVisible())
                        self.feedback.message = "Mic \(mic.rawValue) · \(choice.rawValue)"
                    } else {
                        self.route(action, perform: true, show: false, trigger: trigger, started: start)
                    }
                case .uncertain:
                    self.tapsInProgress.cancel()
                    let reason = "Couldn’t identify mic · tap again"
                    if self.testing { self.feedback.message = reason } else { self.last = reason }
                }
                self.update()
            }
        } else {
            soloTap(start, chat: chat)
            update()
        }
    }

    private func soloTap(_ start: TimeInterval, chat: Bool) {
        let single = map.single(inChat: chat)
        let wasTest = testing
        let double = map.double
        tapsInProgress.tap(single: single, double: double) {
            let lookup =
                !wasTest && double != .off && (map.meet || map.skyWhenOpen)
                ? TapLookup(apps: map.meet ? Meet.apps() : [], checkSky: map.skyWhenOpen) : nil
            return { [weak self] action, isDouble in
                guard let self, self.testing == wasTest else { return }
                let trigger: Trigger = isDouble ? .double : .single
                if wasTest {
                    let n = self.taps
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.09) {
                        if self.testing && self.taps == n {
                            let choice = self.map.resolve(
                                action, for: trigger, skyVisible: SkyVoice.panelVisible())
                            self.feedback.message =
                                (isDouble ? "Double" : "Single") + " · " + choice.rawValue
                                + " · \(self.pulse) ms pulse"
                        }
                    }
                } else {
                    self.route(
                        action, perform: true, show: false, trigger: trigger, lookup: lookup,
                        started: isDouble ? ProcessInfo.processInfo.systemUptime : start)
                }
            }
        }
    }
    private func route(
        _ action: Action, perform: Bool, show: Bool, trigger: Trigger = .single,
        lookup: TapLookup? = nil, started: TimeInterval? = nil
    ) {
        if busy && perform && routeHint == "Checking" { cancelPending() }
        guard active, !locked, AXIsProcessTrusted(), !busy else { return }
        if let state = CGSessionCopyCurrentDictionary() as? [String: Any],
            state["CGSSessionScreenIsLocked"] as? Bool == true
                || state["kCGSessionOnConsoleKey"] as? Bool == false
        {
            return
        }
        busy = true
        cookie += 1
        let ticket = cookie
        let apps = trigger != .fixed && map.meet ? Meet.apps() : []
        let manual = trigger == .manual
        let mappings = map
        routeHint = perform ? "Running" : "Checking"
        routeTask = Task { @MainActor in
            let (result, choice) = await TapLookup.resolve(
                lookup, apps: apps, selectHidden: perform && !manual, action: action,
                trigger: trigger, mappings: mappings)
            guard self.cookie == ticket && self.active && !self.locked else { return }
            let finish: (String) -> Void = { message in
                guard self.cookie == ticket else { return }
                self.busy = false
                if let started {
                    self.lastTapMilliseconds = Int(
                        (ProcessInfo.processInfo.systemUptime - started) * 1000)
                }
                if perform { self.last = message }
                self.update()
                if show {
                    let alert = NSAlert()
                    alert.messageText = self.routeHint
                    alert.informativeText =
                        "This was a check only. No shortcut was sent and no microphone was toggled."
                    NSApp.activate(ignoringOtherApps: true)
                    alert.runModal()
                }
            }
            switch result {
            case .codex:
                self.routeHint = "Tap · " + choice.rawValue
                if self.feedback.mics != .both && self.map.double != .off {
                    self.routeHint += "\nTwo taps · " + self.map.double.rawValue
                }
                if perform {
                    let valid = { self.cookie == ticket && !self.locked && self.active && !self.testing }
                    if choice == .sky && action != .sky {
                        SkyVoice.toggle(valid, finish, visibleOnly: true)
                    } else {
                        Codex.run(choice, valid: valid, done: finish)
                    }
                } else {
                    finish("")
                }
            case .hiddenTab:
                let reason = "Select the Meet tab and try again"
                self.routeHint = reason
                finish(reason)
            case .blocked(let reason):
                self.routeHint = reason
                finish(reason)
            case .call(let page, let mic, let leave):
                self.routeHint = "Last check · Meet microphone"
                finish(
                    manual
                        ? "Meet active · action skipped" : (perform ? Meet.toggle(page, mic, leave) : ""))
            }
        }
    }
}
let app = NSApplication.shared
let relay = Relay()
app.setActivationPolicy(.accessory)
app.delegate = relay
app.run()
