import AppKit

final class LayoutController: NSObject {
    private let platform: LayoutPlatform
    private var panels: LayoutPresenting { platform.panels }
    private var watcher: CreationWatching { platform.watcher }

    init(platform: LayoutPlatform = LayoutPlatform()) {
        self.platform = platform
        super.init()
    }
    private var plan = LayoutPlan()
    private var loadFailed = false
    private var ticking = false
    private var current: LayoutRun?
    private var transfer: (index: Int, drag: LayoutDrag)?

    func interruptTransfer() -> Bool {
        guard transfer != nil else { return false }
        cancel()
        return true
    }
    private var timer: Timer?
    private var history: [LayoutUndo] = []
    private var suspended = false
    private var watching = false
    private var enabled = false
    private var routingReady: () -> Bool = { false }
    private var nextAutomatic: [(LayoutRule, LayoutMatch)] = []
    private var summary = ""
    private var nextCheck: TimeInterval = 0

    func prepare(login: Bool, routingReady: @escaping () -> Bool) {
        self.routingReady = routingReady
        enabled = true
        do { plan = try platform.load() } catch {
            loadFailed = true
            summary = "Layout file unreadable · no changes"
            return
        }
        watcher.onCreate = { [weak self] rule, id in self?.created(rule, id) }
        guard login, plan.restoreAtLogin, platform.registered() else {
            resumeWatching()
            return
        }
        guard let start = platform.loginStart() else {
            summary = "Login timing unavailable · use Restore Layout"
            suspended = true
            return
        }
        begin(plan.rules, trigger: .login, started: start)
    }

    func shutdown() {
        transfer?.drag.cancel()
        transfer = nil
        enabled = false
        stopWatching()
        nextAutomatic.removeAll()
        current?.cancel(platform.now())
        timer?.invalidate()
        timer = nil
        current = nil
        panels.close()
    }

    func pause() {
        enabled = false
        if current != nil { cancel() }
        stopWatching()
        nextAutomatic.removeAll()
        panels.dismiss()
    }

    func resume() {
        enabled = true
        resumeWatching()
    }

    private func stopWatching() {
        watching = false
        watcher.stop()
    }

    // The helper may first start inside a full-screen Space. A confirmed
    // return can attach observers, without treating existing windows as new.
    func resumeWatching() {
        guard !watching, enabled, !suspended, !loadFailed, current == nil,
            plan.rules.contains(where: \.onCreate), routingReady(), platform.unlocked(), platform.trusted()
        else { return }
        watching = true
        watcher.start(plan.rules)
    }

    private func created(_ rule: LayoutRule, _ id: LayoutMatch) {
        guard enabled, !suspended, !panels.editing, rule.onCreate,
            plan.rules.contains(rule), routingReady(), platform.unlocked()
        else { return }
        if let current {
            if current.trigger.automatic, nextAutomatic.count < plan.rules.count {
                nextAutomatic.append((rule, id))
            }
            return
        }
        begin([rule], trigger: .created(id), started: platform.now())
    }

