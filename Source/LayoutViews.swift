import AppKit
import SwiftUI
import UniformTypeIdentifiers

struct LayoutEditor: View {
    @State var draft: LayoutPlan
    let registration: String
    let needsApproval: Bool
    let save: (LayoutPlan) -> String?
    let close: () -> Void
    @State private var notice: String?

    private func chooseApp() {
        let picker = NSOpenPanel()
        picker.title = "Choose an app to arrange"
        picker.prompt = "Add app"
        picker.allowedContentTypes = [.applicationBundle]
        picker.directoryURL = URL(fileURLWithPath: "/Applications")
        picker.canChooseDirectories = false
        picker.allowsMultipleSelection = false
        guard picker.runModal() == .OK, let url = picker.url,
            let id = Bundle(url: url)?.bundleIdentifier
        else { return }
        var newRule = LayoutRule(
            bundleID: id, path: url.path, desktop: 1, pane: .full, onCreate: false, atLogin: false)
        guard newRule.matches(url, identifier: id) else {
            notice = "Choose an eligible app from an Applications folder."
            return
        }
        guard !draft.rules.contains(where: { $0.id == id }) else {
            notice = "This app already has a rule."
            return
        }
        if let free = Role.allCases.first(where: { role in !draft.rules.contains { $0.role == role } }) {
            newRule.desktop = free.rawValue
        }
        draft.rules.append(newRule)
        notice = nil
    }

    private func caption(_ title: String, _ width: CGFloat) -> some View {
        Text(title).font(.callout.weight(.semibold)).foregroundStyle(.secondary)
            .frame(width: width, alignment: .leading)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 15) {
            HStack(spacing: 12) {
                Image(systemName: "rectangle.3.group").font(.system(size: 29)).foregroundStyle(
                    Color.accentColor
                )
                .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 3) {
                    Text("Workspace layout").font(.title2.bold())
                    Text(
                        "Choose apps with one ordinary window. Rules cannot distinguish tabs, profiles or documents."
                    )
                    .foregroundStyle(.secondary)
                }
                Spacer()
            }
            GroupBox {
                VStack(alignment: .leading, spacing: 7) {
                    HStack {
                        Toggle("Start ND01 and restore at login", isOn: $draft.restoreAtLogin)
                        Spacer()
                        Text("Login item · " + registration).font(.callout).foregroundStyle(.secondary)
                        if needsApproval { Button("Open Settings", action: LayoutLogin.settings) }
                    }
                    Text(
                        "One 15-second countdown with Cancel. Only checked apps can reopen. No remote connections."
                    )
                    .font(.callout).foregroundStyle(.secondary)
                }.padding(6)
            }
            HStack {
                Text("Placement rules").font(.headline)
                Spacer()
                Button(action: chooseApp) { Label("Add app…", systemImage: "plus") }
                    .disabled(draft.rules.count >= 18)
            }
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 6) {
                    caption("Application", 168)
                    caption("Desktop", 174)
                    caption("Pane", 145)
                    caption("On open", 60)
                    caption("Drag", 44)
                    caption("Reopen", 70)
                }.padding(.horizontal, 12).padding(.vertical, 9)
                Divider()
                ScrollView {
                    if draft.rules.isEmpty {
                        VStack(spacing: 9) {
                            Image(systemName: "macwindow.badge.plus").font(.largeTitle)
                            Text("Choose the apps you want ND01 to arrange.").font(.headline)
                            Text("You can keep any desktop empty.").foregroundStyle(.secondary)
                        }.frame(maxWidth: .infinity).padding(.vertical, 66)
                    }
                    ForEach($draft.rules) { $rule in
                        HStack(spacing: 6) {
                            HStack(spacing: 7) {
                                Image(nsImage: NSWorkspace.shared.icon(forFile: rule.path))
                                    .resizable().frame(width: 22, height: 22).accessibilityHidden(true)
                                Text(rule.name).lineLimit(1).truncationMode(.middle)
                            }.frame(width: 168, alignment: .leading)
                            Picker("Desktop for \(rule.name)", selection: $rule.desktop) {
                                ForEach(Role.allCases, id: \.rawValue) { role in
                                    Text(role.label).tag(role.rawValue)
                                }
                            }.labelsHidden().frame(width: 174)
                                .onChange(of: rule.desktop) { _, new in
                                    if new == Role.remote.rawValue {
                                        rule.onCreate = false
                                        rule.atLogin = false
                                        rule.allowsDrag = false
                                    }
                                }
                            Picker("Pane for \(rule.name)", selection: $rule.pane) {
                                ForEach(LayoutPane.allCases, id: \.rawValue) { pane in
                                    Text(pane.name).tag(pane)
                                }
                            }.labelsHidden().frame(width: 145)
                            Toggle("Place new \(rule.name) windows", isOn: $rule.onCreate)
                                .labelsHidden().frame(width: 60, alignment: .leading)
                                .disabled(rule.role == .remote)
                                .help("Place a new window once. Leave later manual moves alone.")
                            Toggle(
                                "Drag",
                                isOn: Binding(
                                    get: { rule.dragEnabled },
                                    set: { rule.allowsDrag = $0 }
                                )
                            )
                            .labelsHidden()
                            .accessibilityLabel("Allow title-bar dragging for \(rule.name)")
                            .accessibilityHint("Dragging can move the pointer and keyboard focus.")
                            .frame(width: 44, alignment: .leading)
                            .disabled(!rule.canDrag)
                            .help(
                                rule.canDrag
                                    ? "Allow native title-bar drags for this app during sign-in restore, Restore Layout and on open. The pointer and keyboard focus can move."
                                    : "Title-bar dragging is unavailable for this app or desktop."
                            )
                            Toggle("Reopen \(rule.name) at login", isOn: $rule.atLogin)
                                .labelsHidden().frame(width: 70, alignment: .leading)
                                .disabled(!draft.restoreAtLogin || !rule.mayLaunch)
                                .help(
                                    rule.mayLaunch ? "Allow this app to open at sign-in." : "Open windows only."
                                )
                            Button {
                                let id = rule.id
                                draft.rules.removeAll { $0.id == id }
                                notice = nil
                            } label: {
                                Image(systemName: "minus.circle")
                            }
                            .buttonStyle(.borderless).accessibilityLabel("Remove \(rule.name)")
                        }
                        .padding(.horizontal, 12).padding(.vertical, 4)
                        .onAppear {
                            if !rule.canDrag { rule.allowsDrag = false }
                        }
                        Divider()
                    }
                }.frame(minHeight: 218, maxHeight: 295)
            }.background(Color(nsColor: .controlBackgroundColor))
                .clipShape(RoundedRectangle(cornerRadius: 8))
                .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color(nsColor: .separatorColor)))
            Text(
                "On open places a new window once. Drag can change the desktop, pointer and focus. Reopen starts an app at login."
            )
            .foregroundStyle(.secondary).font(.callout).fixedSize(horizontal: false, vertical: true)
            HStack {
                if let problem = draft.problem ?? notice {
                    Label(problem, systemImage: "exclamationmark.triangle").font(.callout).lineLimit(2)
                }
                Spacer()
                Button("Cancel", action: close).keyboardShortcut(.cancelAction)
                Button("Save") {
                    if let error = save(draft) { notice = error } else { close() }
                }
                .disabled(draft.problem != nil).keyboardShortcut(.defaultAction)
            }
        }.padding(20).frame(width: 782, height: 568)
    }
}

