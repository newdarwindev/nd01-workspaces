import AppKit
import Foundation

#if STANDARD_F3
    let original = KeyboardMap.f16
#else
    let original = KeyboardMap.f18
#endif
let raw = """
    RegistryID  Key  Value
    abc001   UserKeyMapping   (
      {HIDKeyboardModifierMappingDst = \(original); HIDKeyboardModifierMappingSrc = \(KeyboardMap.source);}
    )
    """
#if STANDARD_F3
    precondition(KeyboardMap.source == 30_064_771_132 && original == 30_064_771_179)
#else
    precondition(KeyboardMap.source == 280_379_760_050_192 && original == 30_064_771_181)
#endif
precondition(KeyboardMap.parse(raw) == original)
precondition(
    KeyboardMap.parse(raw.replacingOccurrences(of: String(original), with: "30064771182"))
        == KeyboardMap.trial)
precondition(
    KeyboardMap.parse(raw.replacingOccurrences(of: String(original), with: "30064771183")) == nil)
precondition(KeyboardMap.parse(raw + raw) == nil)
precondition(KeyboardMap.parse(raw.replacingOccurrences(of: String(KeyboardMap.source), with: "99")) == nil)
precondition(KeyboardMap.parse(raw.replacingOccurrences(of: ";}", with: ";extra=1;}")) == nil)
precondition(KeyboardMap.parse("") == nil)
let registry = "RegistryID  Key  Value\nabc002   UserKeyMapping   "
precondition(KeyboardMap.parse(registry + "(null)") == KeyboardMap.stock)
precondition(KeyboardMap.parse(registry + "( )") == KeyboardMap.stock)
precondition(KeyboardMap.parse(registry + "()\n" + registry + "()") == nil)
precondition(KeyboardMap.parse("UserKeyMapping (null)") == nil)
precondition(KeyboardMap.parse(registry + "unknown") == nil)
precondition(Setup(ids: Array(1...6), original: original).valid)
precondition(Setup(ids: Array(1...6), original: KeyboardMap.stock).valid)
precondition(!Setup(ids: Array(1...6), original: KeyboardMap.trial).valid)
precondition(!Setup(ids: [1, 2, 3, 4, 4, 6], original: KeyboardMap.stock).valid)
precondition(!Setup(ids: [0, 2, 3, 4, 5, 6], original: KeyboardMap.stock).valid)
print("PASS  Guarded built-in mapping parser and device-specific baseline")
#if TEST_HID
    var actual = raw
    var writes = 0
    KeyboardMap.simulatedHID = { args in
        if args == ["--get", "UserKeyMapping"] { return actual }
        guard args.count == 2, args.first == "--set",
            let data = args[1].data(using: .utf8),
            let message = try? JSONSerialization.jsonObject(with: data) as? [String: [[String: Int]]],
            let mappings = message["UserKeyMapping"], mappings.count <= 1
        else { preconditionFailure("Invalid mapping command") }
        writes += 1
        if let row = mappings.first {
            precondition(row["HIDKeyboardModifierMappingSrc"] == KeyboardMap.source && row.count == 2)
            let destination = row["HIDKeyboardModifierMappingDst"]!
            actual = raw.replacingOccurrences(of: String(original), with: String(destination))
        } else {
            actual = registry + "()"
        }
        return ""
    }
    for baseline in [original, KeyboardMap.stock] {
        actual = baseline == original ? raw : registry + "(null)"
        let prior = writes
        precondition(KeyboardMap.current() == baseline)
        precondition(KeyboardMap.change(from: baseline, to: KeyboardMap.trial, baseline: baseline))
        precondition(KeyboardMap.current() == KeyboardMap.trial)
        precondition(KeyboardMap.restore(baseline) && KeyboardMap.current() == baseline)
        precondition(KeyboardMap.restore(baseline) && writes == prior + 2)
    }
    let previousWrites = writes
    actual = raw + raw
    precondition(!KeyboardMap.restore(original) && writes == previousWrites)
    actual = raw.replacingOccurrences(of: String(original), with: "30064771180")
    precondition(!KeyboardMap.restore(original) && writes == previousWrites)
    actual = raw
    precondition(!KeyboardMap.change(from: original, to: KeyboardMap.trial, baseline: KeyboardMap.trial))
    precondition(writes == previousWrites)
    print("PASS  Simulated activation, verified rollback, idempotent restore and foreign mapping refusal")
