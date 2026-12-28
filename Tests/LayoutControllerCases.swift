import AppKit

// Dependencies are all in memory. Tests never launch an app, send keys,
// register login services, subscribe to user windows or change app permissions.
private final class LayoutSimulation: LayoutPresenting, CreationWatching {
    var onCreate: ((LayoutRule, LayoutMatch) -> Void)?
    var listeners = [LayoutRule]()
    var starts = 0
    var drag: SimulatedDrag?
    var editing = false
    var view: RestoreDisplay?
    var dismissAction: (() -> Void)?
    var saveAction: ((LayoutPlan) -> String?)?
    var time: TimeInterval = 0
    var realStart: TimeInterval? = 0
    var permission = true
    var unlocked = true
    var available = true
    var enabled = true
    var registered = true
    var needsApproval = false
    var invalid = false
    var expiredOnReturn = false
    var refusePlacement = false
    var placeCount = 0
    var launchCount = 0
    var failLaunch = false
    var lateCheck: (() -> Bool)?
    var reportFailure: (() -> Void)?
    var observation: LayoutObservation = .absent
    let context = LayoutAccess.Context(
        order: [21, 22, 23, 24, 25, 26], work: CGRect(x: 0, y: 20, width: 1680, height: 1024), active: 1)
    let window = LayoutMatch(
        id: LayoutWindowID(pid: 18, number: 6), desktop: 1, frame: CGRect(x: 48, y: 72, width: 660, height: 400)
    )
    var plan = LayoutPlan(
        restoreAtLogin: true,
        rules: [
            LayoutRule(
                bundleID: "org.mozilla.thunderbird", path: "/Applications/Inbox.app", desktop: 1,
                pane: .left, onCreate: true, atLogin: true)
        ])
    func open(_ plan: LayoutPlan, save: @escaping (LayoutPlan) -> String?) { saveAction = save }
    func display(_ value: RestoreDisplay, action: @escaping () -> Void) {
        view = value
        dismissAction = action
    }
    func dismiss() { view = nil }
    func close() {
        view = nil
        dismissAction = nil
        saveAction = nil
    }
    func start(_ rules: [LayoutRule]) {
        starts += 1
        listeners = rules.filter(\.onCreate)
    }
    func stop() { listeners.removeAll() }

    func controller(login: Bool = true) -> LayoutController {
        var env = LayoutPlatform()
        env.panels = self
        env.watcher = self
        env.now = { self.time }
        env.unlocked = { self.unlocked }
        env.trusted = { self.permission }
        env.idle = { self.available }
        env.registered = { self.registered }
        env.needsApproval = { self.needsApproval }
        env.loginStart = { self.realStart }
        env.load = {
            if self.invalid { throw LayoutPlan.PlanError.invalid }
            return self.plan
        }
        env.save = { updated, old in
            guard old == self.plan else { throw LayoutPlan.PlanError.invalid }
            self.plan = updated
        }
        env.context = { self.context }
        env.driver = { _ in
            guard let drag = self.drag else { preconditionFailure("Unexpected transfer") }
            return drag
        }
        env.observe = { _, _ in
            if self.expiredOnReturn { self.time = 15 }
            if let drag = self.drag { return .found(drag.window) }
            return self.observation
        }
        env.launch = { rule, _, allowed, refused in
            self.lateCheck = allowed
            self.reportFailure = refused
            guard allowed() && rule.atLogin && !self.failLaunch else { return false }
            self.launchCount += 1
            return true
        }
        env.place = { _, previous, desktop, frame, _, allowed, checkpoint in
            guard allowed(), !self.refusePlacement else { return "Refused" }
            self.placeCount += 1
            self.observation = .found(LayoutMatch(id: previous.id, desktop: desktop, frame: frame))
            return nil
        }
        let controller = LayoutController(platform: env)
        controller.prepare(login: login) { self.enabled }
        return controller
    }
    func tick(_ controller: LayoutController, _ at: TimeInterval) {
        time = at
        controller.advanceForTest()
    }
    func menu(_ controller: LayoutController) -> NSMenu {
        let menu = NSMenu()
        menu.autoenablesItems = false
        controller.addItems(to: menu, running: enabled)
        return menu
    }
    func choose(_ controller: LayoutController, _ name: String) {
        guard let item = menu(controller).item(withTitle: name), item.isEnabled,
            let action = item.action, item.target === controller
        else { preconditionFailure(name) }
        _ = controller.perform(action)
    }
}

