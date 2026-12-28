import AppKit
import Carbon.HIToolbox

#if STANDARD_F3
    // A transient confirmation for empty desktops. It never identifies a Space,
    // takes focus, accepts input or survives the next desktop change.
    final class SwitchLabel {
        private var panel: NSPanel?
        private(set) var enabled = true
        private var generation = 0

        static func roleForDisplay(enabled: Bool, ready: Bool, requested: Role?, confirmed: Role?) -> Role? {
            guard enabled, ready, let requested, requested == confirmed else { return nil }
            return requested
        }

        func toggle() {
            enabled.toggle()
            dismiss()
        }

        func dismiss() {
            generation += 1
            panel?.orderOut(nil)
            panel = nil
        }

        func present(ready: Bool, requested: Role?, confirmed: Role?) {
            guard
                let role = Self.roleForDisplay(
                    enabled: enabled, ready: ready, requested: requested, confirmed: confirmed),
                unlockedConsole(), let screen = NSScreen.screens.first
            else { return }
            dismiss()
            let stamp = generation
            let field = NSTextField(labelWithString: role.label)
            field.font = .systemFont(ofSize: 23, weight: .semibold)
            field.alignment = .center
            field.textColor = .labelColor
            field.setAccessibilityElement(false)
            field.sizeToFit()
            let safe = screen.visibleFrame
            let width = max(220, ceil(field.frame.width) + 56)
            let height: CGFloat = 62
            let frame = NSRect(
                x: floor(safe.midX - width / 2), y: safe.maxY - height - 48, width: width, height: height)
            guard safe.contains(frame) else { return }
            let badge = NSPanel(
                contentRect: frame, styleMask: [.borderless, .nonactivatingPanel],
                backing: .buffered, defer: false)
            badge.isOpaque = false
            badge.backgroundColor = .clear
            badge.ignoresMouseEvents = true
            badge.hidesOnDeactivate = false
            badge.hasShadow = true
            badge.animationBehavior = .none
            badge.level = .floating
            badge.collectionBehavior = [.moveToActiveSpace, .transient, .ignoresCycle]
            badge.isExcludedFromWindowsMenu = true
            badge.setAccessibilityElement(false)
            let view = NSView(frame: NSRect(origin: .zero, size: frame.size))
            view.wantsLayer = true
            view.layer?.cornerRadius = 16
            view.layer?.backgroundColor = NSColor.windowBackgroundColor.cgColor
            view.layer?.borderColor = NSColor.separatorColor.cgColor
            view.layer?.borderWidth = NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast ? 2 : 1
            field.frame = NSRect(
                x: 0, y: floor((height - field.frame.height) / 2), width: width, height: field.frame.height)
            view.addSubview(field)
            badge.contentView = view
            panel = badge
            badge.orderFrontRegardless()
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.4) { [weak self] in
                guard let self, self.generation == stamp else { return }
                self.dismiss()
            }
        }
    }
#endif

final class Trial: NSObject, NSApplicationDelegate, NSMenuDelegate {
    #if STANDARD_F3
        private let switchLabel = SwitchLabel()
        @objc private func toggleSwitchLabel() { switchLabel.toggle() }
    #endif
    private let setup = Setup.load()
    private var order: [Int] { setup?.ids ?? [] }
    private var resumeWhenActive = false
    private let hotkeys = Hotkeys()
    private let menu = NSMenu()
    private var item: NSStatusItem!
    private var cycle = WorkspaceCycle(input: .f19)
    private var running = false
    private var waiting = false
    private var lastIndex: Int?
    private var observation = Observation()
    private var generation = 0
    private var menuGeneration = 0
    private var retry: Timer?
    private var message = "Preparing the keyboard"
    private var lastSpoken: Role?
    private var presses = 0
    private var term: DispatchSourceSignal?
    private var finishing = false
    private var layouts: LayoutController?
    private var loginLaunch = false

