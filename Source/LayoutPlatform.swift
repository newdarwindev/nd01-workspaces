import AppKit

// Keep the coordinator independent of macOS permission state and the main
// run loop. Offline tests can exercise the entire pass with a virtual clock.
protocol LayoutPresenting: AnyObject {
    var editing: Bool { get }
    func open(_ plan: LayoutPlan, save: @escaping (LayoutPlan) -> String?)
    func display(_ value: RestoreDisplay, action: @escaping () -> Void)
    func dismiss()
    func close()
}

protocol CreationWatching: AnyObject {
    var onCreate: ((LayoutRule, LayoutMatch) -> Void)? { get set }
    func start(_ rules: [LayoutRule])
    func stop()
}

extension LayoutPanels: LayoutPresenting {}
extension LayoutWatcher: CreationWatching {}

struct LayoutPlatform {
    typealias Context = LayoutAccess.Context

    var panels: LayoutPresenting = LayoutPanels()
    var watcher: CreationWatching = LayoutWatcher()
    var driver: (DragRequest) -> DragDriving = LayoutPointer.init
    var now: () -> TimeInterval = { LayoutClock.now }
    var unlocked: () -> Bool = unlockedConsole
    var trusted: () -> Bool = { AXIsProcessTrusted() }
    var idle: () -> Bool = { LayoutAccess.idle }
    var registered: () -> Bool = { LayoutLogin.registered }
    var needsApproval: () -> Bool = { LayoutLogin.needsApproval }
    var loginStart: () -> TimeInterval? = {
        LayoutLogin.start(
            login: LayoutLogin.consoleLogin(), wall: Date().timeIntervalSince1970, now: LayoutClock.now)
    }
    var load: () throws -> LayoutPlan = { try LayoutPlan.load() }
    var save: (LayoutPlan, LayoutPlan) throws -> Void = LayoutLogin.commit
    var context: () -> Context? = Context.read
    var observe: (LayoutRule, Context) -> LayoutObservation = LayoutAccess.observe
    var launch: (LayoutRule, Context, @escaping () -> Bool, @escaping () -> Void) -> Bool = LayoutAccess.launch
    var place: (LayoutRule, LayoutMatch, Int, CGRect, Context, () -> Bool, (LayoutMatch) -> Void) -> String? =
        LayoutAccess.apply
}
