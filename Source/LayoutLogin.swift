import AppKit
import Carbon
import ServiceManagement

enum LayoutLogin {
    // Registration alone is never evidence that this particular launch is a login.
    static func isLogin(_ event: NSAppleEventDescriptor?) -> Bool {
        guard let event, event.eventID == AEEventID(kAEOpenApplication),
            event.eventClass == AEEventClass(kCoreEventClass)
        else { return false }
        return event.paramDescriptor(forKeyword: AEKeyword(keyAEPropData))?.enumCodeValue
            == OSType(keyAELaunchedAsLogInItem)
            || event.paramDescriptor(forKeyword: AEKeyword(keyAELaunchedAsLogInItem))?.booleanValue == true
    }

    // Use only the local user's single active console record, never tty, SSH
    // or application launch times. Unknown timing leaves restoration manual.
    static func consoleLogin() -> TimeInterval? {
        let user = NSUserName()
        var times = [TimeInterval]()
        setutxent()
        defer { endutxent() }
        func field<T>(_ bytes: inout T) -> String {
            withUnsafeBytes(of: &bytes) { String(decoding: $0.prefix(while: { $0 != 0 }), as: UTF8.self) }
        }
        while let item = getutxent() {
            var record = item.pointee
            guard record.ut_type == USER_PROCESS, field(&record.ut_line) == "console",
                field(&record.ut_user) == user
            else { continue }
            let t = TimeInterval(record.ut_tv.tv_sec) + TimeInterval(record.ut_tv.tv_usec) / 1_000_000
            times.append(t)
        }
        return times.count == 1 ? times.first : nil
    }

    static func start(login: TimeInterval?, wall: TimeInterval, now: TimeInterval) -> TimeInterval? {
        guard let login, login.isFinite, login > 0, wall.isFinite, wall >= login, now.isFinite else {
            return nil
        }
        let elapsed = wall - login
        guard elapsed.isFinite else { return nil }
        return now - elapsed
    }

    static var registered: Bool { SMAppService.mainApp.status == .enabled }
    static var needsApproval: Bool { SMAppService.mainApp.status == .requiresApproval }

    static var installed: Bool {
        let expected = home.appendingPathComponent("Applications/ND01 Workspaces.app", isDirectory: true)
        return Bundle.main.bundleURL.standardizedFileURL.path == expected.path
            && expected.resolvingSymlinksInPath().path == expected.path
            && Bundle.main.bundleIdentifier == "local.nd01.workspaces.pro"
    }

    static var state: String { describe(SMAppService.mainApp.status) }

    static func describe(_ status: SMAppService.Status) -> String {
        switch status {
        case .enabled: return "Enabled"
        case .requiresApproval: return "Approval needed in System Settings"
        case .notRegistered: return "Off"
        default: return "Unavailable"
        }
    }

    enum Failure: Error { case wrongBundle, unavailable }

    static func setEnabled(_ enabled: Bool) throws {
        guard installed else { throw Failure.wrongBundle }
        let service = SMAppService.mainApp
        if enabled {
            if !registered && !needsApproval { try service.register() }
            guard registered || needsApproval else { throw Failure.unavailable }
        } else if registered || needsApproval {
            try service.unregister()
            guard service.status == .notRegistered else { throw Failure.unavailable }
        }
    }

    static func settings() { SMAppService.openSystemSettingsLoginItems() }
}

extension LayoutLogin {
    static func commit(_ draft: LayoutPlan, replacing old: LayoutPlan) throws {
        try store(draft, replacing: old, at: LayoutPlan.file, enabled: registered, change: setEnabled)
    }

    // Refuse stale edits and never overwrite a newer plan when rolling back a
    // failed service change. The login service is not touched for plain edits.
    static func store(
        _ draft: LayoutPlan, replacing old: LayoutPlan, at file: URL, enabled: Bool,
        change: (Bool) throws -> Void
    ) throws {
        guard try LayoutPlan.load(from: file) == old else { throw LayoutPlan.PlanError.invalid }
        let existed = FileManager.default.fileExists(atPath: file.path)
        try draft.save(to: file)
        do {
            if draft.restoreAtLogin != old.restoreAtLogin || (draft.restoreAtLogin && !enabled) {
                try change(draft.restoreAtLogin)
            }
        } catch {
            if try LayoutPlan.load(from: file) == draft {
                if existed { try old.save(to: file) } else { try FileManager.default.removeItem(at: file) }
            }
            throw error
        }
    }

    static func configure(_ enabled: Bool) -> Bool {
        guard installed, unlockedConsole() else {
            print("Use only the installed app in an unlocked user session.")
            return false
        }
        do {
            let old = try LayoutPlan.load()
            var updated = old
            updated.restoreAtLogin = enabled
            if old.restoreAtLogin == enabled {
                try setEnabled(enabled)
            } else {
                try commit(updated, replacing: old)
            }
            print("ND01 login item ·", state)
            return enabled ? registered : !registered && !needsApproval
        } catch {
            print("Unable to change the ND01 login item. Review System Settings.")
            return false
        }
    }

    static func report() -> Bool {
        guard installed, let plan = try? LayoutPlan.load() else {
            print("Check the installed copy and the local layout file.")
            return false
        }
        print("Login item:", state, "Restore requested:", plan.restoreAtLogin)
        print(
            "Rules:", plan.rules.count, "Reopen:", plan.rules.filter(\.atLogin).count,
            "New windows:", plan.rules.filter(\.onCreate).count,
            "Drag:", plan.rules.filter(\.dragEnabled).count)
        guard let context = LayoutAccess.Context.read() else {
            print("Waiting for the original six desktops on the unlocked built-in display.")
            return false
        }
        for line in counts(plan, in: context.work, observe: { LayoutAccess.observe($0, context) }) {
            print(line)
        }
        return !needsApproval && registered == plan.restoreAtLogin
    }

    static func counts(
        _ plan: LayoutPlan, in area: CGRect, observe: (LayoutRule) -> LayoutObservation
    ) -> [String] {
        Role.allCases.map { role in
            let rules = plan.rules.filter { $0.role == role }
            var open = 0
            var matching = 0
            var blocked = 0
            var excluded = 0
            for rule in rules {
                switch observe(rule) {
                case .absent, .noWindow: break
                case .blocked: blocked += 1
                case .excluded: excluded += 1
                case .found(let window):
                    open += 1
                    if window.desktop == rule.desktop,
                        let frame = rule.pane.frame(in: area, role: role),
                        window.fits(frame)
                    {
                        matching += 1
                    }
                }
            }
            return
                "\(role.label) · matched \(matching) open \(open) unresolved \(blocked) excluded \(excluded) rules \(rules.count)"
        }
    }
}
