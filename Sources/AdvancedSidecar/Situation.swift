import Foundation

/// What is true at one moment.
struct Situation: Equatable {
    var iPads: [IPad] = []
    /// The iPad that shows this Mac's screen.
    var active: UUID?
    var activeSince: ContinuousClock.Instant?
    /// The active iPad has been on USB during this session.
    var cabled = false
    /// An iPad to connect once, whatever the mode is.
    var requested: UUID?
    /// iPads to leave alone until they are plugged in again.
    var paused: Set<UUID> = []
    /// When the display was closed on an iPad that is still on the cable.
    var ended: [UUID: ContinuousClock.Instant] = [:]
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
            $0.onUSB && (iPad == nil || iPad == $0.id) && !situation.paused.contains($0.id) && !keepsClosed($0.id, in: situation)
        }
        return next.map(Step.connect) ?? .wait
    }

    func keepsClosed(_ iPad: UUID, in situation: Situation) -> Bool {
        whenClosed != .atOnce && situation.ended[iPad] != nil
    }
}

extension Situation {
    /// macOS opens an error window for every failed attempt, so a silent iPad gets only a few.
    static let maximumFailures = 3
    /// A session that fails is over within milliseconds, and nobody closes one on the iPad that fast.
    static let shortestSession = Duration.seconds(1)
    /// An iPad locks itself 0.4 s after its display is closed, even if Face ID has opened it just before.
    static let ownLockDelay = Duration.seconds(2)

    mutating func recordFailure(of iPad: UUID) {
        failures += 1
        if failures >= Self.maximumFailures { paused.insert(iPad) }
    }

    /// Whoever locks the iPad and unlocks it again wants to see its display. Whoever closes the display has to unlock the
    /// iPad too, but wants the iPad itself.
    mutating func unlock(_ iPad: UUID, lockedAt: ContinuousClock.Instant?) {
        guard let endedAt = ended[iPad], let lockedAt, lockedAt - endedAt > Self.ownLockDelay else { return }
        ended[iPad] = nil
    }

    /// The iPad that should show this Mac's screen was just plugged in again.
    func isDisplayBack(since previous: Situation) -> Bool {
        guard let active, active == previous.active else { return false }
        return plugged.subtracting(previous.plugged).contains(active)
    }

    /// The same situation with the iPads and the session that Sidecar reports now.
    func updated(iPads: [IPad], active: UUID?, pausesEndedSession: Bool, at time: ContinuousClock.Instant = .now) -> Situation {
        var next = self
        next.iPads = iPads
        next.active = active
        let isSameSession = active == self.active
        if !isSameSession { next.activeSince = active == nil ? nil : time }
        next.cabled = active.map { next.plugged.contains($0) || (isSameSession && cabled) } ?? false
        if let closed = self.active, active == nil, pausesEndedSession, let activeSince, time - activeSince >= Self.shortestSession {
            next.ended[closed] = time
        }
        next.ended = next.ended.filter { next.plugged.contains($0.key) && $0.key != active }
        next.paused.formIntersection(next.plugged.union([active].compactMap { $0 }))
        if next.plugged.isEmpty { next.failures = 0 }
        if let opener, !next.plugged.contains(opener) { next.opener = nil }
        return next
    }
}