func runLayoutControllerCases() {
    for scenario in ["resume", "cancel", "intervene", "disabled", "late", "plan changed"] {
        let env = LayoutSimulation()
        let sim = SimulatedDrag()
        sim.work = env.context.work
        env.drag = sim
        env.plan.rules[0].desktop = 3
        env.plan.rules[0].allowsDrag = (scenario != "disabled")
        let c = env.controller()
        if scenario == "late" { env.tick(c, 13) }
        for i in 0...195 {
            if sim.held {
                if scenario == "cancel" { env.choose(c, "Cancel restore") }
                if scenario == "intervene" { precondition(c.interruptTransfer()) }
                if scenario == "plan changed" { env.plan.rules[0].allowsDrag = false }
            }
            env.tick(c, (scenario == "late" ? 13 : 0) + Double(i) * 0.08)
            if env.view?.outcome != .running { break }
        }
        precondition(!sim.held && env.launchCount == 0 && !c.interruptTransfer())
        if scenario == "resume" {
            precondition(env.view?.outcome == .restored && sim.window.desktop == 3 && sim.slot == 1)
            precondition(env.menu(c).item(withTitle: "Undo Last Layout") != nil)
        } else if scenario == "disabled" || scenario == "late" {
            precondition(sim.actions.isEmpty && env.view?.outcome == .timedOut)
        } else {
            precondition(sim.actions.last == "up" && env.view?.outcome == .cancelled)
        }
        c.shutdown()
    }
    print("PASS  Full transfer through login controller, consent withdrawal, F3 interruption and deadline")
    do {
        let env = LayoutSimulation()
        let c = env.controller()
        precondition(env.view?.seconds == 15 && env.view?.login == true && env.view?.lines.count == 6)
        env.tick(c, 0.2)
        precondition(env.launchCount == 0)
        env.tick(c, 0.4)
        precondition(env.launchCount == 1 && env.view?.launchRequested == true)
        let oldCancel = env.dismissAction
        env.observation = .found(env.window)
        for t in [0.8, 1.2, 1.6] { env.tick(c, t) }
        precondition(env.view?.outcome == .restored && env.placeCount == 1 && env.listeners.count == 1)
        env.choose(c, "Undo Last Layout")
        oldCancel?()
        precondition(env.view?.outcome == .running)
        for t in [2.0, 2.4, 2.8] { env.tick(c, t) }
        precondition(env.placeCount == 2 && env.observation == .found(env.window))
        precondition(env.view?.outcome == .restored)
        env.choose(c, "Layout Settings…")
        var draft = env.plan
        draft.rules[0].onCreate = false
        precondition(env.saveAction?(draft) == nil && env.plan == draft && env.listeners.isEmpty)
        c.shutdown()
    }
    print("PASS  Whole login pass, distinct checks, undo, settings commit and stale panel callbacks")
    do {
        let env = LayoutSimulation()
        let c = env.controller()
        env.tick(c, 1)
        precondition(env.lateCheck?() == true)
        env.time = 14.999
        env.dismissAction?()
        precondition(env.lateCheck?() == false)
        env.reportFailure?()
        env.observation = .found(env.window)
        env.tick(c, 15.1)
        precondition(env.view?.outcome == .cancelled && env.launchCount == 1 && env.placeCount == 0)
        precondition(env.listeners.isEmpty)
        env.choose(c, "Resume new window placement")
        precondition(env.listeners.count == 1)
        env.choose(c, "Pause new window placement")
        precondition(env.listeners.isEmpty)
        env.choose(c, "Restore Layout")
        env.choose(c, "Cancel restore")
        precondition(env.view?.outcome == .cancelled)
        c.shutdown()
    }
    do {
        let env = LayoutSimulation()
        let c = env.controller()
        env.tick(c, 0.4)
        precondition(env.lateCheck?() == true)
        env.observation = .noWindow
        env.tick(c, 0.8)
        precondition(env.lateCheck?() == false)
        env.observation = .absent
        env.tick(c, 1.2)
        precondition(env.lateCheck?() == false && env.launchCount == 1 && env.placeCount == 0)
        c.shutdown()
    }
    do {
        let env = LayoutSimulation()
        env.expiredOnReturn = true
        let c = env.controller()
        env.tick(c, 1)
        precondition(env.view?.outcome == .timedOut && env.launchCount == 0 && env.placeCount == 0)
        c.shutdown()
    }
    do {
        let env = LayoutSimulation()
        env.permission = false
        let c = env.controller()
        env.tick(c, 1)
        precondition(env.view?.lines.first?.contains("access") == true)
        env.unlocked = false
        env.tick(c, 5)
        precondition(env.view == nil)
        env.unlocked = true
        env.tick(c, 15)
        precondition(env.view?.outcome == .timedOut && env.launchCount == 0)
        c.shutdown()
    }
    print("PASS  Cancel from panel and menu, access loss, suspended observer and callback expiry")
    do {
        let env = LayoutSimulation()
        env.observation = .found(env.window)
        let c = env.controller(login: false)
        precondition(env.listeners.count == 1)
        env.onCreate?(env.plan.rules[0], env.window)
        for t in [0.1, 0.5, 0.9] { env.tick(c, t) }
        precondition(env.view == nil && env.placeCount == 1 && env.launchCount == 0)
        env.observation = .absent
        env.choose(c, "Restore Layout")
        env.tick(c, 2)
        precondition(env.launchCount == 0 && env.view?.outcome == .restored)
        c.pause()
        precondition(env.listeners.isEmpty)
        c.resume()
        precondition(!env.listeners.isEmpty)
        c.shutdown()
    }
    do {
        let env = LayoutSimulation()
        env.enabled = false
        let c = env.controller(login: false)
        precondition(env.starts == 0)
        env.enabled = true
        env.permission = false
        c.resumeWatching()
        precondition(env.starts == 0)
        env.permission = true
        c.resumeWatching()
        c.resumeWatching()
        precondition(env.starts == 1 && env.listeners.count == 1)
        env.choose(c, "Pause new window placement")
        c.resumeWatching()
        precondition(env.starts == 1 && env.listeners.isEmpty)
        precondition(env.placeCount == 0 && env.launchCount == 0)
        c.shutdown()
    }
    print("PASS  Full-screen startup, permission wait, observer resumption and pause across desktop changes")
    do {
        let env = LayoutSimulation()
        env.invalid = true
        let c = env.controller()
        precondition(env.view == nil && env.menu(c).item(withTitle: "Restore Layout")?.isEnabled == false)
        c.shutdown()
    }
    do {
        let env = LayoutSimulation()
        env.realStart = nil
        let c = env.controller()
        precondition(env.view == nil && env.listeners.isEmpty && env.launchCount == 0)
        c.shutdown()
    }
    do {
        let env = LayoutSimulation()
        env.realStart = -20
        let c = env.controller()
        precondition(env.view?.outcome == .timedOut && env.launchCount == 0)
        c.shutdown()
    }
    do {
        let env = LayoutSimulation()
        env.failLaunch = true
        let c = env.controller()
        env.tick(c, 0.5)
        env.tick(c, 15)
        precondition(env.view?.outcome == .timedOut && env.launchCount == 0)
        c.shutdown()
    }
    print("PASS  Opt-in creation, silent manual launch policy, bad file, stale login and launch refusal")
}
