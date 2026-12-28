import AppKit
import Carbon
import Foundation
import ServiceManagement

func runLayoutCases() throws {
    checkLayoutAdjustments()
    let area = CGRect(x: 0, y: 32, width: 1800, height: 1131)
    let id = LayoutWindowID(pid: 17, number: 11)
    let other = LayoutWindowID(pid: 17, number: 12)
    let rule = LayoutRule(
        bundleID: "org.mozilla.thunderbird", path: "/Applications/Inbox.app",
        desktop: 1, pane: .left, onCreate: false, atLogin: true)
    let second = LayoutRule(
        bundleID: "example.editor", path: "/Applications/Editor.app",
        desktop: 2, pane: .full, onCreate: true, atLogin: false)
    let target = LayoutPane.left.frame(in: area, role: .mail)!
    func sample(_ desktop: Int, _ frame: CGRect, _ ref: LayoutWindowID? = nil) -> LayoutMatch {
        LayoutMatch(id: ref ?? id, desktop: desktop, frame: frame)
    }
    let initial = sample(2, CGRect(x: 80, y: 120, width: 720, height: 540))
    let moved = sample(1, initial.frame)
    let final = sample(1, target)
    let plan = LayoutPlan(restoreAtLogin: true, rules: [rule, second])
    precondition(plan.problem == nil && rule.isValid && rule.mayLaunch && !second.mayLaunch)
    precondition(!rule.matches(second.url, identifier: rule.id))
    precondition(!rule.matches(rule.url, identifier: second.id))
    precondition(!rule.matches(nil, identifier: rule.id))
    precondition(LayoutPlan(rules: [rule, rule]).problem != nil)
    var invalid = second
    invalid.desktop = 1
    precondition(LayoutPlan(rules: [rule, invalid]).problem != nil)
    invalid.desktop = 7
    precondition(!invalid.isValid)
    invalid.desktop = 6
    precondition(!invalid.isValid)
    invalid.onCreate = false
    invalid.atLogin = true
    precondition(!invalid.isValid)
    for bad in ["/tmp/Other.app", "/Applications/../Other.app", "/Applications/Document.txt", "relative.app"] {
        let badRule = LayoutRule(
            bundleID: "example.app", path: bad, desktop: 2, pane: .full, onCreate: false, atLogin: false)
        precondition(!badRule.isValid)
    }
    let dir = FileManager.default.temporaryDirectory.resolvingSymlinksInPath()
        .appendingPathComponent(UUID().uuidString, isDirectory: true)
    let file = dir.appendingPathComponent("plan.json")
    defer { try? FileManager.default.removeItem(at: dir) }
    let blank = try LayoutPlan.load(from: file)
    precondition(blank.rules.isEmpty && !blank.restoreAtLogin)
    try plan.save(to: file)
    let decoded = try LayoutPlan.load(from: file)
    precondition(decoded == plan)
    let attributes = try FileManager.default.attributesOfItem(atPath: file.path)
    precondition(attributes[.posixPermissions] as? Int == 0o600)
    let link = dir.appendingPathComponent("link.json")
    try FileManager.default.createSymbolicLink(at: link, withDestinationURL: file)
    precondition((try? LayoutPlan.load(from: link)) == nil)
    precondition((try? plan.save(to: link)) == nil)
    try Data("{}".utf8).write(to: file)
    precondition((try? LayoutPlan.load(from: file)) == nil)
    print("PASS  Local allowlist, duplicate and overlapping rule rejection, private file and recovery")

    for width in [1280, 1440, 1620, 1800] {
        let work = CGRect(x: 3, y: 30, width: width, height: 830)
        for role in Role.allCases {
            for first in LayoutPane.allCases {
                let frame = first.frame(in: work, role: role)!
                precondition(work.contains(frame))
                for second in LayoutPane.allCases where first.cells & second.cells == 0 {
                    precondition(!frame.intersects(second.frame(in: work, role: role)!))
                }
            }
        }
    }
    precondition(LayoutPane.full.frame(in: .zero, role: .mail) == nil)
    precondition(LayoutPane.right.frame(in: CGRect(x: 0, y: 0, width: 640, height: 400), role: .build) == nil)
    precondition(final.fits(target) && !initial.fits(target))
    print("PASS  Six roles and five panes across four screen widths, no overlapping target frames")

    func windowRow(_ window: LayoutMatch, layer: Int = 0) -> Record {
        [
            kCGWindowNumber as String: window.id.number,
            kCGWindowOwnerPID as String: window.id.pid,
            kCGWindowLayer as String: layer,
            kCGWindowBounds as String: window.frame.dictionaryRepresentation,
        ]
    }
    let ordinary = windowRow(initial)
    let panel = windowRow(sample(2, initial.frame, other), layer: 1)
    let additional = windowRow(sample(2, initial.frame, other))
    precondition(LayoutAccess.classify([ordinary, panel], pid: id.pid) { _ in 2 } == .found(initial))
    precondition(LayoutAccess.classify([ordinary], pid: id.pid + 1) { _ in 2 } == .noWindow)
    if case .excluded = LayoutAccess.classify([ordinary, additional], pid: id.pid, membership: { _ in 2 }) {
    } else {
        preconditionFailure("More than one ordinary window must be rejected")
    }
    for unknown in [nil, 0, 7] as [Int?] {
        if case .blocked = LayoutAccess.classify([ordinary], pid: id.pid, membership: { _ in unknown }) {
        } else {
            preconditionFailure("An unknown or full-screen membership must block placement")
        }
    }
    let excluded = LayoutRun([rule, second], trigger: .login, started: 0)
    _ = excluded.receive(0, .excluded("Multiple windows"), area: area, now: 1)
    _ = excluded.receive(1, .excluded("Minimized"), area: area, now: 1.5)
    let skipped = RestoreDisplay(run: excluded, now: 2)
    precondition(
        !excluded.isRunning && skipped.heading.contains("skipped") && skipped.lines[0].contains("Multiple"))
    precondition(excluded.recovery.isEmpty && !skipped.launchRequested)
    precondition(LayoutLogin.counts(plan, in: area) { _ in .excluded("Hidden") }[0].contains("excluded 1"))
    let vacant = LayoutRun([rule], trigger: .manual, started: 0)
    precondition(
        vacant.receive(0, .noWindow, area: area, now: 1) == nil && vacant.progress.outcome == .restored)
    let launching = LayoutRun([rule], trigger: .login, started: 0)
    precondition(launching.receive(0, .noWindow, area: area, now: 1) == nil && launching.isRunning)
    precondition(!launching.entries[0].requestedLaunch)
    precondition(launching.receive(0, .absent, area: area, now: 2) == nil && launching.entries[0].locked)
    precondition(!launching.entries[0].requestedLaunch)
    print("PASS  Windowless app, wrong process, secondary layer, ambiguous and full-screen exclusions")

    let manual = LayoutRun([rule, second], trigger: .manual, started: 0)
    precondition(manual.next(0) == 0)
    precondition(manual.receive(0, .absent, area: area, now: 0) == nil)
    precondition(manual.next(0) == 1)
    precondition(manual.receive(1, .absent, area: area, now: 0) == nil)
    precondition(manual.progress.outcome == .restored && manual.line(for: .mail) == "No open apps")
    precondition(manual.line(for: .remote) == "No rule")
    let login = LayoutRun([rule], trigger: .login, started: 10)
    precondition(login.receive(0, .absent, area: area, now: 10) == .launch)
    precondition(login.receive(0, .absent, area: area, now: 10.5) == nil)
    precondition(
        login.receive(0, .found(initial), area: area, now: 11) == .place(initial, desktop: 1, frame: target))
    precondition(login.receive(0, .found(initial), area: area, now: 11.4) == nil)
    precondition(
        login.receive(0, .found(moved), area: area, now: 12) == .place(moved, desktop: 1, frame: target))
    precondition(login.receive(0, .found(final), area: area, now: 12.4) == nil && login.isRunning)
    precondition(login.receive(0, .found(final), area: area, now: 12.8) == nil && !login.isRunning)
    precondition(login.recovery.count == 1 && login.recovery.first?.before == initial)
    precondition(login.receive(0, .found(initial), area: area, now: 13) == nil)
    precondition(login.next(16) == nil && login.progress.outcome == .restored)
    print("PASS  Manual restore cannot launch, login requests once, separate verification and history")

    for timeout in [false, true] {
        let finalRead = LayoutRun([rule, second], trigger: .manual, started: 0)
        _ = finalRead.receive(0, .found(moved), area: area, now: 1)
        _ = finalRead.receive(0, .found(final), area: area, now: 2)
        _ = finalRead.receive(0, .found(final), area: area, now: 3)
        precondition(finalRead.recovery.count == 1)
        _ = finalRead.receive(1, .absent, area: area, now: 14.5) { prior in
            precondition(prior == rule)
            return timeout ? (.found(final), 15.0) : (.found(initial), 14.6)
        }
        if timeout {
            precondition(finalRead.progress.outcome == .timedOut)
        } else {
            precondition(finalRead.isRunning && finalRead.entries[0].locked && finalRead.recovery.isEmpty)
            precondition(finalRead.next(14.7) == nil)
        }
    }
    print("PASS  Final readback catches changed windows and cannot extend the deadline")

    let stale = LayoutRun([rule], trigger: .undo(login.recovery), started: 10)
    precondition(stale.receive(0, .found(moved), area: area, now: 10) == nil)
    precondition(stale.entries[0].locked)
    let undo = LayoutRun([rule], trigger: .undo(login.recovery), started: 10)
    precondition(
        undo.receive(0, .found(final), area: area, now: 10) == .place(final, desktop: 2, frame: initial.frame))
    let event = LayoutRun([rule], trigger: .created(sample(2, initial.frame, other)), started: 0)
    precondition(event.receive(0, .found(initial), area: area, now: 0) == nil && event.entries[0].locked)
    let dragged = LayoutRun([rule], trigger: .created(initial), started: 0)
    precondition(dragged.receive(0, .found(moved), area: area, now: 0.4) == nil)
    precondition(dragged.entries[0].locked)
    let resized = LayoutRun([rule], trigger: .created(initial), started: 0)
    precondition(resized.receive(0, .found(sample(2, target)), area: area, now: 0.4) == nil)
    precondition(resized.entries[0].locked)
    let stable = LayoutRun([rule], trigger: .created(initial), started: 0)
    precondition(stable.receive(0, .found(initial), area: area, now: 0.4) != nil)
    precondition(stable.receive(0, .found(moved), area: area, now: 0.8) != nil)
    let replaced = LayoutRun([rule], trigger: .manual, started: 0)
    precondition(replaced.receive(0, .found(initial), area: area, now: 0) != nil)
    precondition(replaced.receive(0, .found(sample(1, target, other)), area: area, now: 1) == nil)
    precondition(replaced.entries[0].locked)
    print("PASS  Undo refuses changed windows, creation events are bound to an exact live identity")

    let waiting = LayoutRun([rule], trigger: .login, started: 20)
    waiting.waiting("Access needed", now: 21)
    precondition(waiting.line(for: .mail) == "Access needed")
    precondition(waiting.receive(0, .blocked("Multiple windows"), area: area, now: 34.4) == nil)
    precondition(waiting.receive(0, .absent, area: area, now: 35) == nil)
    precondition(waiting.progress.outcome == .timedOut && !waiting.permits(36))
    let cancelled = LayoutRun([rule], trigger: .login, started: 0)
    precondition(cancelled.receive(0, .absent, area: area, now: 1) == .launch)
    cancelled.cancel(14.999)
    precondition(cancelled.receive(0, .found(initial), area: area, now: 15.5) == nil)
    precondition(cancelled.progress.outcome == .cancelled)
    print("PASS  No late requests after cancellation, missed readiness or exact expiry")

    let store = dir.appendingPathComponent("another.json")
    let empty = LayoutPlan()
    func failingChange(_ enabled: Bool) throws {
        precondition(enabled)
        throw LayoutLogin.Failure.unavailable
    }
    func assertRejected(_ operation: () throws -> Void) {
        do {
            try operation()
            preconditionFailure("Update succeeded unexpectedly")
        } catch {}
    }
    assertRejected {
        try LayoutLogin.store(plan, replacing: empty, at: store, enabled: false, change: failingChange)
    }
    precondition(!FileManager.default.fileExists(atPath: store.path))
    let previous = LayoutPlan(rules: [second])
    try LayoutLogin.store(previous, replacing: empty, at: store, enabled: false) { _ in
        preconditionFailure("A local edit should not change login items")
    }
    assertRejected {
        try LayoutLogin.store(plan, replacing: previous, at: store, enabled: false, change: failingChange)
    }
    precondition((try? LayoutPlan.load(from: store)) == previous)
    assertRejected {
        try LayoutLogin.store(plan, replacing: empty, at: store, enabled: false) { _ in
            preconditionFailure("An old editor snapshot must not replace a newer plan")
        }
    }
    assertRejected {
        try LayoutLogin.store(plan, replacing: previous, at: store, enabled: false) { _ in
            try empty.save(to: store)
            throw LayoutLogin.Failure.unavailable
        }
    }
    precondition((try? LayoutPlan.load(from: store)) == empty)
    var serviceChanges = [Bool]()
    try LayoutLogin.store(plan, replacing: empty, at: store, enabled: false) { serviceChanges.append($0) }
    try LayoutLogin.store(plan, replacing: plan, at: store, enabled: true) { serviceChanges.append($0) }
    try LayoutLogin.store(previous, replacing: plan, at: store, enabled: true) { serviceChanges.append($0) }
    precondition(serviceChanges == [true, false])
    precondition(LayoutLogin.describe(.enabled) == "Enabled")
    precondition(LayoutLogin.describe(.requiresApproval).contains("Approval"))
    precondition(LayoutLogin.describe(.notRegistered) == "Off")
    precondition(LayoutLogin.describe(.notFound) == "Unavailable")
    let counts = LayoutLogin.counts(plan, in: area) {
        $0 == rule ? .found(final) : .blocked("clashing")
    }
    precondition(counts.count == 6 && counts[0].contains("matched 1 open 1"))
    precondition(counts[1].contains("unresolved 1") && !counts.joined().contains("Inbox"))
    precondition(LayoutLogin.counts(plan, in: area) { _ in .absent }[0].contains("open 0"))
    precondition(LayoutLogin.counts(plan, in: area) { _ in .found(initial) }[0].contains("matched 0 open 1"))
    print("PASS  Login item rollback, stale and concurrent edits, enable, disable and anonymous status")

    let eventStart = LayoutLogin.start(login: 1000, wall: 1006.5, now: 10)
    precondition(eventStart == 3.5)
    precondition(LayoutLogin.start(login: nil, wall: 0, now: 0) == nil)
    precondition(LayoutLogin.start(login: 5, wall: 4, now: 0) == nil)
    precondition(LayoutLogin.start(login: .nan, wall: 5, now: 0) == nil)
    precondition(!LayoutLogin.isLogin(nil))
    let open = NSAppleEventDescriptor(
        eventClass: AEEventClass(kCoreEventClass),
        eventID: AEEventID(kAEOpenApplication), targetDescriptor: nil,
        returnID: AEReturnID(kAutoGenerateReturnID),
        transactionID: AETransactionID(kAnyTransactionID))
    precondition(!LayoutLogin.isLogin(open))
    open.setParam(
        NSAppleEventDescriptor(enumCode: OSType(keyAELaunchedAsLogInItem)),
        forKeyword: AEKeyword(keyAEPropData))
    precondition(LayoutLogin.isLogin(open))
    precondition(LayoutClock.now <= LayoutClock.now)
    print("PASS  Login event required, verified console time includes app startup, invalid dates rejected")
}

