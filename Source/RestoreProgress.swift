import Foundation

// In-memory progress for the sign-in restore pass. The caller supplies a
// monotonic time (for example, ProcessInfo.processInfo.systemUptime).
struct RestoreProgress {
    static let budget: TimeInterval = 15

    enum Outcome: Equatable {
        case running
        case restored
        case cancelled
        case timedOut
    }

    enum State: Equatable {
        case ready
        case waiting(reason: String)
        case skipped(reason: String)
        case timedOut(reason: String)
    }

    let started: TimeInterval
    private(set) var outcome: Outcome
    private(set) var pending: [Role: String]
    private var states: [Role: State]

    init(started: TimeInterval, pending: [Role: String]) {
        precondition(started.isFinite, "Restore start must be a finite monotonic time")
        precondition(started <= Double.greatestFiniteMagnitude - Self.budget)

        let reasons = Self.cleaned(pending)
        self.started = started
        self.pending = reasons
        self.states = Dictionary(
            uniqueKeysWithValues: Role.allCases.map { role in
                (role, reasons[role].map(State.waiting(reason:)) ?? .ready)
            })
        self.outcome = reasons.isEmpty ? .restored : .running
    }

    func state(for role: Role) -> State {
        states[role] ?? .ready
    }

    // Rounding up keeps the visible countdown at 1 through the final partial
    // second; it reaches 0 at the exact timeout boundary.
    func secondsRemaining(now: TimeInterval) -> Int {
        Self.check(now)
        let remaining = max(0, started + Self.budget - now)
        return Int(ceil(min(Self.budget, remaining)))
    }

    // A native status item can render this text directly. Reasons are short
    // aliases supplied by the caller, never window titles.
    func message(for role: Role, now: TimeInterval) -> String {
        switch state(for: role) {
        case .ready:
            return "\(role.label) · Ready"
        case .waiting(let reason):
            return "\(role.label) · Waiting · \(reason) · \(secondsRemaining(now: now))s left"
        case .skipped(let reason):
            return "\(role.label) · Skipped · \(reason)"
        case .timedOut(let reason):
            return "\(role.label) · Timed out · \(reason)"
        }
    }

    var outcomeMessage: String {
        switch outcome {
        case .running: "Restoring workspaces"
        case .restored: "Restored"
        case .cancelled: "Cancelled"
        case .timedOut: "Timed out"
        }
    }

    func summaryMessage(now: TimeInterval) -> String {
        switch outcome {
        case .running:
            return "Restoring · \(secondsRemaining(now: now))s remaining"
        case .restored:
            return "Restored"
        case .cancelled:
            return "Cancelled"
        case .timedOut:
            let unresolved = Role.allCases.compactMap { role -> String? in
                guard case .timedOut(let reason) = state(for: role) else { return nil }
                return "\(role.label) · \(reason)"
            }
            return unresolved.isEmpty ? "Timed out" : "Timed out · \(unresolved.joined(separator: ", "))"
        }
    }

    // Replaces the unresolved set with a fresh observation. A missing role is
    // deliberately empty or already ready. Deadline is checked first, so a
    // callback at exactly 15 seconds cannot beat timeout.
    mutating func update(pending next: [Role: String], now: TimeInterval) {
        advance(now: now)
        guard outcome == .running else { return }

        let reasons = Self.cleaned(next)
        pending = reasons
        for role in Role.allCases {
            states[role] = reasons[role].map(State.waiting(reason:)) ?? .ready
        }
        if reasons.isEmpty { outcome = .restored }
    }

    // Cancellation at 14.999 seconds is final. At or beyond 15.000 seconds,
    // the deadline check wins and unresolved roles are reported as timed out.
    mutating func cancel(now: TimeInterval) {
        advance(now: now)
        guard outcome == .running else { return }

        for role in pending.keys {
            states[role] = .skipped(reason: "Cancelled")
        }
        pending.removeAll()
        outcome = .cancelled
    }

    mutating func advance(now: TimeInterval) {
        Self.check(now)
        guard outcome == .running, now >= started + Self.budget else { return }

        for (role, reason) in pending {
            states[role] = .timedOut(reason: reason)
        }
        pending.removeAll()
        outcome = .timedOut
    }

    private static func cleaned(_ values: [Role: String]) -> [Role: String] {
        Dictionary(
            uniqueKeysWithValues: values.compactMap { role, value in
                let oneLine =
                    value
                    .components(separatedBy: .newlines).joined(separator: " ")
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                let reason = oneLine.isEmpty ? "Awaiting readiness" : String(oneLine.prefix(72))
                return (role, reason)
            })
    }

    private static func check(_ now: TimeInterval) {
        precondition(now.isFinite, "Restore time must be a finite monotonic value")
    }
}
