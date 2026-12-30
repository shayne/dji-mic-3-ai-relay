import SwiftUI

enum Trigger { case single, double, manual, fixed }

struct Mappings {
    static let gap = 1.25
    let store: UserDefaults
    init(_ store: UserDefaults = .standard) { self.store = store }
    func read(_ key: String) -> Action? {
        store.string(forKey: key).flatMap(Action.init(rawValue:))
    }
    func single(inChat: Bool) -> Action {
        if inChat, let override = read("chat") { return override }
        return read("single") ?? .voice
    }
    var dual: Bool { store.bool(forKey: "dualEnabled") }
    func mic(slot: Int) -> Mic {
        (slot == 2) != store.bool(forKey: "swapMics") ? .a : .b
    }
    // nil follows the entire single-tap rule, including its app overrides.
    func fixed(_ mic: Mic) -> Action? {
        if mic == .b && store.object(forKey: "micB") == nil { return .dot }
        return read("mic" + mic.rawValue)
    }
    func binding(_ mic: Mic, inChat: Bool) -> (Action, Trigger) {
        if let action = fixed(mic) { return (action, .fixed) }
        return (single(inChat: inChat), .single)
    }
    var double: Action { read("double") ?? .off }
    var meet: Bool { !store.bool(forKey: "skipMeet") }
    var skyWhenOpen: Bool { store.bool(forKey: "skyWhenOpen") }
    func usesSky(for trigger: Trigger, skyVisible: @autoclosure () -> Bool) -> Bool {
        trigger == .single && skyWhenOpen && skyVisible()
    }
    func resolve(_ base: Action, for trigger: Trigger, skyVisible: @autoclosure () -> Bool) -> Action {
        usesSky(for: trigger, skyVisible: skyVisible()) ? .sky : base
    }
}

final class Gesture {
    typealias Handler = (Action, Bool) -> Void
    private var pending: Handler?
    private var generation = 0

    func cancel() {
        generation += 1
        pending = nil
    }

    // Both outcomes share the first tap's preparation. Nothing can run until
    // the pair is complete or the single-tap deadline expires.
    func tap(
        single: Action, double: Action, delay: Double = Mappings.gap,
        prepare: () -> Handler
    ) {
        if let handler = pending {
            cancel()
            if double != .off {
                handler(double, true)
                return
            }
        }
        guard double != .off else {
            prepare()(single, false)
            return
        }
        let deadline = DispatchTime.now() + delay
        generation += 1
        let id = generation
        pending = prepare()
        DispatchQueue.main.asyncAfter(deadline: deadline) { [weak self] in
            guard let self, self.generation == id, let handler = self.pending else { return }
            self.pending = nil
            handler(single, false)
        }
    }
}

final class Feedback: ObservableObject {
    @Published var preview: MenuPreview = .checking
    @Published var message = "Tap the link button to test."
    @Published var buttonStatus = "Waiting for receiver"
    @Published var input = "Disconnected"
    @Published var lastResult = "Ready for a tap"
    @Published var connected = false
    @Published var mics = MicState.disabled
    var ready: Bool { connected && ![.checking, .unavailable, .none].contains(mics) }
    var connection: String { mics == .disabled ? buttonStatus : mics.label }
    var status: String { "DJI Mic 3 · " + connection }
}

struct ButtonSettings: View {
    @AppStorage("single") var primary = Action.voice
    @AppStorage("double") var second = Action.off
    @AppStorage("chat") var chat = ""
    @AppStorage("skipMeet") var skipMeet = false
    @AppStorage("skyWhenOpen") var skyWhenOpen = false
    @AppStorage("dualEnabled") var enabled = false
    @AppStorage("micA") var micA = ""
    @AppStorage("micB") var micB = Action.dot.rawValue
    @AppStorage("swapMics") var swapped = false
    @State private var editingDual: Bool?
    @ObservedObject var feedback: Feedback
    let dismiss: () -> Void
    let resetTiming: () -> Void

