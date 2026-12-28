import Foundation

// A pass only issues requests. Every success requires a later, separate
// observation of the same process, window, desktop and frame.
struct LayoutUndo {
    let rule: LayoutRule
    let before: LayoutMatch
    let after: LayoutMatch
}

enum LayoutTrigger {
    case manual
    case login
    case created(LayoutMatch)
    case undo([LayoutUndo])

    var allowsLaunch: Bool {
        if case .login = self { return true }
        return false
    }
    var automatic: Bool {
        if case .created = self { return true }
        return false
    }
}

enum LayoutRequest: Equatable {
    case launch
    case place(LayoutMatch, desktop: Int, frame: CGRect)
}

struct LayoutEntry {
    let rule: LayoutRule
    var reason: String? = "Checking"
    var closed = false
    var excluded: String?
    var locked = false
    var sawApp = false
    var requestedLaunch = false
    var requestedMove = false
    var requestedSize = false
    var original: LayoutMatch?
    var intermediate: LayoutMatch?
    var verified: LayoutMatch?
    var confirmAfter: TimeInterval?
    var nextCheck: TimeInterval = 0

    mutating func block(_ message: String) {
        locked = true
        verified = nil
        reason = message
    }

    mutating func inspect(
        _ observation: LayoutObservation, trigger: LayoutTrigger, area: CGRect, now: TimeInterval
    ) -> LayoutRequest? {
        guard !locked, now >= nextCheck, let role = rule.role else { return nil }
        nextCheck = now + 0.28
        if observation != .absent { sawApp = true }
        switch observation {
        case .noWindow:
            if original != nil {
                block("Window closed")
            } else if trigger.automatic || (trigger.allowsLaunch && rule.atLogin) {
                reason = "Waiting for a window"
            } else {
                closed = true
                reason = nil
            }
            return nil
        case .absent:
            if sawApp {
                block("App closed")
            } else if trigger.allowsLaunch, rule.atLogin, rule.mayLaunch {
                reason = "Waiting for app"
                if !requestedLaunch {
                    requestedLaunch = true
                    return .launch
                }
            } else if trigger.automatic {
                block("Window closed")
            } else {
                closed = true
                reason = nil
            }
            return nil
        case .excluded(let note):
            // These windows are explicitly outside the single-window rules.
            // They must not exhaust the login budget or disable other rules.
            if original == nil {
                excluded = note
                reason = nil
            } else {
                block(note)
            }
            return nil
        case .blocked(let note):
            confirmAfter = nil
            reason = note
            return nil
        case .found(let live):
            guard let proposed = rule.pane.frame(in: area, role: role) else {
                block("Pane is too small")
                return nil
            }
            var frame = proposed
            var desktop = rule.desktop
            if case .created(let event) = trigger, original == nil, event != live {
                block("New window changed before placement")
                return nil
            }
            if case .undo(let history) = trigger {
                guard let past = history.first(where: { $0.rule == rule }),
                    past.before.id == live.id, area.contains(past.before.frame),
                    original != nil || live == past.after
                else {
                    block("Window has changed")
                    return nil
                }
                frame = past.before.frame
                desktop = past.before.desktop
            }
            if let original, original.id != live.id {
                block("Window was replaced")
                return nil
            }
            if original == nil { original = live }
            if intermediate != live { intermediate = nil }
            if requestedMove, !requestedSize, live.desktop == desktop, live.frame == original?.frame {
                intermediate = live
            }
            if live.desktop == desktop && live.fits(frame) {
                if let confirmAfter, now >= confirmAfter {
                    verified = live
                    intermediate = nil
                    reason = nil
                } else if confirmAfter == nil {
                    confirmAfter = now + 0.16
                    reason = "Verifying"
                }
                return nil
            }
            if confirmAfter != nil || verified != nil {
                block("Window moved again")
                return nil
            }
            if trigger.automatic, requestedMove, !requestedSize, let original, live.frame != original.frame {
                block("Window moved again")
                return nil
            }
            if live.desktop != desktop {
                guard !requestedMove, !requestedSize else {
                    reason = "Move to desktop \(desktop) in Mission Control"
                    return nil
                }
                requestedMove = true
                reason = rule.dragEnabled ? "Moving to desktop \(desktop)" : "Checking desktop \(desktop)"
            } else {
                guard !requestedSize else {
                    reason = "Check the window size"
                    return nil
                }
                requestedSize = true
                reason = "Checking placement"
            }
            return .place(live, desktop: desktop, frame: frame)
        }
    }
}