private func checkLayoutAdjustments() {
    let id = LayoutWindowID(pid: 180, number: 120)
    let start = CGRect(x: 70, y: 723, width: 450, height: 332)
    let goal = CGRect(x: 1117, y: 48, width: 422, height: 583)
    let original = LayoutMatch(id: id, desktop: 2, frame: start)
    let target = LayoutMatch(id: id, desktop: 2, frame: goal)
    let rule = LayoutRule(
        bundleID: "example.reader", path: "/Applications/Reader.app", desktop: 2, pane: .upperRight,
        onCreate: true, atLogin: false)
    let notification = LayoutCreation(id: id, frame: start, desktop: nil)
    precondition(notification.sameWindow(.found(original), dragged: false) == original)
    precondition(notification.sameWindow(.found(original), dragged: true) == nil)
    precondition(notification.sameWindow(.absent, dragged: false) == nil)
    precondition(notification.sameWindow(.found(target), dragged: false) == nil)
    precondition(
        LayoutCreation(id: id, frame: start, desktop: 1).sameWindow(.found(original), dragged: false) == nil)
    let wrong = LayoutMatch(id: LayoutWindowID(pid: 181, number: 120), desktop: 2, frame: start)
    precondition(notification.sameWindow(.found(wrong), dragged: false) == nil)
    for scenario in ["success", "cancel", "refused", "changed", "expired", "wrong", "failResize"] {
        var live = original
        var writes = [LayoutAdjustment]()
        var checkpoints = [LayoutMatch]()
        let run = LayoutRun([rule], trigger: .manual, started: 0)
        let area = CGRect(x: 0, y: 28, width: 1800, height: 1141)
        _ = run.receive(0, .found(original), area: area, now: 1)
        let error = LayoutAdjustment.perform(
            from: original, to: goal, read: { live },
            allowed: {
                if scenario == "cancel" && writes.count == 1 { run.cancel(3) }
                if scenario == "expired" && writes.count == 2 { _ = run.permits(15) }
                return run.isRunning
            },
            write: { action in
                writes.append(action)
                var rect = live.frame
                switch action {
                case .size(let size):
                    if scenario == "failResize" { return false }
                    rect.size = size
                    rect.size.height = min(size.height, area.maxY - rect.minY)
                    if scenario == "changed" { rect.origin.x += 10 }
                case .position(let point):
                    if scenario == "refused" { return false }
                    rect.origin = point
                }
                live = LayoutMatch(id: scenario == "wrong" ? wrong.id : id, desktop: 2, frame: rect)
                return true
            },
            checkpoint: { match in
                checkpoints.append(match)
                run.checkpoint(0, match)
            })
        if scenario == "success" {
            precondition(live == target && error == nil && checkpoints.count == 3)
            precondition(
                writes == [.size(CGSize(width: 422, height: 332)), .position(goal.origin), .size(goal.size)])
            precondition(checkpoints.first?.frame.height == 332)
        } else {
            precondition(error != nil)
            run.block(0, "Interrupted", now: 4)
            if ["wrong", "changed", "failResize"].contains(scenario) {
                precondition(writes.count == 1 && checkpoints.isEmpty && run.recovery.isEmpty)
            } else {
                precondition(run.recovery.count == 1 && run.recovery.first?.before == original)
                precondition(run.recovery.first?.after == live)
                precondition(RestoreDisplay(run: run, now: 5).pendingChange)
                precondition(writes.count == (scenario == "cancel" ? 1 : 2))
                let undo = LayoutRun([rule], trigger: .undo(run.recovery), started: 10)
                precondition(
                    undo.receive(0, .found(live), area: area, now: 11) == .place(live, desktop: 2, frame: start)
                )
                let changed = LayoutRun([rule], trigger: .undo(run.recovery), started: 10)
                precondition(
                    changed.receive(0, .found(target), area: area, now: 11) == nil && changed.entries[0].locked)
            }
        }
    }
    print(
        "PASS  Creation before visibility, edge-clamped growth, partial undo, interruption and changed identity"
    )
}