    private func short(_ action: Action) -> String {
        action == .dictate ? "Dictate in thread" : action.rawValue
    }
    private func picker(_ label: String, _ setting: Binding<Action>) -> some View {
        Picker(label, selection: setting) {
            ForEach(Action.allCases) { choice in Text(short(choice)).tag(choice) }
        }.labelsHidden().frame(width: 142).help(setting.wrappedValue.hint)
    }
    private var inherited: some View {
        Text(short(second)).foregroundStyle(.secondary)
            .accessibilityLabel("Inherited from default, " + second.rawValue)
    }
    private func row<A: View, B: View, C: View>(
        @ViewBuilder _ when: () -> A,
        @ViewBuilder single: () -> B, @ViewBuilder double: () -> C
    ) -> some View {
        HStack(spacing: 4) {
            when().frame(width: 140, alignment: .leading)
            single().frame(width: 142)
            double().frame(width: 142)
        }.padding(.horizontal, 12).padding(.vertical, 11)
    }
    private func group<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        VStack(spacing: 0, content: content)
            .background(.background.opacity(0.65), in: RoundedRectangle(cornerRadius: 12))
            .overlay(RoundedRectangle(cornerRadius: 12).stroke(.quaternary, lineWidth: 1))
    }
    private func micRow(_ mic: Mic, slot: Int, setting: Binding<String>) -> some View {
        HStack(spacing: 10) {
            Text(mic.rawValue).font(.headline)
                .frame(width: 32, height: 32)
                .background(.tint.opacity(0.12), in: RoundedRectangle(cornerRadius: 9))
                .foregroundStyle(.tint)
            VStack(alignment: .leading, spacing: 3) {
                Text("Mic \(mic.rawValue)").fontWeight(.medium)
                Text("DJI transmitter \(slot)" + (feedback.mics == .one(slot) ? " · Connected" : "")).font(
                    .callout
                ).foregroundStyle(.secondary)
            }
            Spacer()
            Picker("Mic \(mic.rawValue) action", selection: setting) {
                Text("Follow single tap").tag("")
                Divider()
                ForEach(Action.allCases) { choice in Text(short(choice)).tag(choice.rawValue) }
            }.labelsHidden().frame(width: 178)
                .help(Action(rawValue: setting.wrappedValue)?.hint ?? "Use all your single-tap rules.")
        }.padding(12)
    }

    private var dualSettings: some View {
        VStack(alignment: .leading, spacing: 12) {
            group {
                Toggle(isOn: $enabled) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text("Use separate actions").fontWeight(.medium)
                        Text("Switch automatically when both mics connect.")
                            .font(.callout).foregroundStyle(.secondary)
                    }.frame(maxWidth: .infinity, alignment: .leading)
                }.toggleStyle(.switch).padding(12)
                Divider()
                micRow(.a, slot: swapped ? 1 : 2, setting: $micA)
                Divider().padding(.leading, 54)
                micRow(.b, slot: swapped ? 2 : 1, setting: $micB)
            }
            HStack {
                Text("Mics reversed?").foregroundStyle(.secondary)
                SwiftUI.Button("Swap A and B", systemImage: "arrow.up.arrow.down") {
                    swapped.toggle()
                }.buttonStyle(.link)
            }.font(.callout)
            Text(
                "Tap once on either mic. “Follow single tap” uses your app rules. A specific action overrides them, even during a Meet call."
            )
            Text(
                "Mic Relay compares the mic levels and skips taps it can’t identify. Put either mic away to go back to your usual gestures."
            )
        }.font(.body).fixedSize(horizontal: false, vertical: true)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 15) {
            HStack(spacing: 12) {
                Image(nsImage: NSApplication.shared.applicationIconImage).resizable()
                    .frame(width: 54, height: 54).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 4) {
                    Text("Button actions").font(.title2.bold())
                    HStack(spacing: 5) {
                        Circle().fill(feedback.ready ? Color.green : Color.orange).frame(
                            width: 7, height: 7)
                        Text(feedback.status).font(.callout).foregroundStyle(.secondary)
                    }
                }
                Spacer()
            }

            HStack {
                Picker(
                    "Edit profile",
                    selection: Binding(
                        get: { editingDual ?? (feedback.mics == .both) }, set: { editingDual = $0 }
                    )
                ) {
                    Text("One mic").tag(false)
                    Text("Two mics").tag(true)
                }.pickerStyle(.segmented).labelsHidden()
                Spacer()
                if feedback.ready {
                    Text(feedback.mics == .both ? "Two-mic profile active" : "One-mic profile active")
                        .font(.callout).foregroundStyle(.secondary)
                }
            }
            VStack(alignment: .leading, spacing: 15) {
                if editingDual ?? (feedback.mics == .both) {
                    dualSettings
                } else {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("The first matching row wins. Gray actions follow the default.")
                            .font(.callout).foregroundStyle(.secondary)
                        group {
                            row {
                                Text("When")
                            } single: {
                                Text("Single tap")
                            } double: {
                                Text("Spaced double tap")
                            }.font(.callout.weight(.medium)).foregroundStyle(.secondary)
                            Divider()
                            row {
                                Toggle(
                                    "Google Meet call",
                                    isOn: Binding(get: { !skipMeet }, set: { skipMeet = !$0 })
                                )
                                .toggleStyle(.checkbox)
                            } single: {
                                Text(skipMeet ? "—" : "Mute or unmute")
                            } double: {
                                Text(skipMeet ? "—" : (second == .off ? "Off" : "Mute or unmute"))
                            }
                            Divider().padding(.leading, 12)
                            row {
                                Toggle("Skydive visible", isOn: $skyWhenOpen).toggleStyle(.checkbox)
                            } single: {
                                Text(skyWhenOpen ? "Skydive Voice" : "—")
                            } double: {
                                if skyWhenOpen { inherited } else { Text("—") }
                            }
                            Divider().padding(.leading, 12)
                            row {
                                Text("ChatGPT in front").padding(.leading, 20)
                            } single: {
                                Picker("Single tap in ChatGPT", selection: $chat) {
                                    Text("Use default").tag("")
                                    Divider()
                                    ForEach(Action.allCases) { choice in
                                        Text(short(choice)).tag(choice.rawValue)
                                    }
                                }.labelsHidden().frame(width: 142)
                                    .help(
                                        Action(rawValue: chat)?.hint
                                            ?? "Use the default single tap in ChatGPT.")
                            } double: {
                                inherited
                            }
                            Divider().padding(.leading, 12)
                            row {
                                Text("Default").padding(.leading, 20)
                            } single: {
                                picker("Single tap", $primary)
                            } double: {
                                picker("Spaced double tap", $second)
                            }
                        }
                    }
                    VStack(alignment: .leading, spacing: 5) {
                        Text(
                            second == .off
                                ? "Single taps work immediately."
                                : "Tap about one second apart. A single tap waits 1.25 seconds.")
                        Text(
                            "Quick double-clicks change DJI wireless modes. Holding for two seconds starts pairing."
                        )
                    }.font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
            }.frame(height: 334, alignment: .top)
            HStack(spacing: 10) {
                Image(nsImage: RelayMark.image).renderingMode(.template).foregroundStyle(.tint)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 3) {
                    Text("Test mode while this window is open").fontWeight(.medium)
                    Text(feedback.message).font(.callout).foregroundStyle(.secondary)
                }
                Spacer()
            }.padding(12).background(Color.accentColor.opacity(0.08), in: RoundedRectangle(cornerRadius: 12))
            HStack {
                SwiftUI.Button("Restore Defaults") {
                    enabled = false
                    swapped = false
                    micA = ""
                    micB = Action.dot.rawValue
                    primary = .voice
                    second = .off
                    chat = ""
                    skipMeet = false
                    skyWhenOpen = false
                }
                Spacer()
                SwiftUI.Button("Done", action: dismiss).keyboardShortcut(.defaultAction).frame(minWidth: 65)
            }
        }.padding(22).frame(width: 500).background(Color(nsColor: .windowBackgroundColor))
            .onAppear { editingDual = feedback.mics == .both }
            .onChange(of: enabled) { _, _ in
                editingDual = true
                resetTiming()
            }
            .onChange(of: swapped) { _, _ in resetTiming() }
            .onChange(of: micA) { _, _ in resetTiming() }
            .onChange(of: micB) { _, _ in resetTiming() }
            .onChange(of: primary) { _, _ in resetTiming() }
            .onChange(of: second) { _, _ in resetTiming() }
            .onChange(of: chat) { _, _ in resetTiming() }
            .onChange(of: skyWhenOpen) { _, _ in resetTiming() }
            .onChange(of: skipMeet) { _, _ in resetTiming() }
    }
}
