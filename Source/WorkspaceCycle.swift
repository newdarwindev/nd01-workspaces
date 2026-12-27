// Pure navigation logic. An intent has no system side effects.
enum Direction { case forward, reverse }

enum Role: Int, CaseIterable {
    case mail = 1
    case build, review, monitor, career, remote

    var label: String {
        switch self {
        case .mail: "📬 1 Mail"
        case .build: "🔧 2 Build"
        case .review: "🔎 3 Review"
        case .monitor: "📊 4 Monitor"
        case .career: "💼 5 Career Ops"
        case .remote: "🖥️ 6 Remote"
        }
    }

    func step(_ direction: Direction) -> Role {
        let roles = Self.allCases
        let offset = direction == .reverse ? roles.count - 1 : 1
        return roles[(rawValue - 1 + offset) % roles.count]
    }
}

// Only the platform adapter collects evidence. Unknown data defaults to no movement.
struct Evidence {
    var order: [Role] = []
    var activeMatches: [Role] = []
    var singleBuiltInDisplay = false
    var fixedOrderVerified = false
    var singleHandlerForBothKeys = false
    var verifiedDirectTargets: Set<Role> = []

    var identity: Role? {
        guard singleBuiltInDisplay, order == Role.allCases, activeMatches.count == 1 else {
            return nil
        }
        return activeMatches.first
    }

    var routeVerified: Bool {
        singleBuiltInDisplay && order == Role.allCases && fixedOrderVerified && singleHandlerForBothKeys
            && verifiedDirectTargets == Set(Role.allCases)
    }
}

enum Key { case f3, f18, f19, other }
enum Modifiers { case none, shift, other }

struct Intent: Equatable {
    let serial: Int
    let target: Role
}

struct WorkspaceCycle {
    let input: Key
    private(set) var confirmed: Role?
    private(set) var pending: Intent?
    private(set) var ready = false
    private var held = false
    private var queue: [Direction] = []
    private var serial = 0
    private var reading: Int?
    private var routesAvailable = false
    private(set) var confirmation: Int? = 0

    init(input: Key) {
        precondition(input != .other)
        self.input = input
    }

    var label: String {
        if let confirmed { return confirmed.label }
        return pending == nil && reading == nil ? "Workspace unknown" : "Checking workspace…"
    }

    // A Space-change event has no destination. Newer observations supersede older ones.
    mutating func beginRead() -> Int {
        serial += 1
        reading = serial
        confirmation = nil
        routesAvailable = false
        confirmed = nil
        ready = false
        return serial
    }

    // Supply a settled observation only. A missing or ambiguous observation stops the queue.
    mutating func settle(_ ticket: Int, with evidence: Evidence) -> Intent? {
        guard reading == ticket else { return nil }
        reading = nil
        let expected = pending?.target
        pending = nil
        confirmed = evidence.identity
        routesAvailable = evidence.routeVerified
        if confirmed == nil || (expected != nil && expected != confirmed) { confirmation = ticket }
        ready = confirmed != nil && routesAvailable && (expected == nil || expected == confirmed)
        guard ready else {
            queue.removeAll()
            return nil
        }
        guard !queue.isEmpty else { return nil }
        let next = queue.removeFirst()
        return request(next)
    }

    // Accept one choice for the reading that opened the menu. If a live
    // identity became available since then, it must agree with the choice.
    mutating func confirm(_ role: Role, for ticket: Int, observed: Role? = nil) -> Bool {
        guard ticket == confirmation, pending == nil, reading == nil,
            confirmed == nil || confirmed == role, observed == nil || observed == role
        else {
            return false
        }
        confirmed = role
        confirmation = nil
        ready = routesAvailable
        return true
    }

    mutating func down(_ key: Key, _ modifiers: Modifiers = .none, repeatEvent: Bool = false) -> Intent? {
        guard key == input, !held, !repeatEvent else { return nil }
        held = true
        guard modifiers != .other else { return nil }
        let direction: Direction = modifiers == .shift ? .reverse : .forward
        if pending != nil {
            queue.append(direction)
            return nil
        }
        return request(direction)
    }

    mutating func up(_ key: Key) {
        if key == input { held = false }
    }

    private mutating func request(_ direction: Direction) -> Intent? {
        guard ready, let current = confirmed else { return nil }
        serial += 1
        let intent = Intent(serial: serial, target: current.step(direction))
        pending = intent
        confirmed = nil
        ready = false
        return intent
    }

    // Expiry, cancellation, sleep or invalidated topology must never infer a destination.
    mutating func invalidate() {
        serial += 1
        confirmation = serial
        routesAvailable = false
        reading = nil
        confirmed = nil
        ready = false
        pending = nil
        queue.removeAll()
    }

    mutating func expire(_ intent: Intent) {
        if pending == intent { invalidate() }
    }
}
