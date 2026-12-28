import AppKit

final class SimulatedDrag: DragDriving {
    var work = CGRect(x: 0, y: 28, width: 1500, height: 900)
    var slot = 1
    var window = LayoutMatch(
        id: LayoutWindowID(pid: 12, number: 18), desktop: 2,
        frame: CGRect(x: 65, y: 48, width: 600, height: 400))
    var goal: CGRect { LayoutPane.left.frame(in: work, role: .review)! }
    var quiet = true, uninterrupted = true, permitted = true, held = false
    var raiseOK = true, hit = true, floating = true, follow = false, fit = true
    var actions = [String]()
    var checkpoints = [LayoutMatch]()
    func startWatching() { actions.append("watch") }
    func current() -> Int? { slot }
    func observe() -> LayoutMatch? { window }
    func switchTo(_ slot: Int) -> Bool {
        self.slot = slot
        actions.append("D\(slot)")
        if held { window = LayoutMatch(id: window.id, desktop: slot, frame: window.frame) }
        return true
    }
    func raise() -> Bool {
        actions.append("raise")
        return raiseOK
    }
    func pointAtBar() -> Bool {
        actions.append("point")
        return hit
    }
    func press() -> Bool {
        precondition(!held)
        held = true
        actions.append("down")
        return true
    }
    func drag(final: Bool) -> Bool {
        precondition(held)
        actions.append(final ? "full" : "half")
        if final && floating {
            window = LayoutMatch(
                id: window.id, desktop: window.desktop, frame: window.frame.offsetBy(dx: 8, dy: 11))
        }
        return true
    }
    func release() {
        precondition(held)
        actions.append("up")
        held = false
    }
    func restorePointer() { actions.append("pointer") }
    func arrange(_ current: LayoutMatch) -> String? {
        precondition(!held && current == window && slot == 3)
        actions.append("arrange")
        guard fit else { return "Refused" }
        window = LayoutMatch(id: window.id, desktop: slot, frame: goal)
        return nil
    }
    func restoreFocus() { actions.append("focus") }
    var rule = LayoutRule(
        bundleID: "example.reader", path: "/Applications/Reader.app", desktop: 3, pane: .left, onCreate: true,
        atLogin: false, allowsDrag: true)
    func operation() -> LayoutDrag {
        let context = LayoutAccess.Context(order: [7, 8, 9, 10, 11, 12], work: work, active: slot)
        let job = DragRequest(
            rule: rule, from: window, desktop: 3, frame: goal, context: context, follow: follow,
            allowed: { self.permitted }, checkpoint: { self.checkpoints.append($0) })
        return LayoutDrag(job, now: 0, device: self)
    }
}
func runLayoutDragCases() {
    for scenario in [
        "success", "follow", "no drag", "user input", "cancel", "stale", "timeout", "failed bar", "refused",
        "busy", "no access", "no move", "late",
    ] {
        let sim = SimulatedDrag()
        if scenario == "follow" {
            sim.follow = true
            sim.slot = 2
        }
        if scenario == "no drag" { sim.rule.allowsDrag = false }
        if scenario == "no access" { sim.permitted = false }
        if scenario == "failed bar" { sim.hit = false }
        if scenario == "no move" { sim.floating = false }
        if scenario == "busy" { sim.quiet = false }
        if scenario == "refused" { sim.fit = false }
        let drag = sim.operation()
        var end = DragResult.busy
        for n in 0...110 {
            if sim.held {
                if scenario == "user input" { sim.uninterrupted = false }
                if scenario == "cancel" { drag.cancel() }
                if scenario == "timeout" { sim.permitted = false }
                if scenario == "late" {
                    end = drag.advance(now: 15)
                    break
                }
            }
            if scenario == "stale" && sim.actions.last == "point" {
                sim.window = LayoutMatch(
                    id: sim.window.id, desktop: sim.slot, frame: sim.window.frame.offsetBy(dx: 12, dy: 0))
            }
            end = drag.advance(now: 0.08 * Double(n))
            if end != .busy { break }
        }
        precondition(!sim.held && end != .busy)
        precondition(sim.actions.filter { $0 == "down" }.count == sim.actions.filter { $0 == "up" }.count)
        let events = sim.actions
        drag.cancel()
        precondition(drag.advance(now: 18) == end && sim.actions == events)
        if ["success", "follow"].contains(scenario) {
            precondition(end == .landed(sim.window) && sim.window.desktop == 3 && sim.window.frame == sim.goal)
            precondition(sim.slot == (scenario == "follow" ? 3 : 1))
            precondition(sim.actions.contains("focus") == (scenario == "success"))
            precondition(sim.checkpoints.last == sim.window)
        } else {
            if case .landed = end { preconditionFailure("Unexpected landing") }
            if scenario != "refused" { precondition(!events.contains("D3")) }
            if ["failed bar", "no drag", "no access", "busy", "stale"].contains(scenario) {
                precondition(!events.contains("down"))
            }
            if ["user input", "cancel", "timeout", "late"].contains(scenario) {
                precondition(events.last == "up")
            }
        }
    }
    let item = SimulatedDrag().rule
    var old = item
    old.allowsDrag = nil
    let data = try! JSONEncoder().encode(old)
    precondition(!String(decoding: data, as: UTF8.self).contains("allowsDrag"))
    precondition(!(try! JSONDecoder().decode(LayoutRule.self, from: data)).dragEnabled)
    for id in [
        "com.apple.Terminal", "net.kovidgoyal.kitty", "com.apple.Preview", "com.apple.ScreenSharing",
        "com.apple.finder", "com.google.Chrome",
    ] {
        let blocked = LayoutRule(
            bundleID: id, path: item.path, desktop: 1, pane: .full, onCreate: false, atLogin: false,
            allowsDrag: true)
        precondition(!blocked.dragEnabled && !blocked.isValid)
    }
    old.desktop = 6
    precondition(!old.canDrag)
    print(
        "PASS  Guarded desktop transfer, app exclusions, reversible focus, user input, timeout and guaranteed release"
    )

    let origin = CGPoint(x: 88, y: 49)
    let dest = CGPoint(x: 126, y: 150)
    var input = DragInput([.mouseMoved: 20], at: origin)
    input.anticipate(.mouseMoved, at: dest, now: 0)
    precondition(input.accept([.mouseMoved: 21], location: dest, now: 0.09))
    precondition(!input.accept([.mouseMoved: 22], location: dest, now: 0.11))
    for type in DragInput.kinds {
        var check = DragInput([:], at: origin)
        precondition(!check.accept([type: 1], location: origin, now: 1))
    }
    var delayed = DragInput([:], at: origin)
    delayed.anticipate(.leftMouseDown, now: 0)
    precondition(delayed.accept([:], location: origin, now: 0.21))
    precondition(delayed.accept([.leftMouseDown: 1], location: origin, now: 0.46))
    precondition(!delayed.accept([.leftMouseDown: 2], location: origin, now: 0.47))
    var late = DragInput([:], at: origin)
    late.anticipate(.keyDown, now: 0)
    precondition(late.accept([:], location: origin, now: 1.2))
    precondition(!late.accept([.keyDown: 1], location: origin, now: 1.3))
    var drift = DragInput([:], at: origin)
    precondition(!drift.accept([:], location: dest, now: 0.1))
    print("PASS  Unexpected input counts, expired event allowance and pointer displacement")
}