// A live run keeps window references only in memory, all under one deadline.
final class LayoutRun {
    let trigger: LayoutTrigger
    private(set) var progress: RestoreProgress
    private(set) var entries: [LayoutEntry]
    private var cursor = 0
    private var pausedReason: String?

    init(_ rules: [LayoutRule], trigger: LayoutTrigger, started: TimeInterval) {
        self.trigger = trigger
        entries = rules.map { LayoutEntry(rule: $0) }
        progress = RestoreProgress(started: started, pending: Self.pending(entries))
    }

    private static func pending(_ entries: [LayoutEntry]) -> [Role: String] {
        var result: [Role: String] = [:]
        for entry in entries {
            guard let role = entry.rule.role, let reason = entry.reason else { continue }
            let name = entry.rule.name
            if let previous = result[role] {
                result[role] = "\(previous), \(name)"
            } else {
                result[role] = "\(name) · \(reason)"
            }
        }
        return result
    }

    // Remember confirmed intermediate geometry even if the deadline arrives
    // between resize and position. Undo still requires the exact live match.
    func checkpoint(_ index: Int, _ actual: LayoutMatch) {
        guard entries.indices.contains(index), entries[index].requestedSize || entries[index].requestedMove,
            entries[index].original?.id == actual.id
        else { return }
        entries[index].intermediate = actual
    }

    var recovery: [LayoutUndo] {
        entries.compactMap {
            guard let original = $0.original, let final = $0.verified ?? $0.intermediate,
                original.id == final.id,
                original != final, $0.requestedMove || $0.requestedSize
            else { return nil }
            return LayoutUndo(rule: $0.rule, before: original, after: final)
        }
    }

    var isRunning: Bool { progress.outcome == .running }

    func permits(_ now: TimeInterval) -> Bool {
        progress.advance(now: now)
        return isRunning
    }

    func cancel(_ now: TimeInterval) { progress.cancel(now: now) }

    func waiting(_ note: String, now: TimeInterval) {
        guard permits(now) else { return }
        pausedReason = note
        progress.update(
            pending: Dictionary(
                uniqueKeysWithValues: Set(entries.compactMap { $0.rule.role })
                    .map { ($0, note) }), now: now)
    }

    func line(for role: Role) -> String {
        let items = entries.filter { $0.rule.role == role }
        if items.isEmpty { return "No rule" }
        if let pausedReason, progress.outcome != .restored { return pausedReason }
        let waiting = items.compactMap { entry in entry.reason.map { "\(entry.rule.name) · \($0)" } }
        if !waiting.isEmpty { return waiting.joined(separator: "  •  ") }
        let excluded = items.compactMap { entry in entry.excluded.map { "\(entry.rule.name) · \($0)" } }
        if !excluded.isEmpty { return "Skipped · " + excluded.joined(separator: "  •  ") }
        let closed = items.filter(\.closed).count
        if closed == items.count { return "No open apps" }
        return closed == 0 ? "Ready" : "Ready · \(closed) closed"
    }

    func next(_ now: TimeInterval) -> Int? {
        guard permits(now), !entries.isEmpty else { return nil }
        for _ in entries.indices {
            let index = cursor
            cursor = (cursor + 1) % entries.count
            let item = entries[index]
            if !item.locked && !item.closed && item.reason != nil && now >= item.nextCheck { return index }
        }
        return nil
    }

    func receive(
        _ index: Int, _ observation: LayoutObservation, area: CGRect, now: TimeInterval,
        recheck: ((LayoutRule) -> (LayoutObservation, TimeInterval))? = nil
    ) -> LayoutRequest? {
        guard permits(now), entries.indices.contains(index), entries[index].reason != nil else { return nil }
        pausedReason = nil
        let result = entries[index].inspect(observation, trigger: trigger, area: area, now: now)
        // A different app may have moved while we waited for the last one.
        // Check earlier successes without issuing another placement request.
        var checked = now
        if let recheck, entries.allSatisfy({ $0.reason == nil }) {
            for prior in entries.indices where prior != index {
                guard let expected = entries[prior].verified else { continue }
                let (live, time) = recheck(entries[prior].rule)
                guard permits(time) else { return nil }
                checked = time
                if live != .found(expected) { entries[prior].block("Window changed after placement") }
            }
        }
        progress.update(pending: Self.pending(entries), now: checked)
        return result
    }

    func block(_ index: Int, _ note: String, now: TimeInterval) {
        guard permits(now), entries.indices.contains(index) else { return }
        entries[index].block(note)
        progress.update(pending: Self.pending(entries), now: now)
    }
}