    func applicationWillFinishLaunching(_ notification: Notification) {
        loginLaunch = LayoutLogin.isLogin(NSAppleEventManager.shared().currentAppleEvent)
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        menu.autoenablesItems = false
        menu.delegate = self
        item.menu = menu
        hotkeys.handler = { [weak self] down, backwards in self?.handle(down, reverse: backwards) }
        let center = NSWorkspace.shared.notificationCenter
        center.addObserver(
            self, selector: #selector(changed), name: NSWorkspace.activeSpaceDidChangeNotification, object: nil)
        center.addObserver(self, selector: #selector(wake), name: NSWorkspace.didWakeNotification, object: nil)
        center.addObserver(
            self, selector: #selector(resign), name: NSWorkspace.sessionDidResignActiveNotification, object: nil
        )
        center.addObserver(
            self, selector: #selector(active), name: NSWorkspace.sessionDidBecomeActiveNotification, object: nil
        )
        NotificationCenter.default.addObserver(
            self, selector: #selector(displayChanged),
            name: NSApplication.didChangeScreenParametersNotification, object: nil)
        signal(SIGTERM, SIG_IGN)
        let signalSource = DispatchSource.makeSignalSource(signal: SIGTERM, queue: .main)
        signalSource.setEventHandler { NSApp.terminate(nil) }
        signalSource.resume()
        term = signalSource
        initialRead()
        start()
        if LayoutLogin.installed && !CommandLine.arguments.contains("--check-cycle") {
            let controller = LayoutController()
            layouts = controller
            controller.prepare(
                login: loginLaunch || LayoutLogin.isLogin(NSAppleEventManager.shared().currentAppleEvent)
            ) { [weak self] in
                guard let self else { return false }
                return self.running && self.cycle.ready && self.cycle.pending == nil && !self.finishing
            }
        }
    }

    private func valid(_ snapshot: SpaceSnapshot) -> Bool {
        order.count == 6 && snapshot.ids == order && snapshot.fixed && snapshot.keys == Set(Role.allCases)
            && onlyBuiltInDisplay()
    }

    private func evidence(_ snapshot: SpaceSnapshot, _ index: Int?) -> Evidence {
        Evidence(
            order: snapshot.ids == order && order.count == 6 ? Role.allCases : [],
            activeMatches: index.flatMap(Role.init(rawValue:)).map { [$0] } ?? [],
            singleBuiltInDisplay: onlyBuiltInDisplay(), fixedOrderVerified: snapshot.fixed,
            singleHandlerForBothKeys: running && hotkeys.installed && CGPreflightPostEventAccess(),
            verifiedDirectTargets: snapshot.keys)
    }

    private func initialRead() {
        generation += 1
        cycle.invalidate()
        let snapshot = SpaceSnapshot.read()
        let ticket = cycle.beginRead()
        lastIndex = snapshot.activeSlot
        _ = cycle.settle(ticket, with: evidence(snapshot, snapshot.activeSlot))
        if running && cycle.confirmed == nil { message = "Choose the current role in this menu" }
        update()
    }

    @objc private func start() {
        guard !running, !finishing else { return }
        let snapshot = SpaceSnapshot.read()
        guard unlockedConsole() else {
            message = "Paused · unlock this Mac before starting F3"
            update()
            return
        }
        guard let setup, valid(snapshot) else {
            message = "Paused · check setup, six desktops, display and shortcuts"
            update()
            return
        }
        guard CGPreflightPostEventAccess() else {
            message = "Allow keyboard control, then quit and reopen if needed"
            waiting = true
            update()
            if retry == nil {
                retry = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] timer in
                    guard let self, self.waiting else {
                        timer.invalidate()
                        return
                    }
                    if CGPreflightPostEventAccess() {
                        timer.invalidate()
                        self.retry = nil
                        self.start()
                    }
                }
                retry?.tolerance = 0.5
                _ = CGRequestPostEventAccess()
            }
            return
        }
        waiting = false
        retry?.invalidate()
        retry = nil
        guard KeyboardMap.current() == setup.original else {
            message = "Paused · keyboard mapping differs from the baseline"
            update()
            return
        }
        guard hotkeys.install() else {
            message = "Paused · shortcut unavailable"
            update()
            return
        }
        guard KeyboardMap.change(from: setup.original, to: KeyboardMap.trial, baseline: setup.original) else {
            hotkeys.remove()
            if KeyboardMap.current() == KeyboardMap.trial { _ = KeyboardMap.restore(setup.original) }
            message = "Paused · could not verify built-in F3"
            update()
            return
        }
        running = true
        message = "F3 next  ·  Shift-F3 previous"
        initialRead()
        layouts?.resume()
    }

    @discardableResult private func stop() -> Bool {
        layouts?.pause()
        #if STANDARD_F3
            switchLabel.dismiss()
        #endif
        waiting = false
        retry?.invalidate()
        retry = nil
        generation += 1
        if running && setup.map({ KeyboardMap.restore($0.original) }) != true {
            cycle.invalidate()
            message = "Mapping changed · inspect before restoring F3"
            update()
            return false
        }
        running = false
        hotkeys.remove()
        cycle.up(.f19)
        cycle.invalidate()
        message = "Trial paused · original F3 restored"
        update()
        return true
    }

    @objc private func pauseTrial() { if stop() { initialRead() } }
    @objc private func resign() {
        resumeWhenActive = running
        if running { _ = stop() }
    }