#endif
for role in Role.allCases {
    guard let pair = numberedEvents(role) else { preconditionFailure("Could not create test events") }
    let expected = Int64(SpaceSnapshot.codes[role.rawValue - 1])
    precondition(pair.down.getIntegerValueField(.keyboardEventKeycode) == expected)
    precondition(pair.up.getIntegerValueField(.keyboardEventKeycode) == expected)
    precondition(pair.down.type == .keyDown && pair.down.flags == .maskControl)
    precondition(pair.up.type == .keyUp && pair.up.flags.isEmpty)
}
print("PASS  All numbered events release Control without posting any test input")
let ordinary = (1...6).map { ["type": 0, "ManagedSpaceID": $0] }
let keys = [18, 19, 20, 21, 23, 22]
var shortcuts = [String: Record]()
for i in 0...5 {
    shortcuts[String(118 + i)] = ["enabled": true, "value": ["parameters": [65535, keys[i], 262144]]]
}
func snapshot(_ spaces: [Record], _ position: Int, fixed: Bool = true, live: LiveSpace? = nil) -> SpaceSnapshot
{
    let main: Record = [
        "Display Identifier": "Main", "Spaces": spaces,
        "Current Space": ["type": 0, "ManagedSpaceID": position],
    ]
    return SpaceSnapshot(
        spaces: ["SpacesDisplayConfiguration": ["Management Data": ["Monitors": [main]]]],
        dock: ["mru-spaces": !fixed], shortcuts: ["AppleSymbolicHotKeys": shortcuts], live: live)
}
func live(_ rows: [Record], _ current: Int) -> LiveSpace {
    LiveSpace.parse([["Spaces": rows, "Current Space": ["type": 0, "ManagedSpaceID": current]]])
}
for i in 1...6 {
    // The saved desktop stays at 1 while the live desktop advances.
    let valid = snapshot(ordinary, 1, live: live(ordinary, i))
    precondition(valid.keys.count == 6 && valid.ids.count == 6 && valid.activeSlot == i)
    precondition(snapshot(ordinary, i).activeSlot == nil)
}
let reversed = Array(ordinary.reversed())
precondition(snapshot(ordinary, 1, live: live(reversed, 1)).ids.isEmpty)
precondition(snapshot(ordinary, 1, live: live(ordinary, 33)).activeSlot == nil)
precondition(snapshot(ordinary + [ordinary[0]], 1).ids.isEmpty)
var mixed: [Record] = ordinary
mixed.insert(["type": 4, "ManagedSpaceID": 41], at: 1)
mixed.append(["type": 4, "ManagedSpaceID": 42])
for pos in 1...6 {
    let s = snapshot(mixed, 1, live: live(mixed, pos))
    precondition(s.activeSlot == pos && s.ids == Array(1...6))
}
precondition(snapshot(mixed, 1, live: live(mixed, 41)).ids.isEmpty)
precondition(snapshot(mixed, 1, live: live(mixed, 42)).ids.isEmpty)
precondition(snapshot(mixed, 1).ids.isEmpty)
precondition(snapshot(mixed, 1, live: live(mixed, 900)).ids.isEmpty)
precondition(snapshot(mixed + [["type": 3, "ManagedSpaceID": 88]], 1, live: live(mixed, 1)).ids.isEmpty)
precondition(snapshot(mixed + [["type": 4, "ManagedSpaceID": 1]], 1, live: live(mixed, 1)).ids.isEmpty)
// A full-screen app added after setup must not disable the original desktop
// order. Coming back from that app must not require closing its full-screen Space.
let withApp: [Record] = ordinary + [["type": 4, "ManagedSpaceID": 77]]
for position in 1...6 {
    let from = snapshot(withApp, 1, live: live(withApp, position))
    precondition(from.ids == Array(1...6) && from.activeSlot == position)
}
precondition(snapshot(withApp, 1, live: live(withApp, 77)).ids.isEmpty)
precondition(snapshot(ordinary, 1, live: live(withApp, 77)).ids.isEmpty)
precondition(snapshot(withApp, 1, live: live(withApp, 3)).activeSlot == 3)
precondition(snapshot(withApp, 1, live: live(reversed, 1)).ids.isEmpty)
precondition(snapshot(withApp, 1, live: live(withApp, 99)).ids.isEmpty)
precondition(snapshot(withApp, 1).ids.isEmpty)
precondition(snapshot(withApp, 1, live: live(ordinary, 3)).activeSlot == 3)
print("PASS  Separate full-screen Spaces, active-app pause, ordinary return and blocked ambiguous states")
precondition(snapshot(ordinary, 1, live: LiveSpace.parse([[:], [:]])).ids.isEmpty)
precondition(!snapshot(ordinary, 1, fixed: false).fixed)
var observation = Observation()
precondition(observation.sample(1, expected: .build, last: false) == nil)
precondition(observation.sample(1, expected: .build, last: false) == nil)
precondition(observation.sample(2, expected: .build, last: false) == nil)
precondition(observation.sample(2, expected: .build, last: false) == 2)
precondition(observation.sample(2, expected: nil, last: true) == 2)
precondition(observation.sample(nil, expected: nil, last: true) == nil)
precondition(observation.sample(3, expected: .build, last: false) == nil)
precondition(observation.sample(3, expected: .build, last: true) == 3)
precondition(observation.sample(7, expected: nil, last: false) == nil)
precondition(observation.sample(7, expected: nil, last: true) == nil)
print("PASS  Stable live readings, duplicate events, missed switches, no cached fallback")
shortcuts["120"] = ["enabled": false, "value": ["parameters": [65535, 20, 262144]]]
precondition(snapshot(ordinary, 1).keys.count == 5)
shortcuts["120"] = ["enabled": true, "value": ["parameters": [65535, 20, 131072]]]
precondition(snapshot(ordinary, 1).keys.count == 5)
print("PASS  Reject stale indices, extra desktops and modified shortcut evidence")
var cycle = WorkspaceCycle(input: .f19)
func confirmSnapshot(_ current: Role?) -> Intent? {
    let ticket = cycle.beginRead()
    return cycle.settle(
        ticket,
        with: Evidence(
            order: Role.allCases, activeMatches: current.map { [$0] } ?? [],
            singleBuiltInDisplay: true, fixedOrderVerified: true, singleHandlerForBothKeys: true,
            verifiedDirectTargets: Set(Role.allCases)))
}
_ = confirmSnapshot(.mail)
for (modifier, sequence) in [(Modifiers.none, [2, 3, 4, 5, 6, 1]), (.shift, [6, 5, 4, 3, 2, 1])] {
    for i in 0..<12 {
        precondition(cycle.down(.f18) == nil)
        let request = cycle.down(.f19, modifier)!
        precondition(request.target.rawValue == sequence[i % 6])
        precondition(cycle.down(.f19, modifier) == nil)
        cycle.up(.f19)
        precondition(confirmSnapshot(request.target) == nil)
    }
}
_ = confirmSnapshot(nil)
precondition(cycle.down(.f19) == nil)
cycle.up(.f19)
precondition(cycle.confirm(.remote, for: cycle.confirmation!) && cycle.pending == nil)
precondition(cycle.down(.f19)?.target == .mail)
print("PASS  24 simulated F19/Shift-F19 steps, repeat suppression, F18 isolation, manual recovery and wrap")

