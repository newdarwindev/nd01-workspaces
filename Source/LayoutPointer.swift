import AppKit
import ApplicationServices

// Only aggregate counts and pointer position during a transfer. No event tap,
// keyboard contents, titles or screenshots.
struct DragInput {
    static let kinds: [CGEventType] = [
        .keyDown, .keyUp, .flagsChanged, .scrollWheel, .mouseMoved, .leftMouseDown, .leftMouseUp,
        .leftMouseDragged, .rightMouseDown, .rightMouseUp, .rightMouseDragged, .otherMouseDown, .otherMouseUp,
        .otherMouseDragged,
    ]
    static func counts() -> [CGEventType: UInt32] {
        Dictionary(
            uniqueKeysWithValues: kinds.map {
                ($0, CGEventSource.counterForEventType(.hidSystemState, eventType: $0))
            })
    }
    private var previous: [CGEventType: UInt32]
    private var expected = [CGEventType: UInt32]()
    private var posted = [CGEventType: TimeInterval]()
    private(set) var point: CGPoint
    init(_ counts: [CGEventType: UInt32], at point: CGPoint) {
        previous = counts
        self.point = point
    }
    mutating func anticipate(_ type: CGEventType, at target: CGPoint? = nil, now: TimeInterval) {
        expected[type, default: 0] += 1
        posted[type] = now
        if let target { point = target }
    }
    mutating func accept(_ counts: [CGEventType: UInt32], location: CGPoint, now: TimeInterval) -> Bool {
        guard abs(location.x - point.x) <= 2, abs(location.y - point.y) <= 2 else { return false }
        for type in Self.kinds {
            // Counts can trail the visible cursor, especially during an AX
            // activation. Never let a new event extend another type's credit.
            if let sent = posted[type], now - sent > 1.0 { expected[type] = 0 }
            let delta = counts[type, default: 0] &- previous[type, default: 0]
            guard delta <= expected[type, default: 0] else { return false }
            expected[type, default: 0] -= delta
        }
        previous = counts
        return true
    }
}

