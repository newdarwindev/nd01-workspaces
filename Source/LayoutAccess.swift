import AppKit
import ApplicationServices
import Security

enum LayoutObservation: Equatable {
    case absent
    case noWindow
    case blocked(String)
    case found(LayoutMatch)
}

// All window references are scoped to the live process. Look up the PID, path,
// single-window match and current Space again before applying a change.
struct LayoutAccess {
    struct Context {
        let order: [Int]
        let work: CGRect
        let active: Int

        static func read() -> Self? {
            guard unlockedConsole(), onlyBuiltInDisplay(), let setup = Setup.load(),
                let screen = NSScreen.screens.first
            else { return nil }
            let snapshot = SpaceSnapshot.read()
            guard let active = snapshot.activeSlot, setup.ids == snapshot.ids, snapshot.fixed,
                snapshot.keys == Set(Role.allCases)
            else { return nil }
            let frame = screen.visibleFrame
            let work = CGRect(
                x: frame.minX, y: screen.frame.maxY - frame.maxY, width: frame.width, height: frame.height)
            return Self(order: setup.ids, work: work, active: active)
        }

        var stillValid: Bool {
            guard let fresh = Self.read() else { return false }
            return order == fresh.order && work == fresh.work && active == fresh.active
        }
    }

    // These optional, undocumented window APIs have no authority to change the
    // stored desktop layout. An unavailable lookup blocks placement.
    private typealias Connection = @convention(c) () -> Int32
    private typealias WindowNumber = @convention(c) (AXUIElement, UnsafeMutablePointer<UInt32>) -> Int32
    private typealias CopySpaces = @convention(c) (Int32, Int32, CFArray) -> Unmanaged<CFArray>?
    private typealias MoveWindow = @convention(c) (Int32, CFArray, UInt64) -> Void
    private static func symbol<T>(_ name: String, _ type: T.Type) -> T? {
        guard let value = dlsym(UnsafeMutableRawPointer(bitPattern: -2), name) else { return nil }
        return unsafeBitCast(value, to: type)
    }
    private static let connection = symbol("CGSMainConnectionID", Connection.self)
    private static let copySpaces = symbol("CGSCopySpacesForWindows", CopySpaces.self)
    private static let windowNumber = symbol("_AXUIElementGetWindow", WindowNumber.self)
    private static let moveWindow = symbol("SLSMoveWindowsToManagedSpace", MoveWindow.self)

    static func number(_ element: AXUIElement) -> UInt32? {
        var number: UInt32 = 0
        guard windowNumber?(element, &number) == 0, number > 0 else { return nil }
        return number
    }

    static func desktop(_ window: UInt32, order: [Int]) -> Int? {
        guard let cid = connection?(), cid > 0, let copySpaces,
            let values = copySpaces(cid, 7, [NSNumber(value: window)] as CFArray)?.takeRetainedValue()
                as? [Int], values.count == 1, let first = values.first,
            let index = order.firstIndex(of: first)
        else { return nil }
        return index + 1
    }

    static func observe(_ rule: LayoutRule, _ context: Context) -> LayoutObservation {
        guard rule.isValid else { return .blocked("Check the app rule") }
        let apps = NSRunningApplication.runningApplications(withBundleIdentifier: rule.bundleID)
            .filter { !$0.isTerminated }
        guard let app = apps.first else { return .absent }
        guard apps.count == 1, rule.matches(app.bundleURL, identifier: app.bundleIdentifier) else {
            return .blocked("Check the installed copy")
        }
        guard !app.isHidden, app.isFinishedLaunching else { return .blocked("Hidden or starting") }
        guard
            let rows = CGWindowListCopyWindowInfo([.optionAll, .excludeDesktopElements], kCGNullWindowID)
                as? [Record]
        else { return .blocked("Window list unavailable") }
        return classify(rows, pid: app.processIdentifier) { desktop($0, order: context.order) }
    }

    static func classify(_ rows: [Record], pid: Int32, membership: (UInt32) -> Int?) -> LayoutObservation {
        let windows: [(UInt32, CGRect)] = rows.compactMap { row in
            guard row[kCGWindowOwnerPID as String] as? Int32 == pid,
                row[kCGWindowLayer as String] as? Int == 0,
                let id = row[kCGWindowNumber as String] as? UInt32, id > 0,
                let bounds = row[kCGWindowBounds as String] as? Record,
                let frame = CGRect(dictionaryRepresentation: bounds as CFDictionary),
                frame.width >= 120, frame.height >= 90
            else { return nil }
            return (id, frame)
        }
        guard let (number, frame) = windows.first else { return .noWindow }
        guard windows.count == 1 else { return .blocked("Multiple windows · left in place") }
        guard let slot = membership(number), Role(rawValue: slot) != nil else {
            return .blocked("Full screen or unknown desktop")
        }
        let id = LayoutWindowID(pid: pid, number: number)
        return .found(LayoutMatch(id: id, desktop: slot, frame: frame))
    }