cycle.up(.f19)
precondition(cycle.down(.f19) == nil)
cycle.up(.f19)
let stale = cycle.beginRead()
let fresh = cycle.beginRead()
precondition(cycle.settle(stale, with: Evidence()) == nil && cycle.pending != nil)
precondition(cycle.label == "Checking workspace…")
let evidence = Evidence(
    order: Role.allCases, activeMatches: [.review],
    singleBuiltInDisplay: true, fixedOrderVerified: true, singleHandlerForBothKeys: true,
    verifiedDirectTargets: Set(Role.allCases))
precondition(cycle.settle(fresh, with: evidence) == nil)
precondition(!cycle.ready && cycle.pending == nil && cycle.confirmed == .review)
precondition(cycle.confirmation == fresh)
precondition(!cycle.confirm(.review, for: stale))
precondition(!cycle.confirm(.build, for: fresh, observed: .build))
precondition(!cycle.confirm(.review, for: fresh, observed: .build))
precondition(cycle.confirm(.review, for: fresh, observed: .review))
precondition(cycle.pending == nil && cycle.ready && cycle.confirmation == nil)
precondition(!cycle.confirm(.review, for: fresh))
precondition(confirmSnapshot(nil) == nil)
let unknown = cycle.confirmation!
precondition(!cycle.confirm(.build, for: unknown, observed: .remote))
precondition(cycle.confirm(.remote, for: unknown, observed: .remote))
precondition(cycle.pending == nil && cycle.confirmed == .remote)
precondition(confirmSnapshot(nil) == nil)
let previousUnknown = cycle.confirmation!
precondition(confirmSnapshot(nil) == nil && cycle.confirmation != previousUnknown)
precondition(!cycle.confirm(.mail, for: previousUnknown))
precondition(cycle.label == "Workspace unknown" && !cycle.ready)
precondition(confirmSnapshot(.review) == nil && cycle.ready)
print("PASS  Manual confirmation, reappearing live identity, conflicts and generation changes")
let lost = cycle.down(.f19)!
cycle.up(.f19)
precondition(cycle.down(.f19, .shift) == nil)
cycle.up(.f19)
cycle.expire(lost)
precondition(cycle.label == "Workspace unknown" && cycle.pending == nil)
precondition(confirmSnapshot(.review) == nil && cycle.ready)
precondition(cycle.down(.f19, .none, repeatEvent: true) == nil)
let move = cycle.down(.f19)!
cycle.up(.f19)
precondition(move.target == .monitor)
precondition(cycle.down(.f19, .shift) == nil)
cycle.up(.f19)
let queued = confirmSnapshot(.monitor)
precondition(queued?.target == .review)
precondition(confirmSnapshot(.review) == nil && cycle.ready)
print("PASS  Obsolete reads, expiry, dropped mismatched queues and ordered rapid presses")

