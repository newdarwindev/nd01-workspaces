// Optional, explicit setup stages. The standard app has no Accessibility UI driver.
// Use only the named controls on a single display. Never change a private preference,
// accept a security prompt, move a window or send arbitrary keys.
import AppKit
import ApplicationServices
import Carbon.HIToolbox

enum GuideStage: String {
    case access = "--guide-access"
    case order = "--guide-order"
    case spaces = "--guide-spaces"
    case keys = "--guide-shortcuts"
    init?(_ options: [String]) {
        guard options.count == 1, let first = options.first else { return nil }
        self.init(rawValue: first)
    }
}

struct GuideOriginal: Codable {
    let original: Int
    let ordinary: [Int]
    let fullScreen: [Int]
    let fixed: Bool
    let numbers: [Int]

    func agrees(with ids: [Int], fullScreen other: [Int], current: Int?) -> Bool {
        original == KeyboardMap.f16 && ordinary.count == 1 && ordinary.first == ids.first
            && ids.first == current && (1...6).contains(ids.count) && fullScreen == other
            && Set(ids + other).count == ids.count + other.count && (ids + other).allSatisfy { $0 > 0 }
    }
    static func growth(from before: [Int], to after: [Int]) -> Bool {
        !before.isEmpty && after.count == before.count + 1 && after.count <= 6
            && after.starts(with: before) && Set(after).count == after.count
            && after.allSatisfy { $0 > 0 }
    }
}

enum Guide {
    static let folder = support.appendingPathComponent("Guided", isDirectory: true)
    static let originalFile = folder.appendingPathComponent("before.json")
    static var report = [String]()
    static var reportFile = folder.appendingPathComponent("setup.txt")
    static var safe: Bool {
        unlockedConsole() && onlyBuiltInDisplay() && AXIsProcessTrusted()
            && CGPreflightPostEventAccess() && UserDefaults.standard.bool(forKey: "com.apple.keyboard.fnState")
    }

    static func mark(_ line: String) {
        report.append(line)
        let data = Data((report.joined(separator: "\n") + "\n").utf8)
        try? data.write(to: reportFile, options: .atomic)
        print(line)
    }
    static func pause(_ seconds: TimeInterval) {
        RunLoop.main.run(until: Date(timeIntervalSinceNow: seconds))
    }
    static func wait(_ seconds: TimeInterval, _ check: () -> Bool) -> Bool {
        let until = ProcessInfo.processInfo.systemUptime + seconds
        repeat {
            if check() { return true }
            pause(0.25)
        } while ProcessInfo.processInfo.systemUptime < until && unlockedConsole()
        return false
    }
    static func fullScreenIDs() -> [Int]? {
        LiveSpace.managedRows()?.filter { ($0["type"] as? Int) == 4 }
            .compactMap { $0["ManagedSpaceID"] as? Int }
    }
    static func origin() -> GuideOriginal? {
        guard let data = try? Data(contentsOf: originalFile) else { return nil }
        return try? JSONDecoder().decode(GuideOriginal.self, from: data)
    }
    static func desktops() -> [Int]? {
        guard safe, let base = origin(), let live = LiveSpace.read(), let apps = fullScreenIDs(),
            base.agrees(with: live.ids, fullScreen: apps, current: live.current)
        else { return nil }
        return live.ids
    }
    static func begin(_ stage: GuideStage) -> Bool {
        guard unlockedConsole(), onlyBuiltInDisplay(), KeyboardMap.current() == KeyboardMap.f16,
            UserDefaults.standard.bool(forKey: "com.apple.keyboard.fnState"),
            let live = LiveSpace.read(), let full = fullScreenIDs(),
            live.current == live.ids.first, !live.ids.isEmpty
        else { return false }
        if FileManager.default.fileExists(atPath: setupFile.path) {
            guard stage == .access, let saved = Setup.load(), saved.original == KeyboardMap.f16,
                saved.ids == live.ids, origin() != nil
            else { return false }
        }
        if !FileManager.default.fileExists(atPath: originalFile.path) {
            let state = SpaceSnapshot.read()
            guard live.ids.count == 1, state.ids == live.ids else { return false }
            let base = GuideOriginal(
                original: KeyboardMap.f16, ordinary: live.ids, fullScreen: full,
                fixed: state.fixed, numbers: state.keys.map { $0.rawValue }.sorted())
            do {
                try JSONEncoder().encode(base).write(to: originalFile, options: .withoutOverwriting)
            } catch { return false }
        }
        guard let original = origin(), original.agrees(with: live.ids, fullScreen: full, current: live.current)
        else { return false }
        mark("Baseline checked. Ordinary \(live.ids.count), full-screen \(full.count). F16 unchanged.")
        return true
    }
    static func perform(_ stage: GuideStage) -> Bool {
        umask(0o077)
        do {
            try FileManager.default.createDirectory(
                at: folder, withIntermediateDirectories: true,
                attributes: [.posixPermissions: 0o700])
        } catch { return false }
        reportFile = folder.appendingPathComponent(String(stage.rawValue.dropFirst(2)) + ".txt")
        mark("Checking \(stage.rawValue) at \(Date())")
        guard begin(stage) else {
            mark("Stopped. Check the original desktop, display, keyboard and baseline.")
            return false
        }
        if stage == .access {
            if !AXIsProcessTrusted() {
                mark("Waiting for local macOS Accessibility approval for this installed app.")
                let option = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
                _ = AXIsProcessTrustedWithOptions([option: true] as CFDictionary)
            }
            let trusted = wait(180) { AXIsProcessTrusted() }
            if trusted && !CGPreflightPostEventAccess() { _ = CGRequestPostEventAccess() }
            let ready = trusted && wait(40) { safe }
            mark(ready ? "PASS permission readback" : "Waiting. Check the installed app in System Settings.")
            return ready
        }
        guard desktops() != nil else {
            mark("Stopped before UI actions.")
            return false
        }
        let ok: Bool
        switch stage {
        case .access: return false
        case .order: ok = fixedOrder()
        case .spaces: ok = addDesktops()
        case .keys: ok = enableShortcuts()
        }
        let success = ok && desktops() != nil && KeyboardMap.current() == KeyboardMap.f16
        mark(success ? "PASS \(stage.rawValue)" : "Stopped. Review the current stage before continuing.")
        return success
    }
}

