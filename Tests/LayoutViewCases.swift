import AppKit
import SwiftUI

// Optional off-screen rendering. NSHostingView has no backing window here.
// No screenshots of the user's desktop, no Apple events or real file pickers.
@MainActor private func checkLayoutView<V: View>(_ view: V, width: CGFloat, height: CGFloat) {
    let size = CGSize(width: width, height: height)
    let host = NSHostingView(rootView: view.background(Color(nsColor: .windowBackgroundColor)))
    host.frame = CGRect(origin: .zero, size: size)
    host.layoutSubtreeIfNeeded()
    precondition(host.window == nil && host.fittingSize == size)
    guard let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) else {
        preconditionFailure("An off-screen bitmap is required for the layout checks.")
    }
    host.cacheDisplay(in: host.bounds, to: rep)
    precondition(rep.pixelsWide >= Int(width) && rep.pixelsHigh >= Int(height))
}

func runLayoutViewCases() {
    MainActor.assumeIsolated {
        _ = NSApplication.shared
        let rules = [
            LayoutRule(
                bundleID: "org.mozilla.thunderbird", path: "/Applications/Inbox.app",
                desktop: 1, pane: .left, onCreate: true, atLogin: true),
            LayoutRule(
                bundleID: "example.long", path: "/Applications/A rather long application name.app",
                desktop: 1, pane: .right, onCreate: false, atLogin: false),
            LayoutRule(
                bundleID: "example.notes", path: "/Applications/Notes.app",
                desktop: 3, pane: .full, onCreate: false, atLogin: false),
        ]
        for plan in [
            LayoutPlan(), LayoutPlan(restoreAtLogin: true, rules: rules),
            LayoutPlan(
                restoreAtLogin: false,
                rules: rules
                    + rules.prefix(1).map {
                        LayoutRule(
                            bundleID: "example.extra", path: "/Applications/Extra.app",
                            desktop: $0.desktop, pane: $0.pane, onCreate: false, atLogin: false)
                    }),
        ] {
            for scheme in [ColorScheme.dark, .light] {
                let editor = LayoutEditor(
                    draft: plan, registration: "Enabled", needsApproval: plan.restoreAtLogin,
                    save: { _ in nil }, close: {})
                checkLayoutView(editor.environment(\.colorScheme, scheme), width: 782, height: 568)
            }
        }
        var announcements = [String]()
        var outputs = [NSPanel]()
        var closeResult: (() -> Void)?
        let panels = LayoutPanels(
            output: LayoutPanels.Output(
                present: { panel in
                    precondition(!panel.isVisible && panel.styleMask.contains(.nonactivatingPanel))
                    precondition(panel.isFloatingPanel && panel.becomesKeyOnlyIfNeeded)
                    outputs.append(panel)
                }, announce: { _, message in announcements.append(message) },
                afterResult: { closeResult = $0 }))
        let live = LayoutRun(rules, trigger: .login, started: 0)
        let early = RestoreDisplay(run: live, now: 1)
        panels.display(early, action: {})
        panels.display(early, action: {})
        panels.display(RestoreDisplay(run: live, now: 2), action: {})
        precondition(outputs.count == 2 && outputs.first === outputs.last)
        precondition(announcements.count == 1 && announcements.first?.contains("14 seconds") == true)
        live.cancel(3)
        panels.display(RestoreDisplay(run: live, now: 3), action: {})
        precondition(announcements.last == "Cancelled" && closeResult != nil)
        panels.dismiss()
        let replacement = LayoutRun(rules, trigger: .login, started: 0)
        panels.display(RestoreDisplay(run: replacement, now: 5), action: {})
        closeResult?()
        closeResult = nil
        _ = replacement.receive(2, .absent, area: .zero, now: 13.9)
        _ = replacement.permits(15)
        panels.display(RestoreDisplay(run: replacement, now: 15), action: {})
        precondition(announcements.last == "Timed out. Check Mail" && closeResult == nil)
        precondition(outputs[3] === outputs[4] && outputs[2] !== outputs[3])
        panels.dismiss()
        let empty = LayoutRun([], trigger: .manual, started: 0)
        panels.display(RestoreDisplay(run: empty, now: 0), action: {})
        precondition(announcements.last == "Nothing to arrange" && closeResult != nil)
        closeResult?()
        panels.close()
        print("PASS  Nonactivating panel, one announcement per outcome, expired roles and safe dismissal")
        for outcome in [RestoreProgress.Outcome.running, .cancelled, .timedOut, .restored] {
            let pass = LayoutRun(rules, trigger: outcome == .restored ? .manual : .login, started: 0)
            for index in rules.indices {
                _ = pass.receive(index, .absent, area: CGRect(x: 0, y: 20, width: 1440, height: 840), now: 1)
            }
            if outcome == .timedOut { _ = pass.permits(15) }
            if outcome == .cancelled { pass.cancel(12) }
            let state = RestoreDisplay(run: pass, now: 13)
            precondition(state.outcome == outcome && state.lines.count == 6)
            checkLayoutView(LayoutMeter(display: state, action: {}), width: 532, height: 361)
        }
    }
    print(
        "PASS  Off-screen layout editor, empty and conflicting rules, four progress states and both appearances"
    )
}