    @objc private func active() {
        if resumeWhenActive {
            resumeWhenActive = false
            start()
        } else if running {
            changed()
        }
    }
    @objc private func quit() { NSApp.terminate(nil) }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        if running && KeyboardMap.current() == KeyboardMap.trial, !stop() { return .terminateCancel }
        return .terminateNow
    }

    func applicationWillTerminate(_ notification: Notification) {
        finishing = true
        layouts?.shutdown()
        layouts = nil
        if running { _ = stop() }
        hotkeys.remove()
        try? FileManager.default.removeItem(at: statusFile)
    }

    private func unknown(_ reason: String) {
        #if STANDARD_F3
            switchLabel.dismiss()
        #endif
        generation += 1
        let snapshot = SpaceSnapshot.read()
        cycle.invalidate()
        lastIndex = snapshot.activeSlot
        let ticket = cycle.beginRead()
        _ = cycle.settle(ticket, with: evidence(snapshot, nil))
        message = reason
        update()
    }

    @objc private func wake() {
        if running && KeyboardMap.current() != KeyboardMap.trial {
            running = false
            hotkeys.remove()
            layouts?.pause()
            message = "Paused · keyboard changed after wake"
        }
        if running { changed() } else { initialRead() }
    }

    @objc private func displayChanged() {
        guard running else { return }
        if !valid(SpaceSnapshot.read()) {
            unknown("Paused · check the display and desktop order")
        } else {
            changed()
        }
    }

    private func handle(_ down: Bool, reverse: Bool) {
        guard running else { return }
        if !down {
            cycle.up(.f19)
            return
        }
        if layouts?.interruptTransfer() == true { return }
        let snapshot = SpaceSnapshot.read()
        guard unlockedConsole(), CGPreflightPostEventAccess(), valid(snapshot) else {
            unknown("Paused · check keyboard access, desktop order and shortcuts")
            return
        }
        if cycle.pending == nil, lastIndex != snapshot.activeSlot {
            // A swipe or another shortcut arrived before its notification.
            // Discard this press rather than advancing from an old role.
            changed()
            return
        }
        if cycle.pending == nil && !cycle.ready {
            message = "Choose the current role in this menu"
            update()
            return
        }
        let intent = cycle.down(.f19, reverse ? .shift : .none)
        if let intent { dispatch(intent) }
    }

    private func dispatch(_ intent: Intent) {
        guard running, unlockedConsole(), cycle.pending == intent, valid(SpaceSnapshot.read()),
            KeyboardMap.current() == KeyboardMap.trial,
            CGPreflightPostEventAccess(), hotkeys.installed
        else {
            unknown("Switch paused · verify the current desktop")
            return
        }
        presses += 1
        message = "Requested " + intent.target.label
        update()
        guard sendNumberedShortcut(intent.target) else {
            unknown("Keyboard access needed")
            return
        }
        // Start the observation immediately, including when the notification is missing.
        changed()
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) { [weak self] in
            guard let self, self.cycle.pending == intent else { return }
            self.unknown("No confirmed switch · choose the current role")
        }
    }

    @objc private func changed() {
        #if STANDARD_F3
            switchLabel.dismiss()
        #endif
        generation += 1
        menu.cancelTracking()
        let stamp = generation
        let ticket = cycle.beginRead()
        observation = Observation()
        update()
        sample(ticket: ticket, generation: stamp, round: 0)
    }

    // Repeated notifications supersede older reads. A stable, unchanged role is
    // valid for an unsolicited event. Never confuse it with a successful jump.
    private func sample(ticket: Int, generation stamp: Int, round: Int) {
        DispatchQueue.main.asyncAfter(deadline: .now() + (round == 0 ? 0.10 : 0.14)) { [weak self] in
            guard let self, self.generation == stamp else { return }
            let snapshot = SpaceSnapshot.read()
            guard self.valid(snapshot) else {
                self.unknown("Paused · the original six-desktop order is unavailable")
                return
            }
            let last = round >= 11
            let expected = self.cycle.pending?.target
            if let slot = self.observation.sample(snapshot.activeSlot, expected: expected, last: last) {
                self.lastIndex = slot
                let evidence = self.evidence(snapshot, slot)
                let next = self.cycle.settle(ticket, with: evidence)
                if let next {
                    self.dispatch(next)
                    return
                }
                if let expected, expected.rawValue != slot {
                    // Keep the verified label, discard the queue and require
                    // confirmation before issuing another shortcut.
                    self.message = "Switch missed · confirm the current role"
                } else if self.running {
                    self.message =
                        self.cycle.ready
                        ? "F3 next  ·  Shift-F3 previous" : "Check keyboard access and shortcuts"
                }
                self.update(announce: true)
                #if STANDARD_F3
                    self.switchLabel.present(
                        ready: self.running && self.cycle.ready, requested: expected,
                        confirmed: self.cycle.confirmed)
                #endif
            } else if !last {
                self.sample(ticket: ticket, generation: stamp, round: round + 1)
            } else {
                self.unknown("Choose the current role in this menu")
            }
        }
    }

    private func update(announce: Bool = false) {
        guard let button = item?.button else { return }
        if running, cycle.ready, cycle.pending == nil { layouts?.resumeWatching() }
        let title = cycle.label
        let spoken =
            cycle.confirmed.map { role in
                let name = role.label.split(separator: " ", maxSplits: 2).last.map(String.init) ?? ""
                return "Workspace \(role.rawValue) of 6, \(name), active."
            } ?? title
        button.title = title + (running ? "" : " · " + (waiting ? "Allow F3" : "Paused"))
        button.toolTip = message
        button.setAccessibilityLabel(spoken)
        button.setAccessibilityHelp(message)
        if announce && cycle.confirmed != nil && cycle.confirmed != lastSpoken {
            NSAccessibility.post(
                element: button, notification: .announcementRequested,
                userInfo: [.announcement: spoken, .priority: NSAccessibilityPriorityLevel.medium.rawValue])
        }
        if let confirmed = cycle.confirmed { lastSpoken = confirmed }
        let record: Record = [
            "pid": ProcessInfo.processInfo.processIdentifier, "running": running,
            "keyPairRegistered": hotkeys.installed, "canPost": CGPreflightPostEventAccess(),
            "label": title, "state": message, "requests": presses, "ready": cycle.ready,
            "builtInOnly": onlyBuiltInDisplay(), "menuVisible": item.isVisible,
        ]
        if let data = try? JSONSerialization.data(
            withJSONObject: record, options: [.sortedKeys, .prettyPrinted])
        {
            try? data.write(to: statusFile, options: .atomic)
        }
    }

    @discardableResult private func add(_ text: String, _ action: Selector? = nil) -> NSMenuItem {
        let option = NSMenuItem(title: text, action: action, keyEquivalent: "")
        option.target = self
        option.isEnabled = action != nil
        menu.addItem(option)
        return option
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        guard self.menu == menu else { return }
        menu.removeAllItems()
        menuGeneration = generation
        add(message)
        add("Control ↑  ·  Mission Control")
        if waiting {
            add("Already allowed? Quit and reopen this app.")
            add("Allow keyboard control…", #selector(permission))
        } else if !running {
            add("Start F3 trial", #selector(start))
        }
        menu.addItem(.separator())
        if let layouts {
            layouts.addItems(to: menu, running: running)
            menu.addItem(.separator())
        }
        add("Confirm the current role without switching")
        for role in Role.allCases {
            let option = add(role.label, #selector(confirm(_:)))
            option.tag = role.rawValue
            option.state = cycle.confirmed == role ? .on : .off
            option.isEnabled =
                cycle.confirmation != nil && cycle.pending == nil
                && (cycle.confirmed == nil || cycle.confirmed == role)
        }
        menu.addItem(.separator())
        #if STANDARD_F3
            let feedback = add("Show a brief switch label", #selector(toggleSwitchLabel))
            feedback.state = switchLabel.enabled ? .on : .off
        #endif
        if running { add("Pause and restore original F3", #selector(pauseTrial)) }
        add(running ? "Quit and restore original F3" : "Quit ND01 Workspaces", #selector(quit))
    }

    @objc private func confirm(_ sender: NSMenuItem) {
        guard menuGeneration == generation, cycle.pending == nil, let ticket = cycle.confirmation,
            let role = Role(rawValue: sender.tag)
        else { return }
        generation += 1
        let snapshot = SpaceSnapshot.read()
        if !valid(snapshot) {
            unknown("Paused · check desktop order and shortcuts")
            return
        }
        let observed = snapshot.activeSlot.flatMap(Role.init(rawValue:))
        if cycle.confirm(role, for: ticket, observed: observed) {
            lastIndex = snapshot.activeSlot
            message =
                cycle.ready
                ? "Confirmed · F3 next  ·  Shift-F3 previous"
                : (waiting
                    ? "Allow keyboard control to start F3" : "Label only · check shortcuts and desktop order")
            update(announce: true)
        } else {
            unknown("Live desktop differs · check the current role and confirm again")
        }
    }

    @objc private func permission() {
        if CGPreflightPostEventAccess() {
            start()
            return
        }
        _ = CGRequestPostEventAccess()
        if let url = URL(
            string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")
        {
            NSWorkspace.shared.open(url)
        }
    }
}