#if GUIDED_SETUP
    precondition(GuideStage(["--guide-order"]) == .order)
    precondition(GuideStage(["--guide-spaces", "extra"]) == nil && GuideStage([]) == nil)
    let originalGuide = GuideOriginal(
        original: KeyboardMap.f16, ordinary: [22], fullScreen: [6, 7],
        fixed: false, numbers: [])
    precondition(originalGuide.agrees(with: [22, 23], fullScreen: [6, 7], current: 22))
    precondition(!originalGuide.agrees(with: [22, 23], fullScreen: [6, 8], current: 22))
    precondition(!originalGuide.agrees(with: [22, 23], fullScreen: [6, 7], current: 6))
    precondition(!originalGuide.agrees(with: [23, 22], fullScreen: [6, 7], current: 23))
    precondition(!originalGuide.agrees(with: [22, 6], fullScreen: [6, 7], current: 22))
    precondition(GuideOriginal.growth(from: [22], to: [22, 23]))
    precondition(!GuideOriginal.growth(from: [22], to: [22, 23, 24]))
    precondition(!GuideOriginal.growth(from: Array(1...6), to: Array(1...7)))
    precondition(!GuideOriginal.growth(from: [22, 23], to: [22, 24, 23]))
    precondition(
        Guide.orderLabel(
            Guide.clean(
                "Менять расположение рабочих пространств Spaces в зависимости от недавнего использования")))
    precondition(
        !Guide.orderLabel(
            "when switching to an application, switch to a space with open windows for the application"))
    precondition(Guide.systemOwner("com.apple.WindowManager", "/System/Library/CoreServices/WindowManager.app"))
    precondition(Guide.systemOwner("com.apple.dock", "/System/Library/CoreServices/Dock.app"))
    precondition(!Guide.systemOwner("com.apple.WindowManager", "/Applications/WindowManager.app"))
    precondition(!Guide.systemOwner("com.apple.dock", "/System/Library/CoreServices/WindowManager.app"))
    precondition(!Guide.systemOwner("other", "/System/Library/CoreServices/Dock.app"))
    precondition(Guide.addLabel(Guide.clean("добавить Рабочий стол")))
    precondition(!Guide.addLabel(Guide.clean("удалить Рабочий стол")))
    for n in 1...6 {
        precondition(Guide.numberLabel(Guide.clean("Перейти на Рабочий стол \(n)"), n))
        precondition(Guide.numberLabel(Guide.clean("Switch to Desktop \(n)"), n))
        precondition(!Guide.numberLabel(Guide.clean("Switch to Desktop \(n)0"), n))
    }
    precondition(Guide.noConflicts([:]))
    let occupied: Record = ["enabled": true, "value": ["parameters": [65535, 18, 1 << 18]]]
    precondition(!Guide.noConflicts(["33": occupied]) && Guide.noConflicts(["118": occupied]))
    precondition(!Guide.noConflicts(["119": occupied]))
    let stops = Guide.steps.reduce([Role.mail]) { list, dir in list + [list.last!.step(dir)] }
    precondition(stops.map(\.rawValue) == [1, 2, 3, 4, 5, 6, 1, 6, 1])
    print("PASS  Setup guards, localized control matching, shortcut conflicts and bounded route")