struct RestoreDisplay: Equatable {
    let heading: String
    let seconds: Int
    let lines: [String]
    let overdue: [Role]
    let outcome: RestoreProgress.Outcome
    let login: Bool
    let launchRequested: Bool
    let pendingChange: Bool

    init(run: LayoutRun, now: TimeInterval) {
        let progress = run.progress
        seconds = progress.secondsRemaining(now: now)
        outcome = progress.outcome
        if outcome == .restored && run.entries.contains(where: { $0.excluded != nil }) {
            heading = "Finished with skipped windows"
        } else {
            heading =
                outcome == .restored && run.entries.allSatisfy(\.closed)
                ? "Nothing to arrange" : progress.outcomeMessage
        }
        login = run.trigger.allowsLaunch
        launchRequested = run.entries.contains { $0.requestedLaunch && !$0.sawApp }
        pendingChange =
            launchRequested
            || run.entries.contains {
                ($0.requestedMove || $0.requestedSize) && $0.verified == nil
            }
        lines = Role.allCases.map { run.line(for: $0) }
        overdue = Role.allCases.filter {
            if case .timedOut = progress.state(for: $0) { return true }
            return false
        }
    }
}

struct LayoutMeter: View {
    let display: RestoreDisplay
    let action: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 13) {
            HStack {
                Text(display.heading).font(.title2.bold())
                Spacer()
                if display.outcome == .running {
                    Text("\(display.seconds)s left").monospacedDigit().font(.headline)
                } else {
                    Image(systemName: display.outcome == .restored ? "checkmark.circle" : "info.circle")
                        .font(.title2).accessibilityHidden(true)
                }
            }
            if display.outcome == .running {
                ProgressView(value: Double(display.seconds), total: 15).progressViewStyle(.linear)
                    .accessibilityLabel("Remaining time").accessibilityValue("\(display.seconds) seconds")
            } else {
                Divider()
            }
            ForEach(Role.allCases, id: \.rawValue) { role in
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    Text(role.label).fontWeight(.medium).frame(width: 151, alignment: .leading)
                    Text(display.lines[role.rawValue - 1]).font(.callout)
                        .lineLimit(2).truncationMode(.tail)
                        .help(display.lines[role.rawValue - 1])
                }.accessibilityElement(children: .combine)
            }
            Spacer(minLength: 0)
            HStack {
                Text(
                    display.outcome == .timedOut
                        ? (display.pendingChange
                            ? "15 seconds elapsed. A pending request may still finish."
                            : "15 seconds elapsed. Placement stopped.")
                        : display.outcome == .cancelled
                            ? (display.pendingChange
                                ? "No new requests. A pending request may still finish." : "Placement stopped.")
                            : display.login ? "Sign-in restore" : "Existing windows only"
                )
                .foregroundStyle(.secondary).font(.callout)
                Spacer()
                Button(display.outcome == .running ? "Cancel" : "Done", action: action)
                    .keyboardShortcut(.cancelAction).controlSize(.large)
            }
        }.padding(19).frame(width: 532, height: 361)
    }
}
