import AppKit
import SwiftUI

final class LayoutPanels {
    // The renderer can be exercised off screen without taking focus or
    // sending system-wide accessibility announcements.
    struct Output {
        var present: (NSPanel) -> Void = { $0.orderFrontRegardless() }
        var announce: (NSPanel, String) -> Void = { window, message in
            NSAccessibility.post(
                element: window, notification: .announcementRequested,
                userInfo: [.announcement: message, .priority: NSAccessibilityPriorityLevel.medium.rawValue])
        }
        var afterResult: (@escaping () -> Void) -> Void = { action in
            DispatchQueue.main.asyncAfter(deadline: .now() + 3, execute: action)
        }
    }
    private let output: Output

    init(output: Output = Output()) { self.output = output }

    private var editor: NSWindow?
    private var meter: NSPanel?
    private var previous: RestoreDisplay?
    private var generation = 0
    var editing: Bool { editor?.isVisible == true }

    func open(_ plan: LayoutPlan, save: @escaping (LayoutPlan) -> String?) {
        if let editor, editor.isVisible {
            NSApp.activate()
            editor.makeKeyAndOrderFront(nil)
            return
        }
        let view = LayoutEditor(
            draft: plan, registration: LayoutLogin.state, needsApproval: LayoutLogin.needsApproval,
            save: save, close: { [weak self] in self?.editor?.close() })
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 782, height: 568),
            styleMask: [.titled, .closable, .miniaturizable], backing: .buffered, defer: false)
        window.title = "ND01 Workspaces"
        window.contentView = NSHostingView(rootView: view)
        window.isReleasedWhenClosed = false
        window.center()
        editor = window
        NSApp.activate()
        window.makeKeyAndOrderFront(nil)
    }

    func display(_ value: RestoreDisplay, action: @escaping () -> Void) {
        guard previous != value else { return }
        let view = LayoutMeter(display: value, action: action)
        let window: NSPanel
        if let visible = meter, let host = visible.contentView as? NSHostingView<LayoutMeter> {
            window = visible
            host.rootView = view
        } else {
            window = NSPanel(
                contentRect: NSRect(x: 0, y: 0, width: 532, height: 361),
                styleMask: [.titled, .nonactivatingPanel, .fullSizeContentView],
                backing: .buffered, defer: false)
            window.title = "ND01 layout"
            window.titleVisibility = .hidden
            window.titlebarAppearsTransparent = true
            window.isReleasedWhenClosed = false
            window.isFloatingPanel = true
            window.becomesKeyOnlyIfNeeded = true
            window.hidesOnDeactivate = false
            window.isMovableByWindowBackground = true
            window.collectionBehavior = [.canJoinAllSpaces, .transient, .ignoresCycle]
            window.contentView = NSHostingView(rootView: view)
            window.level = .floating
            if let work = NSScreen.main?.visibleFrame {
                window.setFrameTopLeftPoint(
                    NSPoint(x: max(work.minX, work.maxX - window.frame.width - 20), y: work.maxY - 20))
            }
            meter = window
        }
        if !window.isVisible { output.present(window) }
        if value.outcome != previous?.outcome {
            let titles = value.overdue.map {
                $0.label.split(separator: " ", maxSplits: 2).last.map(String.init) ?? ""
            }
            let message: String
            switch value.outcome {
            case .timedOut: message = "Timed out. Check " + titles.joined(separator: ", ")
            case .running: message = "Restoring workspaces. \(value.seconds) seconds left. Cancel available."
            default: message = value.heading
            }
            output.announce(window, message)
        }
        previous = value
        if value.outcome == .restored || value.outcome == .cancelled {
            let ticket = generation
            output.afterResult { [weak self] in
                guard let self, self.generation == ticket else { return }
                self.dismiss()
            }
        }
    }

    func dismiss() {
        generation += 1
        meter?.orderOut(nil)
        meter = nil
        previous = nil
    }

    func close() {
        dismiss()
        editor?.close()
        editor = nil
    }
}
