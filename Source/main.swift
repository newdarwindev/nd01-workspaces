import AppKit

let options = Array(CommandLine.arguments.dropFirst())
if options == ["--status"] { exit(verifyStatus() ? 0 : 1) }
if options == ["--preflight"] { exit(preflight() ? 0 : 1) }
guard
    NSRunningApplication.runningApplications(withBundleIdentifier: "local.nd01.workspaces.pro")
        .filter({ $0.processIdentifier != ProcessInfo.processInfo.processIdentifier }).isEmpty
else {
    print("ND01 Workspaces is already running. Quit from its menu first.")
    exit(1)
}
if options == ["--prepare"] {
    let ok = (try? Setup.prepare()) == true
    print(
        ok
            ? "Verified local desktop order and original built-in mapping."
            : "Setup paused. Check the keyboard, six ordinary desktops, order, shortcuts and any prior baseline."
    )
    exit(ok ? 0 : 1)
}
if options == ["--restore-f3"] {
    guard let setup = Setup.load() else {
        print("No verified baseline. No change.")
        exit(1)
    }
    let success = KeyboardMap.restore(setup.original)
    print(
        success ? "Original built-in F3 restored." : "No change. Verify the current built-in keyboard mapping.")
    exit(success ? 0 : 1)
}
guard !options.contains(where: { $0.hasPrefix("--") }) else { exit(64) }
let app = NSApplication.shared
app.setActivationPolicy(.accessory)
let trial = Trial()
app.delegate = trial
withExtendedLifetime(trial) { app.run() }
