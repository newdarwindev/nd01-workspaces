import AppKit
import Foundation

let raw = """
    RegistryID  Key  Value
    abc001   UserKeyMapping   (
      {HIDKeyboardModifierMappingDst = 30064771181; HIDKeyboardModifierMappingSrc = 280379760050192;}
    )
    """
precondition(KeyboardMap.parse(raw) == KeyboardMap.f18)
precondition(KeyboardMap.parse(raw.replacingOccurrences(of: "181;", with: "182;")) == KeyboardMap.trial)
precondition(KeyboardMap.parse(raw.replacingOccurrences(of: "181;", with: "183;")) == nil)
precondition(KeyboardMap.parse(raw + raw) == nil)
precondition(KeyboardMap.parse(raw.replacingOccurrences(of: "192;", with: "198;")) == nil)
precondition(KeyboardMap.parse(raw.replacingOccurrences(of: ";}", with: ";extra=1;}")) == nil)
precondition(KeyboardMap.parse("") == nil)
let registry = "RegistryID  Key  Value\nabc002   UserKeyMapping   "
precondition(KeyboardMap.parse(registry + "(null)") == KeyboardMap.stock)
precondition(KeyboardMap.parse(registry + "( )") == KeyboardMap.stock)
precondition(KeyboardMap.parse(registry + "()\n" + registry + "()") == nil)
precondition(KeyboardMap.parse("UserKeyMapping (null)") == nil)
precondition(KeyboardMap.parse(registry + "unknown") == nil)
precondition(Setup(ids: Array(1...6), original: KeyboardMap.f18).valid)
precondition(Setup(ids: Array(1...6), original: KeyboardMap.stock).valid)
precondition(!Setup(ids: Array(1...6), original: KeyboardMap.trial).valid)
precondition(!Setup(ids: [1, 2, 3, 4, 4, 6], original: KeyboardMap.stock).valid)
precondition(!Setup(ids: [0, 2, 3, 4, 5, 6], original: KeyboardMap.stock).valid)
print("PASS  Guarded built-in mapping parser and device-specific baseline")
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
precondition(snapshot(ordinary + [["type": 4, "ManagedSpaceID": 7]], 1).ids.isEmpty)
precondition(snapshot(ordinary, 1, live: live(ordinary + [["type": 4, "ManagedSpaceID": 7]], 1)).ids.isEmpty)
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
print("PASS  Reject stale indices, extra/full-screen entries and modified shortcut evidence")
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
