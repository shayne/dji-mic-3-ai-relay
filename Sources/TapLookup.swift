import AppKit

/// A single gesture owns these read-only checks. No tab selection, button
/// press or shortcut is allowed from the preparation tasks.
struct TapLookup {
    private let meet: Task<(Meet.Windows?, Route), Never>?
    private let sky: Task<(pid_t?, Bool), Never>?

    init(apps: [NSRunningApplication], checkSky: Bool) {
        meet =
            apps.isEmpty
            ? nil
            : Task.detached(priority: .userInitiated) {
                let windows = Meet.windows(apps)
                return (windows, Meet.route(apps))
            }
        sky =
            checkSky
            ? Task.detached(priority: .userInitiated) {
                let app = SkyVoice.visibleApp()
                return (app?.processIdentifier, SkyVoice.hasPanel(in: app))
            } : nil
    }

    // A nonisolated async function keeps browser IPC off the main thread,
    // including paths that don't have a pending double tap.
    static func resolve(
        _ lookup: TapLookup?, apps: [NSRunningApplication], selectHidden: Bool,
        action: Action, trigger: Trigger, mappings: Mappings
    ) async -> (Route, Action) {
        let route: Route
        if let lookup, selectHidden {
            route = await lookup.meetRoute(apps)
        } else {
            route = Meet.route(apps, selectHidden: selectHidden)
        }
        guard !Task.isCancelled, case .codex = route, trigger == .single, mappings.skyWhenOpen else {
            return (route, action)
        }
        let visible: Bool
        if let lookup {
            visible = await lookup.skyVisible()
        } else {
            visible = SkyVoice.panelVisible()
        }
        return (route, mappings.resolve(action, for: trigger, skyVisible: visible))
    }

    private func meetRoute(_ apps: [NSRunningApplication]) async -> Route {
        guard !apps.isEmpty else { return .codex }
        guard let meet else { return Meet.route(apps, selectHidden: true) }
        let (windows, route) = await meet.value
        guard !Task.isCancelled else { return .blocked("Cancelled") }
        // A hidden tab may only be selected after commitment. Recheck
        // eligibility including its exact meeting code before switching.
        if case .hiddenTab = route { return Meet.route(apps, selectHidden: true) }
        guard let windows, windows == Meet.windows(apps) else {
            return Meet.route(apps, selectHidden: true)
        }
        return route
    }

    private func skyVisible() async -> Bool {
        guard let app = SkyVoice.visibleApp() else { return false }
        if let sky {
            let (pid, visible) = await sky.value
            if pid == app.processIdentifier { return visible }
        }
        return SkyVoice.hasPanel(in: app)
    }
}