    private static func attribute<T>(_ item: AXUIElement, _ name: String) -> T? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(item, name as CFString, &value) == .success else { return nil }
        return value as? T
    }

    private static func writable(_ item: AXUIElement, _ name: String) -> Bool {
        var result = DarwinBoolean(false)
        return AXUIElementIsAttributeSettable(item, name as CFString, &result) == .success && result.boolValue
    }

    private static func noSheets(_ item: AXUIElement) -> Bool {
        var children: CFTypeRef?
        let status = AXUIElementCopyAttributeValue(item, "AXSheets" as CFString, &children)
        return status == .attributeUnsupported || status == .noValue
            || (status == .success && (children as? [AXUIElement])?.isEmpty == true)
    }

    private static func eligible(_ match: LayoutMatch) -> AXUIElement? {
        let app = AXUIElementCreateApplication(match.id.pid)
        AXUIElementSetMessagingTimeout(app, 0.09)
        guard let list: [AXUIElement] = attribute(app, kAXWindowsAttribute),
            let item = list.first(where: { number($0) == match.id.number })
        else { return nil }
        AXUIElementSetMessagingTimeout(item, 0.08)
        guard attribute(item, kAXSubroleAttribute) as String? == kAXStandardWindowSubrole,
            attribute(item, kAXMinimizedAttribute) as Bool? == false,
            attribute(item, "AXFullScreen") as Bool? != true,
            attribute(item, kAXModalAttribute) as Bool? != true, noSheets(item),
            writable(item, kAXPositionAttribute), writable(item, kAXSizeAttribute)
        else { return nil }
        return item
    }

    static var idle: Bool {
        let keys: CGEventFlags = [.maskShift, .maskCommand, .maskControl, .maskAlternate, .maskSecondaryFn]
        return CGEventSource.flagsState(.hidSystemState).intersection(keys).isEmpty
            && ![CGMouseButton.left, .right, .center].contains {
                CGEventSource.buttonState(.hidSystemState, button: $0)
            }
    }

    static func apply(
        _ rule: LayoutRule, from match: LayoutMatch, to destination: Int, frame: CGRect,
        in context: Context, allowed: () -> Bool
    ) -> String? {
        guard (1...6).contains(destination), context.order.count == 6, context.work.contains(frame),
            AXIsProcessTrusted(), idle, allowed(), let element = eligible(match)
        else { return "Needs a single accessible, movable window" }

        func valid(_ requireSameFrame: Bool) -> Bool {
            guard AXIsProcessTrusted(), idle, context.stillValid, number(element) == match.id.number,
                case .found(let fresh) = observe(rule, context), fresh.id == match.id,
                fresh.desktop == match.desktop, !requireSameFrame || fresh.frame == match.frame
            else { return false }
            return allowed()
        }
        if match.desktop != destination {
            guard let moveWindow, let cid = connection?(), cid > 0, valid(true) else {
                return "Move to desktop \(destination) in Mission Control"
            }
            // This is a request. Only a separate membership read can confirm it.
            moveWindow(
                cid, [NSNumber(value: match.id.number)] as CFArray, UInt64(context.order[destination - 1]))
            return nil
        }

        var size = frame.size
        var origin = frame.origin
        guard let extent = AXValueCreate(.cgSize, &size), let position = AXValueCreate(.cgPoint, &origin),
            valid(true)
        else { return "Window changed · left in place" }
        if match.frame.size != frame.size {
            guard AXUIElementSetAttributeValue(element, kAXSizeAttribute as CFString, extent) == .success
            else { return "App refused this size" }
        }
        guard valid(false),
            AXUIElementSetAttributeValue(element, kAXPositionAttribute as CFString, position) == .success
        else { return "Could not place window" }
        return nil
    }

    // The owner-selected identifier and exact path must still point to a
    // signed application. This check cannot enable any additional launch.
    private static func signedApp(_ rule: LayoutRule) -> Bool {
        guard rule.mayLaunch else { return false }
        var app: SecStaticCode?
        var requirement: SecRequirement?
        let expression = "anchor apple generic and identifier \"\(rule.bundleID)\""
        let flags = SecCSFlags()
        guard SecStaticCodeCreateWithPath(rule.url as CFURL, flags, &app) == errSecSuccess, let app,
            SecRequirementCreateWithString(expression as CFString, flags, &requirement) == errSecSuccess,
            let requirement
        else { return false }
        return SecStaticCodeCheckValidity(app, flags, requirement) == errSecSuccess
    }

    static func launch(
        _ rule: LayoutRule, context: Context, allowed: @escaping () -> Bool, refused: @escaping () -> Void
    ) -> Bool {
        guard rule.atLogin, rule.mayLaunch, rule.isValid, allowed() else { return false }
        DispatchQueue.global(qos: .userInitiated).async {
            let verified = signedApp(rule)
            DispatchQueue.main.async {
                guard allowed() else { return }
                // The owner may have opened the app during verification.
                guard NSRunningApplication.runningApplications(withBundleIdentifier: rule.bundleID).isEmpty
                else { return }
                guard verified, LayoutLogin.registered,
                    let current = try? LayoutPlan.load(), current.restoreAtLogin, current.rules.contains(rule),
                    let app = Bundle(url: rule.url),
                    rule.matches(app.bundleURL, identifier: app.bundleIdentifier), context.stillValid
                else {
                    refused()
                    return
                }
                let options = NSWorkspace.OpenConfiguration()
                options.activates = false
                options.addsToRecentItems = false
                options.createsNewApplicationInstance = false
                options.promptsUserIfNeeded = false
                guard allowed() else { return }
                NSWorkspace.shared.openApplication(at: rule.url, configuration: options) { _, error in
                    // An OS callback never grants permission to arrange a window.
                    // The active pass has to observe the expected window itself.
                    if error != nil {
                        DispatchQueue.main.async { if allowed() { refused() } }
                    }
                }
            }
        }
        return true
    }
}
