import AppKit

private var originalTranslation: Int {
    #if STANDARD_F3
        return KeyboardMap.f16
    #else
        return KeyboardMap.f18
    #endif
}
private var originalKeyName: String {
    #if STANDARD_F3
        return "F16"
    #else
        return "F18"
    #endif
}

let home = FileManager.default.homeDirectoryForCurrentUser
let support = home.appendingPathComponent("Library/Application Support/ND01 Workspaces")
let statusFile = support.appendingPathComponent("status.json")
let setupFile = support.appendingPathComponent("Baseline/setup.json")

func onlyBuiltInDisplay() -> Bool {
    guard NSScreen.screens.count == 1, let screen = NSScreen.screens.first,
        let number = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber
    else { return false }
    return CGDisplayIsBuiltin(number.uint32Value) != 0
}

struct Setup: Codable, Equatable {
    let ids: [Int]
    let original: Int

    var valid: Bool {
        ids.count == Role.allCases.count && ids.allSatisfy { $0 > 0 }
            && Set(ids).count == ids.count && [KeyboardMap.stock, originalTranslation].contains(original)
    }

    static func load(from url: URL = setupFile) -> Setup? {
        guard let data = try? Data(contentsOf: url),
            let value = try? JSONDecoder().decode(Self.self, from: data),
            value.valid
        else { return nil }
        return value
    }

    // Capture the local baseline once. This never changes desktops, shortcuts or HID settings.
    static func prepare() throws -> Bool {
        let snapshot = SpaceSnapshot.read()
        guard let mapping = KeyboardMap.current(), onlyBuiltInDisplay(), snapshot.fixed,
            snapshot.ids.count == Role.allCases.count, snapshot.keys == Set(Role.allCases)
        else { return false }
        let value = Setup(ids: snapshot.ids, original: mapping)
        guard value.valid else { return false }
        let files = FileManager.default
        let folder = setupFile.deletingLastPathComponent()
        let prior = folder.appendingPathComponent("trial.json")
        if files.fileExists(atPath: prior.path) {
            let record = try JSONSerialization.jsonObject(with: Data(contentsOf: prior)) as? Record
            guard record?["ids"] as? [Int] == value.ids, mapping == originalTranslation else { return false }
        }
        if files.fileExists(atPath: setupFile.path) { return load() == value }
        try files.createDirectory(
            at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        try JSONEncoder().encode(value).write(to: setupFile, options: .withoutOverwriting)
        try files.setAttributes([.posixPermissions: 0o600], ofItemAtPath: setupFile.path)
        return load() == value
    }
}

func preflight() -> Bool {
    let snapshot = SpaceSnapshot.read()
    let configuration = Setup.load()
    let mapping = KeyboardMap.current()
    let known = mapping.map { [KeyboardMap.stock, originalTranslation].contains($0) } == true
    let matches = configuration.map { $0.ids == snapshot.ids && $0.original == mapping } ?? false
    print(
        "One built-in screen:", onlyBuiltInDisplay(), "Ordinary desktops:", snapshot.ids.count,
        "Fixed order:", snapshot.fixed, "Number shortcuts:", snapshot.keys.count)
    print(
        "Live position:", snapshot.activeSlot.map(String.init) ?? "unknown, manual confirmation required",
        "Keyboard:",
        mapping == KeyboardMap.stock
            ? "standard"
            : mapping == originalTranslation
                ? originalKeyName : mapping == KeyboardMap.trial ? "F19" : "unrecognized")
    print("Local baseline:", configuration == nil ? "absent or invalid" : matches ? "matched" : "differs")
    return onlyBuiltInDisplay() && snapshot.fixed && snapshot.keys == Set(Role.allCases)
        && snapshot.ids.count == Role.allCases.count && known && (configuration == nil || matches)
}

// Inspect this app's published health state and independently re-read the routing.
// A stale status file or a changed binding must never count as a running helper.
func verifyStatus() -> Bool {
    guard let setup = Setup.load(),
        let data = try? Data(contentsOf: statusFile),
        let record = try? JSONSerialization.jsonObject(with: data) as? Record,
        let pid = record["pid"] as? Int32,
        let process = NSRunningApplication(processIdentifier: pid),
        process.bundleIdentifier == Bundle.main.bundleIdentifier, !process.isTerminated
    else {
        print("No running helper with a matching local baseline.")
        return false
    }
    let snapshot = SpaceSnapshot.read()
    let live = snapshot.activeSlot.flatMap(Role.init(rawValue:))
    let shown = record["label"] as? String
    let routing = KeyboardMap.current() == KeyboardMap.trial
    let flags = ["canPost", "keyPairRegistered", "running", "ready", "menuVisible", "builtInOnly"]
    let missing = flags.filter { record[$0] as? Bool != true }
    print(
        "Menu:", shown ?? "unavailable", "Live:", live?.label ?? "unknown",
        "Requests:", record["requests"] as? Int ?? 0)
    print(
        "F19 mapping:", routing, "Helper checks:", missing.isEmpty ? "passed" : missing.joined(separator: ", "))
    print(record["state"] as? String ?? "No state")
    return missing.isEmpty && routing && onlyBuiltInDisplay() && snapshot.fixed && setup.ids == snapshot.ids
        && snapshot.keys == Set(Role.allCases) && live != nil && shown == live?.label
}

func unlockedConsole() -> Bool {
    guard let session = CGSessionCopyCurrentDictionary() as? Record else { return false }
    return session["kCGSSessionOnConsoleKey"] as? Bool == true
        && session["kCGSessionLoginDoneKey"] as? Bool == true
        && session["CGSSessionScreenIsLocked"] as? Bool != true
}
