import CoreGraphics
import Foundation

// The public Space-change notification carries no destination. This optional,
// undocumented read is limited to the current display's ordinary desktop IDs.
// Never derive the active desktop from the cached "Current Space" preference.
struct LiveSpace {
    let ids: [Int]
    let current: Int?

    private typealias Connection = @convention(c) () -> Int32
    private typealias CopyDisplays = @convention(c) (Int32) -> Unmanaged<CFArray>?
    private static let copyDisplays: CopyDisplays? = {
        guard let ptr = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "CGSCopyManagedDisplaySpaces") else {
            return nil
        }
        return unsafeBitCast(ptr, to: CopyDisplays.self)
    }()
    private static let connection: Connection? = {
        guard let ptr = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "CGSMainConnectionID") else {
            return nil
        }
        return unsafeBitCast(ptr, to: Connection.self)
    }()

    #if STANDARD_F3
        // Keep full-screen windows separate. A full-screen destination, an
        // unknown row type or an invalid ID disables ordinary desktop routing.
        static func ordinaryRows(_ rows: [Record], excludingActive current: Int? = nil) -> [Record]? {
            var seen = Set<Int>()
            var result = [Record]()
            for row in rows {
                guard let id = row["ManagedSpaceID"] as? Int, id > 0,
                    seen.insert(id).inserted, let type = row["type"] as? Int
                else { return nil }
                if type == 0 { result.append(row) } else if type != 4 || id == current { return nil }
            }
            return result
        }
    #endif

    static func parse(_ displays: [Record]) -> Self {
        guard displays.count == 1, let main = displays.first,
            let rows = main["Spaces"] as? [Record]
        else {
            return Self(ids: [], current: nil)
        }
        #if STANDARD_F3
            let activeID = (main["Current Space"] as? Record)?["ManagedSpaceID"] as? Int
            guard let ordinary = ordinaryRows(rows, excludingActive: activeID) else {
                return Self(ids: [], current: nil)
            }
            return Self(ids: ordinary.compactMap { $0["ManagedSpaceID"] as? Int }, current: activeID)
        #else
            let ids = rows.compactMap { ($0["type"] as? Int) == 0 ? $0["ManagedSpaceID"] as? Int : nil }
            guard ids.count == rows.count, ids.allSatisfy({ $0 > 0 }), Set(ids).count == ids.count else {
                return Self(ids: [], current: nil)
            }
            let current = main["Current Space"] as? Record
            return Self(ids: ids, current: current?["ManagedSpaceID"] as? Int)
        #endif
    }

    #if GUIDED_SETUP
        static func managedRows() -> [Record]? {
            guard let connection, let copyDisplays else { return nil }
            let cid = connection()
            guard cid > 0, let data = copyDisplays(cid)?.takeRetainedValue(),
                let screens = data as? [Record], screens.count == 1,
                let rows = screens.first?["Spaces"] as? [Record],
                ordinaryRows(rows) != nil
            else { return nil }
            return rows
        }
    #endif

    static func read() -> Self? {
        guard let connection, let copyDisplays else { return nil }
        let cid = connection()
        guard cid > 0, let data = copyDisplays(cid)?.takeRetainedValue(),
            let displays = data as? [Record]
        else { return nil }
        return parse(displays)
    }

    func slot(in order: [Int]) -> Int? {
        guard order.count == Role.allCases.count, order == ids, let current,
            let idx = order.firstIndex(of: current)
        else { return nil }
        return idx + 1
    }
}

// A notification can be late, repeated, or absent. Wait for two matching live
// readings. Give a requested target time to appear before accepting a mismatch.
struct Observation {
    private var previous: Int?
    mutating func sample(_ slot: Int?, expected: Role?, last: Bool) -> Int? {
        defer { previous = slot }
        guard let slot, Role(rawValue: slot) != nil, previous == slot,
            expected == nil || expected?.rawValue == slot || last
        else { return nil }
        return slot
    }
}