#endif

#if GUIDED_SETUP
    func exerciseRoute(failure: String? = nil) -> (Bool, Int) {
        var queue = [() -> Void]()
        var attempts = 0
        var current = Role.mail
        var requests = 0
        var complete: Bool?
        var samples = 0
        let check = RouteCheck(
            schedule: { delay, callback in
                precondition(delay > 0)
                queue.append(callback)
            },
            reading: { role in
                samples += 1
                if failure == "late-change" && samples == 3 { return nil }
                return current == role ? requests : nil
            },
            post: { direction in
                attempts += 1
                if failure == "denied" { return false }
                if failure == "lost" { return true }
                // The app has to get another turn to dispatch the actual press.
                queue.append {
                    requests += failure == "extra" ? 2 : 1
                    current = current.step(direction)
                }
                return true
            },
            trace: { _ in },
            finish: { success, _ in
                precondition(complete == nil)
                complete = success
            })
        check.start()
        if failure != "denied" { precondition(complete == nil && attempts == 1) }
        while !queue.isEmpty { queue.removeFirst()() }
        precondition(complete != nil)
        return (complete!, attempts)
    }
    precondition(exerciseRoute() == (true, 8))
    for bad in ["lost", "extra", "late-change", "denied"] {
        precondition(exerciseRoute(failure: bad) == (false, 1))
    }
    print("PASS  Nonblocking round trip, missed and duplicate presses, late disagreement and refused input")
#endif

#if STANDARD_F3
    for role in Role.allCases {
        precondition(
            SwitchLabel.roleForDisplay(enabled: true, ready: true, requested: role, confirmed: role) == role)
        precondition(
            SwitchLabel.roleForDisplay(enabled: false, ready: true, requested: role, confirmed: role) == nil)
        precondition(
            SwitchLabel.roleForDisplay(enabled: true, ready: false, requested: role, confirmed: role) == nil)
        precondition(
            SwitchLabel.roleForDisplay(enabled: true, ready: true, requested: nil, confirmed: role) == nil)
        precondition(
            SwitchLabel.roleForDisplay(
                enabled: true, ready: true, requested: role, confirmed: role.step(.forward)) == nil)
    }
    print(
        "PASS  Feedback only for confirmed requested destinations, with opt-out and no guess on an unknown Space"
    )
#endif

runRestoreProgressTests()
try runLayoutCases()
runLayoutControllerCases()
runLayoutDragCases()
if ProcessInfo.processInfo.environment["ND01_CHECK_VIEWS"] == "1" { runLayoutViewCases() }
