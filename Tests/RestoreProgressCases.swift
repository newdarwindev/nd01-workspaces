func runRestoreProgressTests() {
    let allRoles = Role.allCases
    precondition(allRoles.count == 6)

    // Omitted roles are explicitly empty and therefore ready immediately.
    let empty = RestoreProgress(started: 100, pending: [:])
    precondition(empty.outcome == .restored)
    precondition(allRoles.allSatisfy { empty.state(for: $0) == .ready })
    precondition(empty.secondsRemaining(now: 100) == 15)

    // Every waiting role shares the one sign-in deadline and a concise reason.
    var run = RestoreProgress(
        started: 20,
        pending: [.mail: "Inbox", .career: "Tracker", .remote: "Remote session"])
    precondition(run.outcome == .running)
    precondition(run.pending.count == 3)
    precondition(run.state(for: .build) == .ready)
    precondition(run.state(for: .remote) == .waiting(reason: "Remote session"))
    precondition(run.secondsRemaining(now: 20) == 15)
    precondition(run.secondsRemaining(now: 34.001) == 1)
    precondition(run.secondsRemaining(now: 35) == 0)
    precondition(run.message(for: .mail, now: 20).contains("Waiting · Inbox"))
    precondition(run.message(for: .monitor, now: 20).contains("Ready"))
    precondition(run.summaryMessage(now: 20).contains("15s remaining"))

    // A completed observation before the boundary can finish the whole run.
    run.update(pending: [.mail: "Inbox", .remote: "Remote session"], now: 34.999)
    precondition(run.outcome == .running)
    precondition(run.state(for: .career) == .ready)
    run.update(pending: [:], now: 34.999)
    precondition(run.outcome == .restored)
    run.update(pending: [.mail: "late callback"], now: 35)
    precondition(run.outcome == .restored)
    precondition(run.state(for: .mail) == .ready)

    // Cancellation immediately before the deadline stays final; pending roles
    // become skipped and late updates cannot restart the run.
    var cancelled = RestoreProgress(started: 10, pending: [.build: "Editor"])
    cancelled.cancel(now: 24.999)
    precondition(cancelled.outcome == .cancelled)
    precondition(cancelled.state(for: .build) == .skipped(reason: "Cancelled"))
    cancelled.advance(now: 40)
    cancelled.update(pending: [:], now: 41)
    precondition(cancelled.outcome == .cancelled)
    precondition(cancelled.message(for: .build, now: 41).contains("Skipped · Cancelled"))

    // At the exact boundary timeout wins over both a completion and Cancel.
    var boundaryUpdate = RestoreProgress(started: 5, pending: [.review: "Diff"])
    boundaryUpdate.update(pending: [:], now: 20)
    precondition(boundaryUpdate.outcome == .timedOut)
    precondition(boundaryUpdate.state(for: .review) == .timedOut(reason: "Diff"))
    boundaryUpdate.update(pending: [:], now: 21)
    precondition(boundaryUpdate.outcome == .timedOut)

    var boundaryCancel = RestoreProgress(started: 5, pending: [.monitor: "Status"])
    boundaryCancel.cancel(now: 20)
    precondition(boundaryCancel.outcome == .timedOut)
    precondition(boundaryCancel.state(for: .monitor) == .timedOut(reason: "Status"))
    precondition(boundaryCancel.outcomeMessage == "Timed out")
    precondition(boundaryCancel.summaryMessage(now: 20).contains("Monitor · Status"))

    print("PASS  Six-role restoration, cancellation, terminal states and exact 15-second deadline")
}