final class LayoutPointer: DragDriving {
    private let job: DragRequest
    private var input: DragInput?
    private var retained: AXUIElement?
    private var originalPoint: CGPoint?
    private var originalApp: NSRunningApplication?
    private var point: CGPoint?
    private var up: CGEvent?
    private let events = CGEventSource(stateID: .privateState)
    init(_ job: DragRequest) { self.job = job }
    private var cursor: CGPoint? { CGEvent(source: nil)?.location }
    var quiet: Bool {
        LayoutAccess.idle
            && DragInput.kinds.allSatisfy {
                CGEventSource.secondsSinceLastEventType(.hidSystemState, eventType: $0) > 0.7
            }
    }
    func startWatching() {
        originalApp = NSWorkspace.shared.frontmostApplication
        guard let here = cursor else { return }
        originalPoint = here
        input = DragInput(DragInput.counts(), at: here)
    }
    var uninterrupted: Bool {
        guard job.allowed(), CGPreflightPostEventAccess(), AXIsProcessTrusted(), unlockedConsole(),
            let here = cursor, input?.accept(DragInput.counts(), location: here, now: LayoutClock.now) == true
        else { return false }
        let flags: CGEventFlags = [.maskShift, .maskControl, .maskCommand, .maskAlternate, .maskSecondaryFn]
        guard CGEventSource.flagsState(.hidSystemState).intersection(flags).isEmpty else { return false }
        return [CGMouseButton.right, .center].allSatisfy {
            !CGEventSource.buttonState(.hidSystemState, button: $0)
        }
            && (up != nil || !CGEventSource.buttonState(.hidSystemState, button: .left))
    }
    private func context() -> LayoutAccess.Context? {
        guard let live = LayoutAccess.Context.read(), live.order == job.context.order,
            live.work == job.context.work
        else { return nil }
        return live
    }
    func current() -> Int? { context()?.active }
    func observe() -> LayoutMatch? {
        guard let fresh = context(), case .found(let value) = LayoutAccess.locate(job.rule, fresh),
            value.id == job.from.id
        else { return nil }
        return value
    }
    func switchTo(_ slot: Int) -> Bool {
        guard let target = Role(rawValue: slot), current() != nil,
            [job.from.desktop, job.desktop, job.context.active].contains(slot), uninterrupted
        else { return false }
        let now = LayoutClock.now
        input?.anticipate(.keyDown, now: now)
        input?.anticipate(.keyUp, now: now)
        return sendNumberedShortcut(target)
    }
    private func eligible() -> AXUIElement? {
        guard current() == job.from.desktop, observe() == job.from else { return nil }
        // Activation can replace an AX reference. Reacquire only the same
        // process, window number, desktop and frame before any pointer event.
        for _ in 0..<2 {
            if let window = LayoutAccess.eligible(job.from, retained: retained),
                LayoutAccess.bounds(window) == job.from.frame
            {
                retained = window
                return window
            }
            retained = nil
        }
        return nil
    }
    func raise() -> Bool {
        guard let window = eligible(), let app = NSRunningApplication(processIdentifier: job.from.id.pid),
            job.rule.matches(app.bundleURL, identifier: app.bundleIdentifier), uninterrupted
        else { return false }
        if !app.isActive { _ = app.activate(options: []) }
        guard uninterrupted, current() == job.from.desktop else { return false }
        return AXUIElementPerformAction(window, kAXRaiseAction as CFString) == .success
    }
    private func neutral(_ p: CGPoint) -> Bool {
        var hit: AXUIElement?
        guard
            AXUIElementCopyElementAtPosition(AXUIElementCreateSystemWide(), Float(p.x), Float(p.y), &hit)
                == .success,
            let item = hit, let role: String = LayoutAccess.attribute(item, kAXRoleAttribute)
        else { return false }
        var pid: pid_t = 0
        guard AXUIElementGetPid(item, &pid) == .success, pid == job.from.id.pid else { return false }
        let parent: AXUIElement? =
            role == kAXWindowRole ? item : LayoutAccess.attribute(item, kAXWindowAttribute)
        guard let parent, LayoutAccess.number(parent) == job.from.id.number else { return false }
        if role == kAXWindowRole { return true }
        guard role == kAXToolbarRole || role == kAXGroupRole, let bar = LayoutAccess.bounds(item),
            abs(bar.minY - job.from.frame.minY) < 8, bar.width > 70
        else { return false }
        var actions: CFArray?
        return AXUIElementCopyActionNames(item, &actions) == .success && (actions as? [String])?.isEmpty == true
    }
    private func event(_ type: CGEventType, at p: CGPoint) -> CGEvent? {
        guard let events,
            let mouse = CGEvent(
                mouseEventSource: events, mouseType: type, mouseCursorPosition: p, mouseButton: .left)
        else { return nil }
        mouse.flags = []
        if type == .leftMouseDown || type == .leftMouseUp {
            mouse.setIntegerValueField(.mouseEventClickState, value: 1)
        }
        return mouse
    }
    private func post(_ mouse: CGEvent, _ type: CGEventType, at p: CGPoint) {
        input?.anticipate(type, at: p, now: LayoutClock.now)
        mouse.post(tap: .cghidEventTap)
    }
    func pointAtBar() -> Bool {
        let frame = job.from.frame
        guard let window = eligible(), frame.width >= 380,
            let close: AXUIElement = LayoutAccess.attribute(window, kAXCloseButtonAttribute),
            let box = LayoutAccess.bounds(close), (7...50).contains(box.midY - frame.minY)
        else { return false }
        for dy: CGFloat in [10, 13, 8, min(18, box.midY - frame.minY)] {
            for ratio: CGFloat in [0.68, 0.34, 0.72, 0.40, 0.53, 0.77, 0.23, 0.81] {
                let p = CGPoint(x: (frame.minX + frame.width * ratio).rounded(), y: frame.minY + dy)
                guard p.x > frame.minX + 110, p.x < frame.maxX - 70,
                    job.context.work.insetBy(dx: 16, dy: 6).contains(p), neutral(p)
                else { continue }
                guard let move = event(.mouseMoved, at: p), uninterrupted else { return false }
                point = p
                post(move, .mouseMoved, at: p)
                return true
            }
        }
        return false
    }
    func press() -> Bool {
        guard let point, eligible() != nil, neutral(point),
            let down = event(.leftMouseDown, at: point), let release = event(.leftMouseUp, at: point),
            uninterrupted
        else { return false }
        up = release
        post(down, .leftMouseDown, at: point)
        return true
    }
    func drag(final: Bool) -> Bool {
        guard up != nil, let point, current() == job.from.desktop else { return false }
        let next = CGPoint(x: point.x + (final ? 8 : 4), y: point.y + (final ? 11 : 6))
        guard let move = event(.leftMouseDragged, at: next), uninterrupted else { return false }
        post(move, .leftMouseDragged, at: next)
        return true
    }
    func release() {
        // Pair a press even after cancellation, timeout or a permission change.
        guard let release = up else { return }
        up = nil
        let here = cursor ?? input?.point ?? release.location
        release.location = here
        post(release, .leftMouseUp, at: here)
    }
    deinit { release() }
    func restorePointer() {
        guard let originalPoint, let event = event(.mouseMoved, at: originalPoint), uninterrupted else {
            return
        }
        post(event, .mouseMoved, at: originalPoint)
    }
    func arrange(_ current: LayoutMatch) -> String? {
        guard let here = context(), here.active == job.desktop, current.desktop == job.desktop,
            current.id == job.from.id, uninterrupted
        else { return "Placement interrupted" }
        return LayoutAccess.apply(
            job.rule, from: current, to: job.desktop, frame: job.frame, in: here,
            allowed: { self.uninterrupted }, checkpoint: job.checkpoint)
    }
    func restoreFocus() {
        guard let originalApp, !originalApp.isTerminated, !originalApp.isHidden,
            current() == job.context.active, originalApp.processIdentifier != job.from.id.pid, uninterrupted
        else { return }
        _ = originalApp.activate(options: [])
    }
}
