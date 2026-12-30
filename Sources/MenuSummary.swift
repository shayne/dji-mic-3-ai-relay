import SwiftUI

enum ShortcutContext: String {
    case meet = "Meet call"
    case sky = "Skydive visible"
    case chat = "ChatGPT active"
    case fallback = "Otherwise"
}

enum MenuPreview: Equatable {
    case checking
    case blocked(String)
    case active(ShortcutContext)
}

struct ShortcutRow: Identifiable, Equatable {
    let id: ShortcutContext
    var context: String { id.rawValue }
    let single: String
    let double: String
}

extension Mappings {
    // Identify the matching rule, even if several rules share the same action.
    func preview(_ route: Route, inChat: Bool, skyVisible: @autoclosure () -> Bool) -> MenuPreview {
        switch route {
        case .call: return .active(.meet)
        case .hiddenTab: return .blocked("Select the Meet tab and try again")
        case .blocked(let reason): return .blocked(reason)
        case .codex:
            if usesSky(for: .single, skyVisible: skyVisible()) { return .active(.sky) }
            return .active(inChat && read("chat") != nil ? .chat : .fallback)
        }
    }

    // Read the current defaults whenever the menu opens. Disabled rules are
    // absent from the summary and remain editable in Button Settings.
    var shortcutRows: [ShortcutRow] {
        func name(_ action: Action) -> String {
            action == .dictate ? "Thread dictation" : action.rawValue
        }
        let two = double
        var rows = [ShortcutRow]()
        if meet {
            rows.append(
                ShortcutRow(
                    id: .meet, single: "Mute / unmute",
                    double: two == .off ? "Off" : "Mute / unmute"))
        }
        if skyWhenOpen {
            rows.append(ShortcutRow(id: .sky, single: name(.sky), double: name(two)))
        }
        if let chat = read("chat") {
            rows.append(ShortcutRow(id: .chat, single: name(chat), double: name(two)))
        }
        rows.append(ShortcutRow(id: .fallback, single: name(single(inChat: false)), double: name(two)))
        return rows
    }
}

struct MenuSummary: View {
    @ObservedObject var feedback: Feedback
    let rows: [ShortcutRow]
    let testing: Bool

    private var preview: MenuPreview {
        if testing { return .blocked("Test mode · No actions will run") }
        guard feedback.connected else { return .blocked("Button unavailable") }
        return feedback.preview
    }
    private var caption: String {
        switch preview {
        case .checking: return "Checking the next tap…"
        case .blocked(let reason): return reason
        case .active(let id):
            guard let row = rows.first(where: { $0.id == id }) else { return "Checking the next tap…" }
            return "Next tap · " + row.single
        }
    }

    private func line(_ context: String, _ one: String, _ two: String) -> some View {
        HStack(spacing: 4) {
            Text(context).frame(width: 107, alignment: .leading)
            Text(one).frame(width: 112, alignment: .leading)
            Text(two).frame(width: 113, alignment: .leading)
        }.fixedSize(horizontal: false, vertical: true)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("Mic Relay").font(.headline)
                Spacer()
                Circle().fill(feedback.connected ? Color.green : Color.orange)
                    .frame(width: 7, height: 7).accessibilityHidden(true)
                Text(feedback.buttonStatus).font(.callout).foregroundStyle(.secondary)
            }
            HStack(alignment: .top, spacing: 12) {
                Text("DJI Mic 3 · " + feedback.input).fixedSize()
                Spacer(minLength: 0)
                Text(testing ? "Test mode" : feedback.lastResult)
                    .multilineTextAlignment(.trailing).fixedSize(horizontal: false, vertical: true)
            }.font(.callout).foregroundStyle(.secondary).padding(.top, 4).padding(.bottom, 3)
            Divider().padding(.vertical, 5)
            Text(caption).font(.callout.weight(.semibold)).lineLimit(1)
                .foregroundStyle(.secondary).padding(.vertical, 4)
            line("When", "Single tap", "Two taps").font(.callout.weight(.semibold))
                .foregroundStyle(.secondary).frame(height: 23)
            ForEach(rows) { row in
                let selected = preview == .active(row.id)
                Divider()
                line(row.context, row.single, row.double).frame(minHeight: 33)
                    .fontWeight(selected ? .semibold : .regular)
                    .background {
                        if selected {
                            RoundedRectangle(cornerRadius: 7)
                                .fill(Color.accentColor.opacity(0.20))
                                .padding(.horizontal, -10).padding(.vertical, 2)
                        }
                    }
                    .overlay(alignment: .leading) {
                        if selected {
                            Capsule().fill(Color.accentColor).frame(width: 3, height: 19).offset(x: -8)
                        }
                    }
                    .accessibilityElement(children: .ignore)
                    .accessibilityAddTraits(selected ? .isSelected : [])
                    .accessibilityLabel("\(row.context), single tap: \(row.single), two taps: \(row.double)")
            }
        }
        .padding(.horizontal, 16).padding(.top, 9).frame(width: 372)
        .fixedSize(horizontal: false, vertical: true)
    }
}
