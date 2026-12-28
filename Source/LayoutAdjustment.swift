import Foundation

// A window close to the screen edge may be too tall to grow in its original
// position. Shrink only the dimensions that need it, move, then grow in place.
// A fresh observation and a permission check separate every pair of writes.
enum LayoutAdjustment: Equatable {
    case size(CGSize)
    case position(CGPoint)

    static func perform(
        from original: LayoutMatch, to target: CGRect,
        read: () -> LayoutMatch?, allowed: () -> Bool,
        write: (LayoutAdjustment) -> Bool, checkpoint: (LayoutMatch) -> Void, settle: () -> Void = {}
    ) -> String? {
        var live = original
        func step(_ change: LayoutAdjustment) -> Bool {
            guard let before = read(), before == live, allowed(), write(change) else { return false }
            settle()
            guard let after = read(), after.id == before.id, after.desktop == before.desktop
            else { return false }
            switch change {
            case .size:
                guard after.frame.origin == before.frame.origin else { return false }
            case .position(let point):
                guard abs(point.x - after.frame.minX) <= 5, abs(point.y - after.frame.minY) <= 5,
                    after.frame.size == before.frame.size
                else { return false }
            }
            if before != after { checkpoint(after) }
            live = after
            return true
        }
        let bridge = CGSize(
            width: min(original.frame.width, target.width),
            height: min(original.frame.height, target.height))
        if original.frame.size != bridge, !step(.size(bridge)) { return "Check the window size" }
        if live.frame.origin != target.origin, !step(.position(target.origin)) {
            return "Check the window position"
        }
        if live.frame.size != target.size, !step(.size(target.size)) { return "Check the window size" }
        return nil
    }
}