// The only controls we will press are identified by role and an exact, local
// system label. Diagnostics contain counts and outcomes, never UI text.
private struct Control {
    let ref: AXUIElement
    init(_ ref: AXUIElement) { self.ref = ref }
    func read(_ key: String) -> AnyObject? {
        var data: CFTypeRef?
        guard AXUIElementCopyAttributeValue(ref, key as CFString, &data) == .success else { return nil }
        return data
    }
    func belongs(to pid: pid_t) -> Bool {
        var owner: pid_t = 0
        return AXUIElementGetPid(ref, &owner) == .success && owner == pid
    }
    func related(_ key: String) -> Control? {
        guard let obj = read(key), CFGetTypeID(obj) == AXUIElementGetTypeID() else { return nil }
        return Control(obj as! AXUIElement)
    }
    func text(_ key: String) -> String { read(key) as? String ?? "" }
    var role: String { text("AXRole") }
    var flag: Bool? { (read("AXValue") as? NSNumber)?.boolValue }
    func elements(_ key: String) -> [Control] {
        ((read(key) as? [AXUIElement]) ?? []).map(Control.init)
    }
    var children: [Control] { elements("AXChildren") }
    func nodes(_ depth: Int = 25, limit: Int = 850) -> [Control] {
        var out = [Control]()
        func walk(_ node: Control, _ remaining: Int) {
            guard out.count < limit else { return }
            out.append(node)
            guard remaining > 0,
                ![
                    "AXTextField", "AXTextArea", "AXSecureTextField", "AXWebArea",
                    "AXMenuBar", "AXImage", "AXStaticText",
                ].contains(node.role)
            else { return }
            for child in node.children { walk(child, remaining - 1) }
        }
        walk(self, depth)
        return out
    }
    func matches(_ test: (String) -> Bool) -> Bool {
        for key in ["AXIdentifier", "AXTitle", "AXDescription", "AXHelp"] {
            if test(Guide.clean(text(key))) { return true }
        }
        if role == "AXStaticText" && test(Guide.clean(text("AXValue"))) { return true }
        return false
    }
    func press(_ action: String = "AXPress") -> Bool {
        guard Guide.desktops() != nil, (read("AXEnabled") as? Bool) != false else { return false }
        return AXUIElementPerformAction(ref, action as CFString) == .success
    }
    var toggle: Bool { ["AXCheckBox", "AXSwitch"].contains(role) }
    func selectRow() -> Bool {
        guard role == "AXRow", Guide.desktops() != nil else { return false }
        if read("AXSelected") as? Bool == true { return true }
        return AXUIElementSetAttributeValue(ref, "AXSelected" as CFString, kCFBooleanTrue) == .success
            || press()
    }
    static func only(_ choices: [Control]) -> Control? {
        var found: Control?
        for one in choices {
            if let found, !CFEqual(one.ref, found.ref) { return nil }
            found = one
        }
        return found
    }
    static func matchToggle(_ nodes: [Control], _ label: (String) -> Bool) -> Control? {
        let toggles = nodes.filter { $0.toggle }
        let direct = toggles.filter {
            $0.matches(label) || $0.related("AXTitleUIElement")?.matches(label) == true
        }
        if !direct.isEmpty { return only(direct) }
        let labels = nodes.filter { $0.role == "AXStaticText" && $0.matches(label) }
        let linked = labels.flatMap { $0.elements("AXServesAsTitleForUIElements") }.filter { $0.toggle }
        if !linked.isEmpty { return only(linked) }
        var found = [Control]()
        for row in nodes where ["AXRow", "AXGroup", "AXCell"].contains(row.role) {
            let group = row.nodes(4, limit: 40)
            let choices = group.filter { $0.toggle }
            guard choices.count == 1, group.count < 40,
                group.contains(where: { $0.role == "AXStaticText" && $0.matches(label) })
            else { continue }
            found.append(choices[0])
        }
        return only(found)
    }
}

