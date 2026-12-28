import AppKit
import ApplicationServices

// An AX notification can precede the window list. Keep the identity and
// geometry from that event. Never substitute another window that appeared.
struct LayoutCreation {
    let id: LayoutWindowID
    let frame: CGRect
    let desktop: Int?

    func sameWindow(_ observation: LayoutObservation, dragged: Bool) -> LayoutMatch? {
        guard !dragged, case .found(let live) = observation, live.id == id, live.frame == frame,
            desktop == nil || desktop == live.desktop
        else { return nil }
        return live
    }
}

// Subscribe only to window-creation notifications from opted-in applications.
// Never re-apply a rule because a person resized a window or changed desktop.
final class LayoutWatcher {
    private var observations: [pid_t: AXObserver] = [:]
    private var apps: [String: LayoutRule] = [:]
    private var subscriptions = [NSObjectProtocol]()
    private var seen = Set<LayoutWindowID>()
    private var generation = 0
    var onCreate: ((LayoutRule, LayoutMatch) -> Void)?

    func stop() {
        generation += 1
        let center = NSWorkspace.shared.notificationCenter
        for subscription in subscriptions { center.removeObserver(subscription) }
        subscriptions.removeAll()
        for pid in Array(observations.keys) { release(pid) }
        apps.removeAll()
        seen.removeAll()
    }

    deinit { stop() }

    private func release(_ pid: pid_t) {
        if let observer = observations.removeValue(forKey: pid) {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(observer), .commonModes)
        }
        seen = seen.filter { $0.pid != pid }
    }

    func start(_ rules: [LayoutRule]) {
        stop()
        guard AXIsProcessTrusted() else { return }
        for rule in rules where rule.isValid && rule.onCreate { apps[rule.bundleID] = rule }
        guard !apps.isEmpty else { return }
        let center = NSWorkspace.shared.notificationCenter
        for name in [
            NSWorkspace.didLaunchApplicationNotification, NSWorkspace.didTerminateApplicationNotification,
        ] {
            subscriptions.append(
                center.addObserver(forName: name, object: nil, queue: .main) { [weak self] note in
                    guard let self,
                        let app = note.userInfo?[NSWorkspace.applicationUserInfoKey]
                            as? NSRunningApplication, let id = app.bundleIdentifier, let rule = self.apps[id]
                    else { return }
                    if note.name == NSWorkspace.didTerminateApplicationNotification {
                        self.release(app.processIdentifier)
                    } else {
                        self.subscribe(app, rule: rule, launched: true)
                    }
                })
        }
        for rule in apps.values {
            for app in NSRunningApplication.runningApplications(withBundleIdentifier: rule.bundleID) {
                subscribe(app, rule: rule, launched: false)
            }
        }
    }

    private func subscribe(_ app: NSRunningApplication, rule: LayoutRule, launched: Bool, retry: Int = 0) {
        let pid = app.processIdentifier
        guard observations[pid] == nil, !app.isTerminated,
            rule.matches(app.bundleURL, identifier: app.bundleIdentifier)
        else { return }
        let ticket = generation
        var result: AXObserver?
        let callback: AXObserverCallback = { _, element, _, pointer in
            guard let pointer else { return }
            let owner = Unmanaged<LayoutWatcher>.fromOpaque(pointer).takeUnretainedValue()
            owner.created(element)
        }
        let ax = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(ax, 0.1)
        if AXObserverCreate(pid, callback, &result) == .success, let observer = result,
            AXObserverAddNotification(
                observer, ax, kAXWindowCreatedNotification as CFString,
                Unmanaged.passUnretained(self).toOpaque()) == .success
        {
            observations[pid] = observer
            CFRunLoopAddSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(observer), .commonModes)
        } else if retry < 2 {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { [weak self] in
                guard let self, self.generation == ticket else { return }
                self.subscribe(app, rule: rule, launched: launched, retry: retry + 1)
            }
            return
        }
        guard launched else { return }
        // The first window can predate AXObserver registration. Only a newly
        // launched process is eligible for this one-time reconciliation.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.65) { [weak self] in
            guard let self, self.generation == ticket, !app.isTerminated,
                let context = LayoutAccess.Context.read(),
                case .found(let live) = LayoutAccess.observe(rule, context), live.id.pid == pid
            else { return }
            guard CGEventSource.secondsSinceLastEventType(.hidSystemState, eventType: .leftMouseDragged) > 0.8
            else { return }
            self.notify(rule, live)
        }
    }

    private func created(_ element: AXUIElement) {
        var pid: pid_t = 0
        guard AXUIElementGetPid(element, &pid) == .success, observations[pid] != nil,
            let app = NSRunningApplication(processIdentifier: pid), let id = app.bundleIdentifier,
            let rule = apps[id], rule.matches(app.bundleURL, identifier: id),
            let number = LayoutAccess.number(element)
        else { return }
        let window = LayoutWindowID(pid: pid, number: number)
        guard !seen.contains(window), let context = LayoutAccess.Context.read() else { return }
        let current = LayoutAccess.observe(rule, context)
        if case .found(let live) = current, live.id == window {
            notify(rule, live)
            return
        }
        guard current == .noWindow || current == .unknownDesktop,
            let frame = LayoutAccess.bounds(element)
        else { return }
        let event = LayoutCreation(
            id: window, frame: frame,
            desktop: LayoutAccess.desktop(number, order: context.order))
        let ticket = generation
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.22) { [weak self] in
            guard let self, self.generation == ticket, self.observations[pid] != nil,
                !self.seen.contains(window), !app.isTerminated, context.stillValid
            else { return }
            let dragged =
                CGEventSource.secondsSinceLastEventType(
                    .hidSystemState, eventType: .leftMouseDragged) <= 0.25
            guard let live = event.sameWindow(LayoutAccess.observe(rule, context), dragged: dragged)
            else { return }
            self.notify(rule, live)
        }
    }

    private func notify(_ rule: LayoutRule, _ sample: LayoutMatch) {
        let window = sample.id
        guard seen.insert(window).inserted else { return }
        let ticket = generation
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.38) { [weak self] in
            guard let self, self.generation == ticket, self.seen.contains(window),
                LayoutAccess.idle, let context = LayoutAccess.Context.read(),
                LayoutAccess.observe(rule, context) == .found(sample)
            else { return }
            self.onCreate?(rule, sample)
        }
    }
}
