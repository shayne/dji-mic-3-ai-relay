import SwiftUI

enum Trigger { case single, double, manual }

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
    var status: String { "DJI Mic 3 · " + buttonStatus }
}

struct ButtonSettings: View {
    @AppStorage("single") var primary = Action.voice
    @AppStorage("double") var second = Action.off
    @AppStorage("chat") var chat = ""
    @AppStorage("skipMeet") var skipMeet = false
    @AppStorage("skyWhenOpen") var skyWhenOpen = false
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
    var body: some View {
        VStack(alignment: .leading, spacing: 15) {
            HStack(spacing: 12) {
                Image(nsImage: NSApplication.shared.applicationIconImage).resizable()
                    .frame(width: 54, height: 54).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 4) {
                    Text("Button actions").font(.title2.bold())
                    HStack(spacing: 5) {
                        Circle().fill(feedback.connected ? Color.green : Color.orange).frame(
                            width: 7, height: 7)
                        Text(feedback.status).font(.callout).foregroundStyle(.secondary)
                    }
                }
                Spacer()
            }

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
                        Toggle("Google Meet call", isOn: Binding(get: { !skipMeet }, set: { skipMeet = !$0 }))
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
                            ForEach(Action.allCases) { choice in Text(short(choice)).tag(choice.rawValue) }
                        }.labelsHidden().frame(width: 142)
                            .help(Action(rawValue: chat)?.hint ?? "Use the default single tap in ChatGPT.")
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
                Text("Quick double-clicks change DJI wireless modes. Holding for two seconds starts pairing.")
            }.font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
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
            .onChange(of: primary) { _, _ in resetTiming() }
            .onChange(of: second) { _, _ in resetTiming() }
            .onChange(of: chat) { _, _ in resetTiming() }
            .onChange(of: skyWhenOpen) { _, _ in resetTiming() }
            .onChange(of: skipMeet) { _, _ in resetTiming() }
    }
}
