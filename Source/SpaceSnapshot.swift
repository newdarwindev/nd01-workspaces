import Foundation

// Read-only validation. These preference keys are implementation details of macOS.
// A missing, stale or inconsistent reading never stands in for a verified change.
typealias Record = [String: Any]

struct SpaceSnapshot {
    let ids: [Int]
    let activeSlot: Int?
    let fixed: Bool
    let keys: Set<Role>
    static let codes = [18, 19, 20, 21, 23, 22]

    init(spaces: Record, dock: Record, shortcuts: Record, live: LiveSpace? = nil) {
        let display = spaces["SpacesDisplayConfiguration"] as? Record
        let management = display?["Management Data"] as? Record
        let active = (management?["Monitors"] as? [Record] ?? []).filter {
            !(($0["Spaces"] as? [Record]) ?? []).isEmpty
        }
        let main =
            active.count == 1 && (active.first?["Display Identifier"] as? String) == "Main"
            ? active.first : nil
        #if STANDARD_F3
            let all = main?["Spaces"] as? [Record] ?? []
            let needsLivePosition = all.contains { $0["type"] as? Int == 4 }
            let hasLivePosition =
                live.flatMap { position in
                    position.current.map { position.ids.contains($0) }
                } ?? false
            let items = needsLivePosition && !hasLivePosition ? [] : LiveSpace.ordinaryRows(all) ?? []
        #else
            let items = main?["Spaces"] as? [Record] ?? []
        #endif
        let ordinary = items.filter { ($0["type"] as? Int) == 0 }
        let desktopIDs = ordinary.compactMap { $0["ManagedSpaceID"] as? Int }
        let valid =
            desktopIDs.count == items.count && Set(desktopIDs).count == items.count
            && desktopIDs.allSatisfy { $0 > 0 } && (live == nil || live?.ids == desktopIDs)
        ids = valid ? desktopIDs : []
        activeSlot = live?.slot(in: ids)
        fixed = (dock["mru-spaces"] as? Bool) == false
        let hotkeys = shortcuts["AppleSymbolicHotKeys"] as? [String: Record] ?? [:]
        var verified = Set<Role>()
        for role in Role.allCases {
            guard let entry = hotkeys[String(117 + role.rawValue)],
                entry["enabled"] as? Bool == true,
                let value = entry["value"] as? Record,
                let args = value["parameters"] as? [Int], args.count == 3,
                args[1] == Self.codes[role.rawValue - 1], args[2] == 1 << 18
            else { continue }
            verified.insert(role)
        }
        keys = verified
    }

    static func read() -> Self {
        func domain(_ name: String) -> Record {
            UserDefaults.standard.persistentDomain(forName: name) ?? [:]
        }
        #if STANDARD_F3
            if !UserDefaults.standard.bool(forKey: "com.apple.keyboard.fnState") {
                return Self(spaces: [:], dock: [:], shortcuts: [:])
            }
        #endif
        return Self(
            spaces: domain("com.apple.spaces"), dock: domain("com.apple.dock"),
            shortcuts: domain("com.apple.symbolichotkeys"), live: LiveSpace.read())
    }
}
