import Foundation

// A transfer has one verified source, one destination and the same time limit as
// its enclosing restore. Each pulse can perform at most one pointer action.
struct DragRequest {
    let rule: LayoutRule
    let from: LayoutMatch
    let desktop: Int
    let frame: CGRect
    let context: LayoutAccess.Context
    let follow: Bool
    let allowed: () -> Bool
    let checkpoint: (LayoutMatch) -> Void
}

enum DragResult: Equatable {
    case busy
    case landed(LayoutMatch)
    case interrupted
    case failed(String)
}

protocol DragDriving: AnyObject {
    var quiet: Bool { get }
    var uninterrupted: Bool { get }
    func startWatching()
    func current() -> Int?
    func observe() -> LayoutMatch?
    func switchTo(_ slot: Int) -> Bool
    func raise() -> Bool
    func pointAtBar() -> Bool
    func press() -> Bool
    func drag(final: Bool) -> Bool
    func release()
    func restorePointer()
    func arrange(_ current: LayoutMatch) -> String?
    func restoreFocus()
}

final class LayoutDrag {
    private enum Phase {
        case wait, source, raise, bar, down, halfway, full, destination, released
        case checking, placing, confirm, returning
    }
    private let request: DragRequest
    private let device: DragDriving
    private let start: TimeInterval
    private var phase = Phase.wait
    private var earliest: TimeInterval
    private var limit: TimeInterval
    private var done: DragResult?
    private var stable: LayoutMatch?
    private var held = false
    private var firstArrival: TimeInterval?
    private var placementIssue: String?
    private var barChecks = 0

    init(_ job: DragRequest, now: TimeInterval, device: DragDriving) {
        request = job
        self.device = device
        start = now
        earliest = now
        limit = now + 2.5
    }

    private func finish(_ result: DragResult) -> DragResult {
        if let done { return done }
        done = result
        if held {
            device.release()
            held = false
        }
        return result
    }

    func cancel() { _ = finish(.interrupted) }
    deinit { if held { device.release() } }

    private func next(
        _ new: Phase, _ now: TimeInterval, after: TimeInterval = 0.08,
        within: TimeInterval = 1.2
    ) -> DragResult {
        phase = new
        earliest = now + after
        limit = now + within
        firstArrival = nil
        return .busy
    }

    private func settled(_ now: TimeInterval, span: TimeInterval) -> Bool {
        if let firstArrival { return now - firstArrival >= span }
        firstArrival = now
        return false
    }

    func advance(now: TimeInterval) -> DragResult {
        if let done { return done }
        let source = request.from
        let destination = request.desktop
        let origin = request.context.active
        guard request.rule.dragEnabled, request.rule.isValid,
            (1...6).contains(destination), destination != source.desktop,
            request.context.work.contains(request.frame), request.allowed()
        else { return finish(.interrupted) }
        if phase != .wait && !device.uninterrupted { return finish(.interrupted) }
        guard now < limit, now - start < 10 else { return finish(.failed("Desktop move stopped")) }
        guard now >= earliest else { return .busy }
        guard let active = device.current() else { return finish(.interrupted) }
        switch phase {
        case .wait:
            guard active == origin, device.observe() == source else { return finish(.interrupted) }
            guard device.quiet else { return .busy }
            device.startWatching()
            if source.desktop != active {
                guard device.switchTo(source.desktop) else { return finish(.interrupted) }
                return next(.source, now, within: 1.9)
            }
            return next(.raise, now)
        case .source:
            guard active == source.desktop || active == origin else { return finish(.interrupted) }
            guard active == source.desktop, settled(now, span: 0.43) else { return .busy }
            return next(.raise, now)
        case .raise:
            guard active == source.desktop, device.observe() == source, device.raise() else {
                return finish(.failed("Check the source window"))
            }
            return next(.bar, now, after: 0.48)
        case .bar:
            guard active == source.desktop, device.observe() == source else { return finish(.interrupted) }
            // Raising an application can briefly remove its AX window.
            // Wait for a usable reference before posting any pointer event.
            if !device.pointAtBar() {
                barChecks += 1
                guard device.uninterrupted, barChecks < 3 else {
                    return finish(.failed("No safe title bar · use Mission Control"))
                }
                earliest = now + 0.18
                return .busy
            }
            return next(.down, now)
        case .down:
            guard active == source.desktop, device.observe() == source, device.press() else {
                return finish(.interrupted)
            }
            held = true
            return next(.halfway, now, after: 0.12)
        case .halfway:
            guard active == source.desktop, device.drag(final: false) else { return finish(.interrupted) }
            return next(.full, now, after: 0.10)
        case .full:
            guard active == source.desktop, device.drag(final: true) else { return finish(.interrupted) }
            return next(.destination, now, after: 0.17)
        case .destination:
            guard active == source.desktop, let moved = device.observe(), moved.id == source.id,
                moved.desktop == source.desktop, moved.frame.size == source.frame.size,
                abs(moved.frame.minX - source.frame.minX - 8) <= 3,
                abs(moved.frame.minY - source.frame.minY - 11) <= 3
            else { return finish(.failed("Title bar did not move · use Mission Control")) }
            request.checkpoint(moved)
            guard device.switchTo(destination) else { return finish(.interrupted) }
            return next(.released, now, within: 1.9)
        case .released:
            guard active == source.desktop || active == destination else { return finish(.interrupted) }
            guard active == destination, settled(now, span: 0.29) else { return .busy }
            device.release()
            held = false
            return next(.checking, now, after: 0.70)
        case .checking:
            guard active == destination, let landed = device.observe(), landed.id == source.id,
                landed.desktop == destination
            else { return finish(.failed("Check the window in Mission Control")) }
            request.checkpoint(landed)
            stable = landed
            device.restorePointer()
            return next(.placing, now, after: 0.16)
        case .placing:
            guard active == destination, let landed = device.observe(), landed == stable else {
                return finish(.interrupted)
            }
            stable = nil
            placementIssue = device.arrange(landed)
            guard done == nil, request.allowed() else { return finish(.interrupted) }
            return next(.confirm, now, after: 0.28, within: 4.0)
        case .confirm:
            guard active == destination, let live = device.observe(), live.id == source.id,
                live.desktop == destination
            else { return finish(.failed("Check the new pane")) }
            if live.fits(request.frame) {
                placementIssue = nil
            } else if placementIssue == nil {
                placementIssue = "Check the new pane"
            }
            if stable != live {
                stable = live
                earliest = now + 0.16
                return .busy
            }
            if placementIssue == nil { request.checkpoint(live) }
            if request.follow || origin == destination {
                return finish(placementIssue.map(DragResult.failed) ?? .landed(live))
            }
            guard device.switchTo(origin) else { return finish(.interrupted) }
            return next(.returning, now, within: 1.9)
        case .returning:
            guard active == destination || active == origin else { return finish(.interrupted) }
            guard active == origin, settled(now, span: 0.43) else { return .busy }
            guard let stable, device.observe() == stable else { return finish(.failed("Window moved again")) }
            device.restoreFocus()
            return finish(placementIssue.map(DragResult.failed) ?? .landed(stable))
        }
    }
}
