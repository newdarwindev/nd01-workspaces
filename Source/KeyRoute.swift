import AppKit
import Carbon.HIToolbox

// Only one built-in Apple SPI keyboard is eligible. Reject external keyboards,
// multiple matches and custom mapping lists. A stock key and an existing single
// F3-to-F18 translation are the two supported starting states.
enum KeyboardMap {
    static let match =
        #"{"VendorID":1452,"PrimaryUsagePage":1,"PrimaryUsage":6,"Built-In":true,"Transport":"SPI"}"#
    static let source = 0xff01_0000_0010
    static let stock = 0
    static let f18 = 0x7_0000_006d
    static let trial = 0x7_0000_006e

    private static func hid(_ args: [String]) -> String? {
        let process = Process()
        let out = Pipe()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/hidutil")
        process.arguments = ["property", "--matching", match] + args
        process.standardOutput = out
        process.standardError = FileHandle.nullDevice
        do { try process.run() } catch { return nil }
        let data = out.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return process.terminationStatus == 0 ? String(data: data, encoding: .utf8) : nil
    }

    static func parse(_ value: String) -> Int? {
        let sections = value.components(separatedBy: "UserKeyMapping")
        guard sections.count == 2, let prefix = sections.first,
            let registry = prefix.split(whereSeparator: { $0.isWhitespace }).last,
            UInt64(registry, radix: 16) != nil, let last = sections.last
        else { return nil }
        let body = last.trimmingCharacters(in: .whitespacesAndNewlines)
        if body == "(null)" { return stock }
        guard let data = body.data(using: .utf8),
            let rows = try? PropertyListSerialization.propertyList(from: data, format: nil)
                as? [[String: String]]
        else { return nil }
        if rows.isEmpty { return stock }
        guard rows.count == 1, let row = rows.first, row.count == 2,
            Int(row["HIDKeyboardModifierMappingSrc"] ?? "") == source,
            let destination = Int(row["HIDKeyboardModifierMappingDst"] ?? ""),
            destination == f18 || destination == trial
        else { return nil }
        return destination
    }

    static func current() -> Int? {
        hid(["--get", "UserKeyMapping"]).flatMap(parse)
    }

    static func change(from: Int, to: Int, baseline: Int) -> Bool {
        guard [stock, f18].contains(baseline),
            (from == baseline && to == trial) || (from == trial && to == baseline),
            current() == from
        else { return false }
        let entry = ["HIDKeyboardModifierMappingSrc": source, "HIDKeyboardModifierMappingDst": to]
        let mappings = to == stock ? [] : [entry]
        guard let data = try? JSONSerialization.data(withJSONObject: ["UserKeyMapping": mappings]),
            let json = String(data: data, encoding: .utf8)
        else { return false }
        _ = hid(["--set", json])
        return current() == to
    }

    static func restore(_ baseline: Int) -> Bool {
        guard [stock, f18].contains(baseline) else { return false }
        if current() == baseline { return true }
        return change(from: trial, to: baseline, baseline: baseline)
    }
}

private let signature: OSType = 0x4E44_3031
private let receive: EventHandlerUPP = { _, event, context in
    guard let event, let context else { return OSStatus(eventNotHandledErr) }
    var key = EventHotKeyID()
    let status = GetEventParameter(
        event, EventParamName(kEventParamDirectObject),
        EventParamType(typeEventHotKeyID), nil, MemoryLayout<EventHotKeyID>.size, nil, &key)
    guard status == noErr, key.signature == signature, key.id == 1 || key.id == 2 else {
        return OSStatus(eventNotHandledErr)
    }
    let hotkeys = Unmanaged<Hotkeys>.fromOpaque(context).takeUnretainedValue()
    hotkeys.handler?(GetEventKind(event) == UInt32(kEventHotKeyPressed), key.id == 2)
    return noErr
}

final class Hotkeys {
    private var refs: [EventHotKeyRef] = []
    private var listener: EventHandlerRef?
    var handler: ((Bool, Bool) -> Void)?
    var installed: Bool { refs.count == 2 && listener != nil }

    func install() -> Bool {
        if installed { return true }
        var types = [kEventHotKeyPressed, kEventHotKeyReleased].map {
            EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32($0))
        }
        guard
            InstallEventHandler(
                GetApplicationEventTarget(), receive, 2, &types,
                Unmanaged.passUnretained(self).toOpaque(), &listener) == noErr
        else { return false }
        for n in 1...2 {
            var ref: EventHotKeyRef?
            let status = RegisterEventHotKey(
                UInt32(kVK_F19), n == 2 ? UInt32(shiftKey) : 0,
                EventHotKeyID(signature: signature, id: UInt32(n)), GetApplicationEventTarget(),
                OptionBits(kEventHotKeyExclusive), &ref)
            guard status == noErr, let ref else {
                remove()
                return false
            }
            refs.append(ref)
        }
        return true
    }

    func remove() {
        for r in refs { UnregisterEventHotKey(r) }
        refs.removeAll()
        if let listener { RemoveEventHandler(listener) }
        listener = nil
    }
}

// Invoked only for a deliberate registered hotkey press (or the next queued press).
// No event tap, screen capture, clipboard access or keystroke monitor.
func sendNumberedShortcut(_ target: Role) -> Bool {
    let code = CGKeyCode(SpaceSnapshot.codes[target.rawValue - 1])
    guard CGPreflightPostEventAccess(), let source = CGEventSource(stateID: .privateState),
        let down = CGEvent(keyboardEventSource: source, virtualKey: code, keyDown: true),
        let up = CGEvent(keyboardEventSource: source, virtualKey: code, keyDown: false)
    else { return false }
    down.flags = .maskControl
    up.flags = .maskControl
    down.post(tap: .cghidEventTap)
    up.post(tap: .cghidEventTap)
    return true
}
