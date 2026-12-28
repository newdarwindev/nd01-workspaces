import Foundation

// The device-local plan is an allowlist. No window titles or window numbers.
enum LayoutPane: String, CaseIterable, Codable {
    case full, left, right, upperRight, lowerRight
    var name: String {
        switch self {
        case .full: return "Full desktop"
        case .left: return "Left"
        case .right: return "Right"
        case .upperRight: return "Upper right"
        case .lowerRight: return "Lower right"
        }
    }

    var cells: Int {
        switch self {
        case .full: return 7
        case .left: return 1
        case .right: return 6
        case .upperRight: return 2
        case .lowerRight: return 4
        }
    }

    func frame(in available: CGRect, role: Role) -> CGRect? {
        guard available.width.isFinite, available.height.isFinite, available.minX.isFinite,
            available.minY.isFinite, available.width >= 380, available.height >= 260
        else { return nil }
        let gap: CGFloat = 10
        let safe = available.insetBy(dx: gap, dy: gap)
        let ratio: CGFloat
        switch role {
        case .mail: ratio = 0.56
        case .build: ratio = 0.62
        case .review: ratio = 0.55
        case .career: ratio = 0.54
        default: ratio = 0.50
        }
        let column = floor((safe.width - gap) * ratio)
        let right = CGRect(
            x: safe.minX + column + gap, y: safe.minY,
            width: safe.width - column - gap, height: safe.height)
        let top = floor((safe.height - gap) * (role == .mail ? 0.55 : 0.53))
        let target: CGRect
        switch self {
        case .full: target = safe
        case .left: target = CGRect(origin: safe.origin, size: CGSize(width: column, height: safe.height))
        case .right: target = right
        case .upperRight: target = CGRect(origin: right.origin, size: CGSize(width: right.width, height: top))
        case .lowerRight:
            target = CGRect(
                x: right.minX, y: right.minY + top + gap, width: right.width, height: right.height - top - gap)
        }
        guard safe.contains(target), target.width >= 360, target.height >= 220 else { return nil }
        return target
    }
}

struct LayoutRule: Codable, Equatable, Identifiable {
    let bundleID: String
    let path: String
    var desktop: Int
    var pane: LayoutPane
    var onCreate: Bool
    var atLogin: Bool
    var allowsDrag: Bool? = nil

    var id: String { bundleID }
    var url: URL { URL(fileURLWithPath: path, isDirectory: true) }
    var name: String { url.deletingPathExtension().lastPathComponent }
    var role: Role? { Role(rawValue: desktop) }

    // Login requests never contain user documents, URLs or command arguments.
    var mayLaunch: Bool {
        role != .remote
            && ["org.mozilla.thunderbird", "com.openai.codex", "com.openai.chat"].contains(bundleID)
    }

    private static let dragExcludedBundleIDs: Set<String> = [
        // Terminals and terminal-like applications.
        "com.apple.terminal", "net.kovidgoyal.kitty", "com.googlecode.iterm2", "org.alacritty",
        "com.github.wez.wezterm", "com.mitchellh.ghostty", "dev.warp.warp-stable", "co.zeit.hyper",
        // Screen sharing, remote desktop and remote support clients.
        "com.apple.screensharing", "com.microsoft.rdc.macos", "com.p5sys.jump.mac.viewer",
        "com.edovia.screens5", "com.teamviewer.teamviewer", "com.philandro.anydesk",
        "com.realvnc.vncviewer", "com.carriez.rustdesk", "com.parallels.desktop.console",
        "com.nomachine.nxplayer", "com.citrix.receiver.nomas",
        // System navigation, browser windows, and this app.
        "com.apple.finder", "com.google.chrome", "local.nd01.workspaces.pro",
        "com.apple.preview",
    ]

    var canDrag: Bool {
        guard role != nil, role != .remote else { return false }
        return !Self.dragExcludedBundleIDs.contains(bundleID.lowercased())
    }

    var dragEnabled: Bool { allowsDrag == true && canDrag }