extension Guide {
    static func clean(_ text: String) -> String {
        text.lowercased().replacingOccurrences(of: "…", with: "")
            .replacingOccurrences(of: "...", with: "").split(whereSeparator: { $0.isWhitespace })
            .joined(separator: " ").trimmingCharacters(in: CharacterSet(charactersIn: " .:"))
    }

    static func addLabel(_ s: String) -> Bool {
        ["mc.spaces.add", "add desktop", "add a desktop", "добавить рабочий стол"].contains(s)
    }

    // Newer versions of macOS put Mission Control in WindowManager. Legacy
    // versions use the Dock. Only accessibility elements owned by either
    // Apple process can be considered, even when looking up a point.
    static let overviewOwners = ["com.apple.WindowManager", "com.apple.dock"]
    static func systemOwner(_ id: String, _ path: String) -> Bool {
        let roots = ["/System/Library/CoreServices/WindowManager.app", "/System/Library/CoreServices/Dock.app"]
        return zip(overviewOwners, roots).contains { $0 == id && $1 == path }
    }
    private static func owners() -> [NSRunningApplication] {
        overviewOwners.flatMap { name in
            NSRunningApplication.runningApplications(withBundleIdentifier: name)
                .filter { systemOwner(name, $0.bundleURL?.path ?? "") }
        }
    }
    private static func overviewVisible() -> Bool {
        guard
            let windows = CGWindowListCopyWindowInfo(
                [.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [Record]
        else { return false }
        return owners().contains { app in
            let layers = windows.filter {
                $0[kCGWindowOwnerPID as String] as? Int32 == app.processIdentifier
            }.compactMap { $0[kCGWindowLayer as String] as? Int }
            return layers.contains(14) && layers.contains(19)
        }
    }
    private static func addButton(_ element: Control, _ pid: pid_t) -> Bool {
        guard element.role == "AXButton", element.belongs(to: pid) else { return false }
        if element.matches(addLabel) { return true }
        return element.children.contains {
            ["AXStaticText", "AXImage"].contains($0.role) && $0.matches(addLabel)
        }
    }
    private static func addControl() -> Control? {
        var candidates = [Control]()
        for app in owners() {
            let root = Control(AXUIElementCreateApplication(app.processIdentifier))
            let nodes = root.nodes(12, limit: 520)
            candidates += nodes.filter { addButton($0, app.processIdentifier) }
        }
        guard candidates.isEmpty else { return Control.only(candidates) }
        guard overviewVisible() else { return nil }
        // A collapsed Spaces bar can expose the named AX button only by
        // hit-testing. Never click coordinates. Require the same owner, role
        // and add label, and perform AXPress on the verified element.
        let bounds = CGDisplayBounds(CGMainDisplayID())
        for app in owners() {
            let ax = AXUIElementCreateApplication(app.processIdentifier)
            for x in [26, 48, 70, 94] {
                for y in [24, 42, 66, 90] {
                    var hit: AXUIElement?
                    guard
                        AXUIElementCopyElementAtPosition(
                            ax, Float(bounds.maxX) - Float(x), Float(bounds.minY) + Float(y), &hit
                        ) == .success, let hit
                    else { continue }
                    var node: Control? = Control(hit)
                    for _ in 0..<4 {
                        guard let item = node, item.belongs(to: app.processIdentifier) else { break }
                        if addButton(item, app.processIdentifier) {
                            candidates.append(item)
                            break
                        }
                        node = item.related("AXParent")
                    }
                }
            }
        }
        return Control.only(candidates)
    }
    private static func describeOverview() {
        for app in owners() {
            let root = Control(AXUIElementCreateApplication(app.processIdentifier))
            let nodes = root.nodes(12, limit: 520)
            let controls = nodes.filter { $0.role == "AXButton" }
            let named = nodes.filter { $0.matches(addLabel) }.map { $0.role }
            mark(
                "Overview service \(app.bundleIdentifier ?? "unknown"), nodes \(nodes.count), buttons \(controls.count), matched roles \(named)."
            )
        }
    }

    static func addDesktops() -> Bool {
        guard SpaceSnapshot.read().fixed, var prior = desktops() else { return false }
        if prior.count == 6 { return true }
        let launcher = URL(fileURLWithPath: "/System/Applications/Mission Control.app")
        guard Bundle(url: launcher)?.bundleIdentifier == "com.apple.exposelauncher", !owners().isEmpty
        else { return false }
        let opened = !overviewVisible() && addControl() == nil
        if opened && !NSWorkspace.shared.open(launcher) { return false }
        defer {
            if opened && safe && (overviewVisible() || addControl() != nil) {
                _ = NSWorkspace.shared.open(launcher)
                pause(0.90)
            }
        }
        guard wait(6, { addControl() != nil }) else {
            mark("Add Desktop button unavailable.")
            describeOverview()
            return false
        }
        pause(0.45)
        while prior.count < 6 {
            guard let plus = addControl(), desktops() == prior, SpaceSnapshot.read().fixed,
                KeyboardMap.current() == KeyboardMap.f16, plus.press()
            else {
                mark("Stopped before adding a desktop.")
                describeOverview()
                return false
            }
            guard wait(4, { desktops()?.count == prior.count + 1 }), let next = desktops(),
                GuideOriginal.growth(from: prior, to: next)
            else {
                mark("Unexpected desktop count or order.")
                return false
            }
            mark("Ordinary desktops \(next.count). Full-screen IDs and original desktop unchanged.")
            prior = next
            pause(0.45)
        }
        return desktops()?.count == 6
    }
}

extension Guide {
    static func orderLabel(_ s: String) -> Bool {
        [
            "automatically rearrange spaces based on most recent use",
            "менять расположение рабочих пространств spaces в зависимости от недавнего использования",
            "change automatically rearrange spaces",
            "изменить настройку автоматического расположения рабочих пространств spaces",
            "mru-spaces",
        ].contains(s)
    }
    static func numberLabel(_ s: String, _ n: Int) -> Bool {
        (1...6).contains(n)
            && [
                "switch to desktop \(n)", "switch to space \(n)", "перейти на рабочий стол \(n)",
            ].contains(s)
    }
    static func isMission(_ s: String) -> Bool {
        ["mission control", "expose and spaces shortcuts", "сочетания клавиш для mission control"].contains(s)
    }

    private static func settingsRoot() -> Control? {
        guard let app = NSWorkspace.shared.frontmostApplication,
            app.bundleIdentifier == "com.apple.systempreferences"
        else { return nil }
        let ax = Control(AXUIElementCreateApplication(app.processIdentifier))
        guard let window = ax.elements("AXWindows").first else { return nil }
        return window
    }
    private static func settingsNodes() -> [Control] {
        guard let window = settingsRoot() else { return [] }
        if let dialog = window.children.first(where: { $0.role == "AXSheet" }) {
            return dialog.nodes()
        }
        return window.nodes()
    }
    private static func showSettings(keyboard: Bool) -> Bool {
        let name = keyboard ? "com.apple.Keyboard-Settings.extension" : "com.apple.Desktop-Settings.extension"
        guard let url = URL(string: "x-apple.systempreferences:" + name),
            desktops() != nil, NSWorkspace.shared.open(url),
            wait(8, { settingsRoot() != nil })
        else { return false }
        pause(1)
        return true
    }
    private static func describe(_ nodes: [Control]) {
        let categories = ["AXButton", "AXSheet", "AXTable", "AXRow", "AXDisclosureTriangle", "AXOutline"]
        let counts = categories.map { name in "\(name) \(nodes.filter { $0.role == name }.count)" }
        let matches = nodes.filter { $0.matches(isMission) }.map { $0.role }
        let numbers = nodes.filter { $0.matches { numberLabel($0, 1) } }.map { $0.role }
        let orders = nodes.filter { $0.matches(orderLabel) }.map { $0.role }
        mark("Controls \(counts.joined(separator: ", ")). Toggles \(nodes.filter { $0.toggle }.count).")
        mark("Matching roles for Mission Control \(matches), first shortcut \(numbers), order \(orders).")
    }
    static func fixedOrder() -> Bool {
        if SpaceSnapshot.read().fixed { return true }
        guard showSettings(keyboard: false) else { return false }
        var button: Control?
        guard
            wait(
                6,
                {
                    button = Control.matchToggle(settingsNodes(), orderLabel)
                    return button != nil
                }), let button, button.flag == true, settingsRoot() != nil,
            !SpaceSnapshot.read().fixed, button.press()
        else {
            describe(settingsNodes())
            return SpaceSnapshot.read().fixed
        }
        return wait(6, { SpaceSnapshot.read().fixed })
    }
    private static func shortcutsButton(_ node: Control) -> Bool {
        node.role == "AXButton" && node.matches { ["keyboard shortcuts", "сочетания клавиш"].contains($0) }
    }
    private static func showShortcuts() -> Bool {
        guard showSettings(keyboard: true) else { return false }
        var nodes = [Control]()
        guard
            wait(
                6,
                {
                    nodes = settingsNodes()
                    return nodes.contains(where: shortcutsButton)
                        || nodes.contains(where: { $0.matches(isMission) })
                })
        else {
            describe(nodes)
            return false
        }
        if let shortcut = Control.only(nodes.filter(shortcutsButton)) {
            guard shortcut.press() else { return false }
            pause(0.8)
        }
        guard
            wait(
                6,
                {
                    nodes = settingsNodes()
                    return nodes.contains(where: { $0.matches(isMission) })
                })
        else {
            describe(nodes)
            return false
        }
        if Control.matchToggle(nodes, { numberLabel($0, 1) }) != nil { return true }
        let sideRows = nodes.filter { row in
            guard row.role == "AXRow" else { return false }
            let branch = row.nodes(6, limit: 45)
            return branch.contains { $0.matches(isMission) }
                && !branch.contains { $0.toggle || $0.role == "AXDisclosureTriangle" }
        }
        if let row = Control.only(sideRows) {
            guard row.selectRow() else { return false }
            pause(0.6)
        } else if let button = Control.only(nodes.filter({ $0.role == "AXButton" && $0.matches(isMission) })) {
            guard button.press() else { return false }
            pause(0.6)
        }
        nodes = settingsNodes()
        if Control.matchToggle(nodes, { numberLabel($0, 1) }) != nil { return true }
        let named = nodes.filter { $0.role == "AXDisclosureTriangle" && $0.matches(isMission) }
        let grouped = nodes.filter { $0.role == "AXRow" }.flatMap { row -> [Control] in
            let part = row.nodes(5, limit: 40)
            guard part.contains(where: { $0.matches(isMission) }) else { return [] }
            return part.filter { $0.role == "AXDisclosureTriangle" }
        }
        let choices = !named.isEmpty ? named : grouped
        let triangles = nodes.filter { $0.role == "AXDisclosureTriangle" }
        let scoped = nodes.contains { $0.matches(isMission) } && !sideRows.isEmpty && triangles.count == 1
        if let expand = Control.only(choices.isEmpty && scoped ? triangles : choices),
            expand.flag == false, expand.press()
        {
            pause(0.6)
        }
        if Control.matchToggle(settingsNodes(), { numberLabel($0, 1) }) != nil { return true }
        describe(settingsNodes())
        return false
    }

    static func noConflicts(_ hotkeys: [String: Record]) -> Bool {
        for (key, entry) in hotkeys {
            guard let value = entry["value"] as? Record, let parameters = value["parameters"] as? [Int],
                parameters.count == 3
            else { continue }
            if let code = Int(key), (118...123).contains(code) {
                if parameters[1] != SpaceSnapshot.codes[code - 118] || parameters[2] != 1 << 18 { return false }
            } else if entry["enabled"] as? Bool == true, parameters[2] == 1 << 18,
                SpaceSnapshot.codes.contains(parameters[1])
            {
                return false
            }
        }
        return true
    }
    static func enableShortcuts() -> Bool {
        let snap = SpaceSnapshot.read()
        guard snap.fixed, snap.ids.count == 6, desktops() == snap.ids else { return false }
        if snap.keys.count == 6 { return true }
        let prefs = UserDefaults.standard.persistentDomain(forName: "com.apple.symbolichotkeys")
        guard let hotkeys = prefs?["AppleSymbolicHotKeys"] as? [String: Record],
            noConflicts(hotkeys)
        else {
            mark("Check for a non-default shortcut.")
            return false
        }
        guard showShortcuts() else {
            mark("Check Keyboard Shortcuts in Mission Control.")
            return false
        }
        let nodes = settingsNodes()
        var selected = [Control]()
        for n in 1...6 {
            guard let button = Control.matchToggle(nodes, { numberLabel($0, n) }),
                button.flag != nil, !selected.contains(where: { CFEqual(button.ref, $0.ref) })
            else {
                mark("Check numbered control \(n).")
                describe(nodes)
                return false
            }
            selected.append(button)
        }
        for n in 1...6 {
            let current = settingsNodes()
            guard desktops() == snap.ids, let target = Control.matchToggle(current, { numberLabel($0, n) }),
                let enabled = target.flag
            else { return false }
            if !enabled {
                guard target.press(),
                    wait(
                        3,
                        {
                            target.flag == true
                                || Control.matchToggle(settingsNodes(), { numberLabel($0, n) })?.flag == true
                        })
                else {
                    mark("No confirmation for shortcut \(n).")
                    return false
                }
            }
            mark("Numbered shortcut \(n) checked.")
        }
        let controls = settingsNodes()
        guard (1...6).allSatisfy({ n in Control.matchToggle(controls, { numberLabel($0, n) })?.flag == true }),
            let done = Control.only(
                controls.filter({
                    $0.role == "AXButton" && $0.matches { ["done", "готово"].contains($0) }
                })), done.press()
        else {
            describe(controls)
            return false
        }
        return wait(7, { SpaceSnapshot.read().keys == Set(Role.allCases) })
    }
}

extension Guide {
    static var canCheck: Bool {
        guard safe, handsOff(), let setup = Setup.load(), let base = origin(),
            setup.original == KeyboardMap.f16, KeyboardMap.current() == setup.original,
            base.fullScreen == fullScreenIDs(), desktops() == setup.ids,
            SpaceSnapshot.read().activeSlot == 1
        else { return false }
        return preflight()
    }
    private static func handsOff() -> Bool {
        CGEventSource.flagsState(.hidSystemState)
            .intersection([.maskControl, .maskCommand, .maskAlternate, .maskShift]).isEmpty
            && !CGEventSource.buttonState(.hidSystemState, button: .left)
    }
    private static func observed(_ role: Role, _ setup: Setup, _ full: [Int]) -> Int? {
        guard safe, fullScreenIDs() == full, KeyboardMap.current() == KeyboardMap.trial,
            let data = try? Data(contentsOf: statusFile),
            let status = try? JSONSerialization.jsonObject(with: data) as? Record,
            status["pid"] as? Int32 == getpid(), status["label"] as? String == role.label,
            ["canPost", "running", "keyPairRegistered", "ready", "menuVisible", "builtInOnly"]
                .allSatisfy({ status[$0] as? Bool == true })
        else { return nil }
        let state = SpaceSnapshot.read()
        guard state.ids == setup.ids, state.fixed, state.keys == Set(Role.allCases),
            state.activeSlot == role.rawValue
        else { return nil }
        return status["requests"] as? Int
    }
    private static func postStep(reverse: Bool) -> Bool {
        guard safe, handsOff(), let source = CGEventSource(stateID: .privateState),
            let down = CGEvent(keyboardEventSource: source, virtualKey: CGKeyCode(kVK_F19), keyDown: true),
            let up = CGEvent(keyboardEventSource: source, virtualKey: CGKeyCode(kVK_F19), keyDown: false)
        else { return false }
        down.flags = reverse ? [.maskSecondaryFn, .maskShift] : .maskSecondaryFn
        up.flags = []
        down.post(tap: .cghidEventTap)
        up.post(tap: .cghidEventTap)
        return true
    }
    static let steps: [Direction] = Array(repeating: .forward, count: 6) + [.reverse, .forward]

    static func checkCycle() {
        reportFile = folder.appendingPathComponent("cycle.txt")
        mark("Checking the six ordinary destinations and both wraps at \(Date())")
        guard let base = origin(), let setup = Setup.load(), setup.original == KeyboardMap.f16,
            setup.ids.first == base.ordinary.first, let full = fullScreenIDs(), full == base.fullScreen,
            observed(.mail, setup, full) == 0
        else {
            mark("Stopped before the first press.")
            NSApp.terminate(nil)
            return
        }
        let check = RouteCheck(
            schedule: { delay, next in
                DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: next)
            }, reading: { observed($0, setup, full) }, post: { postStep(reverse: $0 == .reverse) },
            trace: mark,
            finish: { success, lastTarget in
                if success {
                    mark("PASS cycle. Quitting to restore the original mapping.")
                    NSApp.terminate(nil)
                    return
                }
                let snap = SpaceSnapshot.read()
                mark("Stopped. Last live desktop \(snap.activeSlot ?? 0).")
                if let lastTarget, safe, handsOff(), snap.fixed, snap.ids == setup.ids,
                    snap.activeSlot == lastTarget.rawValue, lastTarget != .mail,
                    snap.keys == Set(Role.allCases), fullScreenIDs() == full,
                    KeyboardMap.current() == KeyboardMap.trial, sendNumberedShortcut(.mail)
                {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 1.8) {
                        mark("Origin confirmed \(SpaceSnapshot.read().activeSlot == 1).")
                        NSApp.terminate(nil)
                    }
                } else {
                    NSApp.terminate(nil)
                }
            })
        check.start()
    }
}

// Always return control to AppKit between a press and inspection. A nested
// wait on the main queue can prevent hotkey callbacks from running at all.
struct RouteCheck {
    let schedule: (TimeInterval, @escaping () -> Void) -> Void
    let reading: (Role) -> Int?
    let post: (Direction) -> Bool
    let trace: (String) -> Void
    let finish: (Bool, Role?) -> Void

    func start() {
        step(0, from: .mail)
    }

    private func step(_ index: Int, from current: Role) {
        guard reading(current) == index else {
            trace("Stopped before request \(index+1).")
            finish(false, nil)
            return
        }
        guard index < Guide.steps.count else {
            finish(current == .mail, nil)
            return
        }
        let direction = Guide.steps[index]
        let target = current.step(direction)
        guard post(direction) else {
            trace("Press unavailable.")
            finish(false, nil)
            return
        }
        schedule(1.6) {
            let first = reading(target)
            schedule(0.6) {
                guard first == index + 1, reading(target) == first else {
                    trace("Unconfirmed request \(index+1) to desktop \(target.rawValue).")
                    finish(false, target)
                    return
                }
                trace("Verified \(target.label) on request \(index+1).")
                step(index + 1, from: target)
            }
        }
    }
}
