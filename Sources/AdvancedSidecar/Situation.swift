import Foundation

/// What is true at one moment.
struct Situation: Equatable {
    var iPads: [IPad] = []
    /// The iPad that shows this Mac's screen.
    var active: UUID?
    /// The active iPad has been on USB during this session.
    var cabled = false
    /// An iPad to connect once, whatever the mode is.
    var requested: UUID?
    /// iPads to leave alone until they are plugged in again.
    var paused: Set<UUID> = []
    /// iPads that closed their session, to leave alone until they are plugged in again or unlocked.
    var ended: Set<UUID> = []
    /// Failed attempts in a row since the iPad was plugged in.
    var failures = 0
    /// An iPad that its owner has just unlocked, and that unlocks this Mac as soon as it is its display.
    var opener: UUID?

    var plugged: Set<UUID> { Set(iPads.filter(\.onUSB).map(\.id)) }
}

enum Step: Equatable {
    case wait
    case connect(IPad)
    case disconnect(UUID)
    case unlockMac
}

extension Preferences {
    func step(in situation: Situation) -> Step {
        if let active = situation.active {
            let unplugged = situation.cabled && !situation.plugged.contains(active)
            if situation.paused.contains(active) || (unplugged && mode == .usb) { return .disconnect(active) }
            return situation.opener == active ? .unlockMac : .wait
        }
        if let requested = situation.iPads.first(where: { $0.id == situation.requested }) { return .connect(requested) }
        guard mode != .manual else { return .wait }
        let next = situation.iPads.first {
            // Sidecar can't start on a locked iPad, and macOS opens an error window for the attempt.
            $0.onUSB && !$0.isLocked && (iPad == nil || iPad == $0.id)
                && !situation.paused.contains($0.id) && !situation.ended.contains($0.id)
        }
        return next.map(Step.connect) ?? .wait
    }
}

extension Situation {
    /// macOS opens an error window for every failed attempt, so a silent iPad gets only a few.
    static let maximumFailures = 3

    mutating func recordFailure(of iPad: UUID) {
        failures += 1
        if failures >= Self.maximumFailures { paused.insert(iPad) }
    }

    /// The iPad that should show this Mac's screen was just plugged in again.
    func isDisplayBack(since previous: Situation) -> Bool {
        guard let active, active == previous.active else { return false }
        return plugged.subtracting(previous.plugged).contains(active)
    }

    /// The same situation with the iPads and the session that Sidecar reports now.
    func updated(iPads: [IPad], active: UUID?, pausesEndedSession: Bool) -> Situation {
        var next = self
        next.iPads = iPads
        next.active = active
        let isSameSession = active == self.active
        next.cabled = active.map { next.plugged.contains($0) || (isSameSession && cabled) } ?? false
        if let closed = self.active, active == nil, pausesEndedSession { next.ended.insert(closed) }
        next.ended.formIntersection(next.plugged)
        next.paused.formIntersection(next.plugged.union([active].compactMap { $0 }))
        if next.plugged.isEmpty { next.failures = 0 }
        if let opener, !next.plugged.contains(opener) { next.opener = nil }
        return next
    }
}