    var isValid: Bool {
        guard role != nil, !bundleID.isEmpty, bundleID.utf8.count < 256, path.utf8.count < 2048,
            !bundleID.contains("/"), !bundleID.contains(where: { $0.isWhitespace }),
            !path.contains(where: { $0.isNewline || $0.asciiValue == 0 }),
            path.hasPrefix("/"), url.pathExtension == "app", url.standardizedFileURL.path == path,
            !name.isEmpty, !atLogin || mayLaunch, !onCreate || role != .remote,
            allowsDrag != true || canDrag,
            !["com.apple.finder", "com.google.Chrome", "local.nd01.workspaces.pro"].contains(bundleID)
        else { return false }
        let allowed = [
            "/Applications/", "/System/Applications/", "/System/Library/CoreServices/Applications/",
            FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Applications").path + "/",
        ]
        return allowed.contains { path.hasPrefix($0) }
    }

    func matches(_ installed: URL?, identifier: String?) -> Bool {
        guard let installed, installed.isFileURL, identifier == bundleID, isValid else { return false }
        return installed.standardizedFileURL.path == path && installed.resolvingSymlinksInPath().path == path
    }
}

struct LayoutPlan: Codable, Equatable {
    var version = 1
    var restoreAtLogin = false
    var rules: [LayoutRule] = []

    var problem: String? {
        guard version == 1, rules.count <= 18 else { return "Unsupported layout plan." }
        var applications = Set<String>()
        var occupied = [Int: Int]()
        for rule in rules {
            guard rule.isValid else { return "Check the application and placement options for \(rule.name)." }
            guard applications.insert(rule.bundleID.lowercased()).inserted else {
                return "Each app can have one placement rule."
            }
            let previous = occupied[rule.desktop, default: 0]
            guard previous & rule.pane.cells == 0 else {
                return "Choose separate panes on desktop \(rule.desktop)."
            }
            occupied[rule.desktop] = previous | rule.pane.cells
        }
        return nil
    }

    static let file = support.appendingPathComponent("Layout/plan-v1.json")
    enum PlanError: Error { case invalid }

    static func load(from location: URL = file) throws -> Self {
        let files = FileManager.default
        if !files.fileExists(atPath: location.path) { return Self() }
        let values = try location.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey])
        guard location.resolvingSymlinksInPath().path == location.standardizedFileURL.path,
            values.isRegularFile == true, (values.fileSize ?? .max) <= 65536
        else { throw PlanError.invalid }
        let value = try JSONDecoder().decode(Self.self, from: Data(contentsOf: location))
        guard value.problem == nil else { throw PlanError.invalid }
        return value
    }

    func save(to location: URL = file) throws {
        guard problem == nil, location.resolvingSymlinksInPath().path == location.standardizedFileURL.path
        else { throw PlanError.invalid }
        let files = FileManager.default
        try files.createDirectory(
            at: location.deletingLastPathComponent(), withIntermediateDirectories: true,
            attributes: [.posixPermissions: 0o700])
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        try encoder.encode(self).write(to: location, options: .atomic)
        try files.setAttributes([.posixPermissions: 0o600], ofItemAtPath: location.path)
        guard try Self.load(from: location) == self else { throw PlanError.invalid }
    }
}

enum LayoutClock {
    // Includes sleep. A delayed wake cannot extend a deadline.
    private static let start = ContinuousClock.now
    static var now: TimeInterval {
        let age = start.duration(to: .now).components
        return Double(age.seconds) + Double(age.attoseconds) * 1e-18
    }
}

struct LayoutWindowID: Hashable {
    let pid: Int32
    let number: UInt32
}

struct LayoutMatch: Equatable {
    let id: LayoutWindowID
    let desktop: Int
    let frame: CGRect

    func fits(_ rect: CGRect) -> Bool {
        abs(frame.minX - rect.minX) <= 5 && abs(frame.minY - rect.minY) <= 5
            && abs(frame.width - rect.width) <= 18 && abs(frame.height - rect.height) <= 30
    }
}