    func addItems(to menu: NSMenu, running: Bool) {
        func item(_ text: String, _ action: Selector?, _ allowed: Bool = true) {
            let row = NSMenuItem(title: text, action: action, keyEquivalent: "")
            row.target = self
            row.isEnabled = allowed && action != nil
            menu.addItem(row)
        }
        if let current {
            item(current.progress.summaryMessage(now: platform.now()), nil)
            item("Cancel restore", #selector(cancel))
        } else {
            item("Restore Layout", #selector(restore), running && !loadFailed && !plan.rules.isEmpty)
            if !history.isEmpty { item("Undo Last Layout", #selector(undo), running) }
            item("Layout Settings…", #selector(edit), !loadFailed)
            if plan.rules.contains(where: \.onCreate) {
                item(
                    suspended ? "Resume new window placement" : "Pause new window placement",
                    #selector(toggleWatching), running)
            }
            if !summary.isEmpty { item(summary, nil) }
            if plan.restoreAtLogin, platform.needsApproval() {
                item("Approve ND01 in Login Items…", #selector(loginSettings))
            }
        }
    }

    @objc private func loginSettings() { LayoutLogin.settings() }

    @objc private func toggleWatching() {
        suspended.toggle()
        if suspended {
            stopWatching()
            nextAutomatic.removeAll()
        } else {
            resumeWatching()
        }
    }

    @objc private func edit() {
        guard current == nil, !loadFailed else { return }
        panels.open(plan) { [weak self] draft in
            guard let self, self.current == nil else { return "Wait for the current restore to finish." }
            if let problem = draft.problem { return problem }
            do {
                try self.platform.save(draft, self.plan)
                self.plan = draft
                self.history.removeAll()
                self.suspended = false
                self.summary = "Layout saved"
                self.stopWatching()
                self.resumeWatching()
                return nil
            } catch {
                return "Could not save. Check Login Items or reopen ND01 if the layout changed."
            }
        }
    }

    @objc private func restore() {
        guard current == nil, !plan.rules.isEmpty, !loadFailed else { return }
        begin(plan.rules, trigger: .manual, started: platform.now())
    }

    @objc private func undo() {
        guard !history.isEmpty, current == nil else { return }
        let saved = history
        begin(saved.map(\.rule), trigger: .undo(saved), started: platform.now())
    }

    @objc private func cancel() {
        guard let run = current else { return }
        run.cancel(platform.now())
        finish(run)
    }

    private func begin(_ rules: [LayoutRule], trigger: LayoutTrigger, started: TimeInterval) {
        guard enabled, current == nil, !loadFailed else { return }
        if !trigger.automatic {
            stopWatching()
            nextAutomatic.removeAll()
            panels.dismiss()
        }
        let run = LayoutRun(rules, trigger: trigger, started: started)
        current = run
        nextCheck = platform.now() + (trigger.automatic ? 0 : 0.35)
        _ = run.permits(platform.now())
        if !run.isRunning {
            finish(run)
            return
        }
        render(run)
        let pulse = Timer(timeInterval: 0.08, repeats: true) { [weak self, weak run] _ in
            guard let self, let run, self.current === run else { return }
            self.tick(run)
        }
        timer = pulse
        RunLoop.main.add(pulse, forMode: .common)
    }

    private func render(_ run: LayoutRun) {
        guard !run.trigger.automatic else { return }
        if !platform.unlocked() {
            panels.dismiss()
            return
        }
        let display = RestoreDisplay(run: run, now: platform.now())
        panels.display(display) { [weak self, weak run] in
            guard let self else { return }
            if let run, self.current === run {
                self.cancel()
            } else if self.current == nil {
                self.panels.dismiss()
            }
        }
    }

    #if TEST_HID
        func advanceForTest() {
            if let current { tick(current) }
        }
    #endif

    private func tick(_ run: LayoutRun) {
        guard !ticking else { return }
        ticking = true
        defer { ticking = false }
        let now = platform.now()
        guard enabled, run.permits(now) else {
            finish(run)
            return
        }
        defer {
            if current === run {
                if run.permits(platform.now()) { render(run) } else { finish(run) }
            }
        }
        if let moving = transfer {
            let result = moving.drag.advance(now: now)
            guard current === run, result != .busy else { return }
            transfer = nil
            switch result {
            case .busy: break
            case .interrupted:
                run.cancel(platform.now())
            case .failed(let note):
                run.block(moving.index, note, now: platform.now())
            case .landed(let match):
                run.checkpoint(moving.index, match)
                nextCheck = platform.now() + 0.18
            }
            return
        }
        guard now >= nextCheck else { return }
        guard let index = run.next(now) else { return }
        guard platform.unlocked(), routingReady(), platform.trusted(), let context = platform.context()
        else {
            run.waiting("Check the ordinary desktop and access", now: platform.now())
            nextCheck = now + 0.4
            return
        }
        guard platform.idle() else { return }
        let rule = run.entries[index].rule
        let observation = platform.observe(rule, context)
        let request = run.receive(index, observation, area: context.work, now: platform.now()) { prior in
            guard self.platform.unlocked(), self.routingReady(), self.platform.trusted() else {
                return (.blocked("Access changed"), self.platform.now())
            }
            return (self.platform.observe(prior, context), self.platform.now())
        }
        guard let request else { return }
        let allowed = { [weak self] in
            guard let self, self.current === run, self.enabled, self.routingReady(),
                self.platform.trusted(), self.platform.unlocked(), self.platform.idle()
            else { return false }
            return run.permits(self.platform.now())
        }
        switch request {
        case .launch:
            let refused = { [weak self, weak run] in
                guard let self, let run, self.current === run else { return }
                run.block(index, "Check the installed app", now: self.platform.now())
            }
            let canLaunch = { !run.entries[index].sawApp && !run.entries[index].locked && allowed() }
            guard run.trigger.allowsLaunch,
                platform.launch(rule, context, canLaunch, refused)
            else {
                run.block(index, "Check the installed app", now: platform.now())
                return
            }
        case .place(let match, let slot, let frame):
            if match.desktop != slot {
                guard rule.dragEnabled else {
                    run.block(index, "Move to desktop \(slot) in Mission Control", now: platform.now())
                    return
                }
                guard run.progress.secondsRemaining(now: platform.now()) >= 5 else {
                    run.block(index, "Too little time for a desktop move", now: platform.now())
                    return
                }
                let permitted = { [weak self, weak run] in
                    guard let self, let run, self.current === run, self.enabled, self.platform.trusted(),
                        self.platform.unlocked(), (try? self.platform.load()) == self.plan,
                        !run.trigger.allowsLaunch || self.platform.registered()
                    else { return false }
                    return run.permits(self.platform.now())
                }
                let job = DragRequest(
                    rule: rule, from: match, desktop: slot, frame: frame, context: context,
                    follow: run.trigger.automatic, allowed: permitted,
                    checkpoint: { [weak run] live in
                        run?.checkpoint(index, live)
                    })
                transfer = (index, LayoutDrag(job, now: platform.now(), device: platform.driver(job)))
                return
            }
            let error = platform.place(rule, match, slot, frame, context, allowed) { actual in
                run.checkpoint(index, actual)
            }
            if let error { run.block(index, error, now: platform.now()) }
        }
    }

    private func finish(_ run: LayoutRun) {
        guard current === run else { return }
        transfer?.drag.cancel()
        transfer = nil
        timer?.invalidate()
        timer = nil
        render(run)
        current = nil
        if case .undo = run.trigger {
            history.removeAll()
        } else if !run.recovery.isEmpty {
            history = run.recovery
        }
        if run.trigger.automatic {
            if run.entries.contains(where: { $0.excluded != nil }) || run.progress.outcome != .restored {
                summary = "New window left in place · check layout"
            } else {
                summary = "New window arranged"
            }
        } else {
            summary = "Layout · " + RestoreDisplay(run: run, now: platform.now()).heading
        }
        if run.progress.outcome == .cancelled || run.progress.outcome == .timedOut {
            // A late launch cannot silently re-arm an opted-in placement.
            nextAutomatic.removeAll()
            stopWatching()
            suspended = true
            return
        }
        if run.trigger.automatic {
            if !nextAutomatic.isEmpty {
                let (rule, id) = nextAutomatic.removeFirst()
                created(rule, id)
            }
        } else {
            resumeWatching()
        }
    }
}
