import CoreGraphics
import Foundation
import os
import Testing
@testable import AdvancedSidecar

struct StepTests {
    let plugged = IPad(id: UUID(), name: "Plugged in", onUSB: true)
    let wireless = IPad(id: UUID(), name: "Nearby", onUSB: false)

    @Test(arguments: [Mode.usb, .usbThenWiFi])
    func connectsOnlyOnUSB(mode: Mode) {
        let preferences = Preferences(mode: mode)
        #expect(preferences.step(in: Situation(iPads: [wireless, plugged])) == .connect(plugged))
        #expect(preferences.step(in: Situation(iPads: [wireless])) == .wait)
    }

    @Test func waitsForARequestInManualMode() {
        let preferences = Preferences(mode: .manual)
        #expect(preferences.step(in: Situation(iPads: [plugged])) == .wait)
        #expect(preferences.step(in: Situation(iPads: [plugged], requested: plugged.id)) == .connect(plugged))
    }

    @Test(arguments: Mode.allCases)
    func connectsARequestedIPadOverWiFi(mode: Mode) {
        let situation = Situation(iPads: [wireless], requested: wireless.id)
        #expect(Preferences(mode: mode).step(in: situation) == .connect(wireless))
    }

    @Test func connectsOnlyTheChosenIPad() {
        let other = IPad(id: UUID(), name: "Other", onUSB: true)
        let preferences = Preferences(iPad: plugged.id)
        #expect(preferences.step(in: Situation(iPads: [other])) == .wait)
        #expect(preferences.step(in: Situation(iPads: [other, plugged])) == .connect(plugged))
    }

    @Test func leavesAPausedIPadAlone() {
        #expect(Preferences().step(in: Situation(iPads: [plugged], paused: [plugged.id])) == .wait)
    }

    @Test(arguments: [(WhenClosed.unlock, false), (.atOnce, true), (.plugIn, false)])
    func reopensAClosedDisplayAtOnceOnlyIfAsked(whenClosed: WhenClosed, reopens: Bool) {
        let closed = Situation(iPads: [plugged], ended: [plugged.id: .now])
        let preferences = Preferences(whenClosed: whenClosed)
        #expect(preferences.keepsClosed(plugged.id, in: closed) == !reopens)
        #expect(preferences.step(in: closed) == (reopens ? .connect(plugged) : .wait))
    }

    @Test(arguments: Mode.allCases)
    func disconnectsOnRequest(mode: Mode) {
        let situation = Situation(iPads: [plugged], active: plugged.id, cabled: true, paused: [plugged.id])
        #expect(Preferences(mode: mode).step(in: situation) == .disconnect(plugged.id))
    }

    @Test func endsWithTheCableOnlyInUSBMode() {
        let situation = Situation(iPads: [wireless], active: wireless.id, cabled: true)
        #expect(Preferences(mode: .usb).step(in: situation) == .disconnect(wireless.id))
        #expect(Preferences(mode: .usbThenWiFi).step(in: situation) == .wait)
        #expect(Preferences(mode: .manual).step(in: situation) == .wait)
    }

    @Test func leavesAWirelessSessionAlone() {
        #expect(Preferences(mode: .usb).step(in: Situation(iPads: [wireless], active: wireless.id)) == .wait)
    }

    @Test(arguments: Mode.allCases)
    func unlocksTheMacOnlyWithTheIPadThatIsItsDisplay(mode: Mode) {
        let preferences = Preferences(mode: mode)
        let display = Situation(iPads: [plugged], active: plugged.id, cabled: true)
        #expect(preferences.step(in: display) == .wait)
        #expect(preferences.step(in: display.opened(by: plugged.id)) == .unlockMac)
        #expect(preferences.step(in: display.opened(by: UUID())) == .wait)
    }

    @Test func showsTheMacBeforeUnlockingIt() {
        let situation = Situation(iPads: [plugged]).opened(by: plugged.id)
        #expect(Preferences().step(in: situation) == .connect(plugged))
        #expect(Preferences(mode: .manual).step(in: situation) == .wait)
        #expect(Preferences(iPad: UUID()).step(in: situation) == .wait)
    }

    @Test func disconnectsInsteadOfUnlockingTheMac() {
        let situation = Situation(iPads: [plugged], active: plugged.id, cabled: true, paused: [plugged.id])
        #expect(Preferences().step(in: situation.opened(by: plugged.id)) == .disconnect(plugged.id))
    }
}

private extension Situation {
    func opened(by iPad: UUID) -> Situation {
        var next = self
        next.opener = iPad
        return next
    }
}

struct SituationTests {
    let id = UUID()
    let start = ContinuousClock.now
    var plugged: IPad { IPad(id: id, name: "iPad", onUSB: true) }
    var wireless: IPad { IPad(id: id, name: "iPad", onUSB: false) }

    @Test func remembersThatTheSessionWasOnUSB() {
        let onUSB = Situation().updated(iPads: [plugged], active: id, pausesEndedSession: false)
        #expect(onUSB.cabled)
        let unplugged = onUSB.updated(iPads: [wireless], active: id, pausesEndedSession: false)
        #expect(unplugged.cabled)
        #expect(!unplugged.updated(iPads: [wireless], active: nil, pausesEndedSession: false).cabled)
    }

    @Test func pausesAnEndedSessionUntilTheNextPlugIn() {
        let ended = session(lasting: .seconds(5))
        #expect(ended.ended == [id: start + .seconds(5)])
        #expect(Preferences().step(in: ended) == .wait)
        #expect(ended.updated(iPads: [wireless], active: nil, pausesEndedSession: true).ended.isEmpty)
        #expect(session(lasting: .seconds(5), pausesEndedSession: false).ended.isEmpty)
    }

    /// The iPad locks itself 0.4 s after the display is closed. Whoever wants to use the iPad itself has to unlock it
    /// then, and that must not open the display again.
    @Test(arguments: [(nil, false), (-60, false), (0.43, false), (5, true)])
    func bringsAClosedDisplayBackOnlyAfterTheNextLock(lockedAfter seconds: Double?, comesBack: Bool) {
        var situation = session(lasting: .seconds(5))
        situation.unlock(id, lockedAt: seconds.map { start + .seconds(5 + $0) })
        #expect(Preferences().step(in: situation) == (comesBack ? .connect(plugged) : .wait))
    }

    /// A real session that failed at once lasted 13 ms.
    @Test(arguments: [(0.013, true), (1.2, false)])
    func triesAgainOnlyIfNobodyCouldHaveClosedTheDisplay(lasting seconds: Double, triesAgain: Bool) {
        #expect(Preferences().step(in: session(lasting: .seconds(seconds))) == (triesAgain ? .connect(plugged) : .wait))
    }

    /// Somebody can also start it in the Mac's own Screen Mirroring menu.
    @Test func forgetsTheClosingWhenTheDisplayIsBack() {
        let ended = session(lasting: .seconds(5))
        #expect(ended.updated(iPads: [plugged], active: id, pausesEndedSession: true).ended.isEmpty)
    }

    @Test func measuresASessionFromItsStart() {
        let on = Situation().updated(iPads: [plugged], active: id, pausesEndedSession: true, at: start)
        let later = on.updated(iPads: [wireless], active: id, pausesEndedSession: true, at: start + .seconds(5))
        #expect(later.activeSince == start)
        #expect(later.updated(iPads: [wireless], active: nil, pausesEndedSession: true).activeSince == nil)
    }

    @Test func givesUpOnASilentIPadUntilTheNextPlugIn() {
        var situation = Situation(iPads: [plugged])
        for _ in 1..<Situation.maximumFailures {
            situation.recordFailure(of: id)
            #expect(Preferences().step(in: situation) == .connect(plugged))
            // A session that closes at once still counts as a failure.
            situation = situation
                .updated(iPads: [plugged], active: id, pausesEndedSession: false)
                .updated(iPads: [plugged], active: nil, pausesEndedSession: false)
        }
        situation.recordFailure(of: id)
        #expect(Preferences().step(in: situation) == .wait)
        let unplugged = situation.updated(iPads: [wireless], active: nil, pausesEndedSession: false)
        #expect(unplugged == Situation(iPads: [wireless]))
    }

    @Test func noticesThatTheDisplayIsPluggedInAgain() {
        let away = Situation(iPads: [wireless], active: id, cabled: true)
        let back = Situation(iPads: [plugged], active: id, cabled: true)
        #expect(back.isDisplayBack(since: away))
        #expect(!back.isDisplayBack(since: back))
        #expect(!away.isDisplayBack(since: back))
        #expect(!back.isDisplayBack(since: Situation(iPads: [wireless])))
    }

    @Test func letsAnIPadUnlockTheMacOnlyOnItsCable() {
        let opening = Situation(iPads: [plugged], active: id, cabled: true, opener: id)
        #expect(opening.updated(iPads: [plugged], active: id, pausesEndedSession: true).opener == id)
        #expect(opening.updated(iPads: [wireless], active: id, pausesEndedSession: true).opener == nil)
        #expect(opening.updated(iPads: [], active: nil, pausesEndedSession: true).opener == nil)
    }

    @Test func keepsAWirelessDisconnectPendingUntilTheSessionEnds() {
        let asked = Situation(iPads: [wireless], active: id, paused: [id])
        #expect(asked.updated(iPads: [wireless], active: id, pausesEndedSession: true).paused == [id])
        #expect(asked.updated(iPads: [wireless], active: nil, pausesEndedSession: false).paused.isEmpty)
    }

    /// The iPad on the cable was the display for this long.
    private func session(lasting duration: Duration, pausesEndedSession: Bool = true) -> Situation {
        Situation()
            .updated(iPads: [plugged], active: id, pausesEndedSession: pausesEndedSession, at: start)
            .updated(iPads: [plugged], active: nil, pausesEndedSession: pausesEndedSession, at: start + duration)
    }
}

struct LockTests {
    @Test func remembersTheLatestLock() {
        let start = ContinuousClock.now
        var lock = Lock(isLocked: true)
        #expect(lock.closedAt == nil)
        for seconds in [1, 9] { _ = lock.opens(on: Lock.closed, at: start + .seconds(seconds)) }
        _ = lock.opens(on: Lock.changed, at: start + .seconds(12))
        #expect(lock.closedAt == start + .seconds(9))
    }

    /// What an iPad sent over USB when it was locked, woken up, unlocked and locked again.
    @Test func tellsUnlockingFromLocking() {
        let unlocks = unlocks([
            ("lockstate", 0), ("lockcomplete", 0.001), ("hasBlankedScreen", 6.4), ("hasBlankedScreen", 32.8),
            ("lockstate", 34.3), ("lockstate", 36.3), ("lockcomplete", 36.34),
        ])
        #expect(unlocks == [34.3])
    }

    /// Otherwise a Mac whose screen falls asleep would wake up again at once.
    @Test func ignoresTheLockAtTheEndOfASession() {
        #expect(unlocks([("lockcomplete", 0), ("lockstate", 0.1), ("lockstate", 5)]) == [5])
    }

    /// The seconds at which the events say that an iPad, unlocked at first, is unlocked again.
    private func unlocks(_ events: [(name: String, seconds: Double)]) -> [Double] {
        let start = ContinuousClock.now
        var lock = Lock(isLocked: false)
        return events.filter { lock.opens(on: "com.apple.springboard.\($0.name)", at: start + .seconds($0.seconds)) }.map(\.seconds)
    }
}

private extension Passcode {
    /// Answers the latest question.
    mutating func update(isNeeded: Bool) {
        update(isNeeded: isNeeded, for: question)
    }
}

struct PasscodeTests {
    @Test func countsAnUnlockingOnce() {
        #expect(unlocks(after: true, stillNeeded: [false, false]) == [true, false])
        var passcode = Passcode(isNeeded: false)
        passcode.update(isNeeded: true)
        passcode.update(isNeeded: false)
        let isGiven = passcode.wasGiven(isStillNeeded: false)
        #expect(isGiven)
    }

    @Test func doesNotCountAnIPadWithoutAPasscode() {
        #expect(unlocks(after: false, stillNeeded: [false]) == [false])
    }

    /// Any app on the iPad can send the event while the iPad is still locked.
    @Test func doesNotTrustTheEventAlone() {
        #expect(unlocks(after: true, stillNeeded: [true, nil, false]) == [false, false, true])
    }

    /// For some minutes after a lock an iPad can let its owner in without the passcode.
    @Test func forgetsAtALockWhatTheIPadSaidBefore() {
        var passcode = Passcode(isNeeded: true)
        let isGivenUnasked = passcode.wasGiven(isStillNeeded: nil)
        #expect(!isGivenUnasked)
        passcode.lock()
        passcode.update(isNeeded: false)
        let isGivenAfterTheLock = passcode.wasGiven(isStillNeeded: false)
        #expect(!isGivenAfterTheLock)
    }

    /// An app on the iPad can send the event of a lock just before somebody opens it. Then the event of the opening
    /// opens nothing, and what the iPad said before must not wait for the next one.
    @Test func forgetsAtAHiddenUnlockingWhatTheIPadSaidBefore() {
        var passcode = Passcode(isNeeded: false)
        passcode.lock()
        passcode.update(isNeeded: true)
        passcode.startOver()
        passcode.update(isNeeded: false)
        let isGivenLater = passcode.wasGiven(isStillNeeded: false)
        #expect(!isGivenLater)
    }

    /// The iPad can be opened between its answer and the moment the app writes it down.
    @Test func ignoresTheAnswerToAnEarlierQuestion() {
        var passcode = Passcode(isNeeded: false)
        var earlier = [passcode.question]
        passcode.lock()
        earlier.append(passcode.question)
        passcode.startOver()
        for question in earlier { passcode.update(isNeeded: true, for: question) }
        #expect(!passcode.isNeeded)
        passcode.update(isNeeded: true, for: passcode.question)
        #expect(passcode.isNeeded)
    }

    @Test func leavesTheIPadOpenUntilTheNextLock() {
        var passcode = Passcode(isNeeded: true)
        #expect(!passcode.isOpen)
        _ = passcode.wasGiven(isStillNeeded: false)
        #expect(passcode.isOpen)
        // The app may have learned of the unlocking by asking, and the event of it still comes.
        passcode.startOver()
        #expect(passcode.isOpen)
        passcode.lock()
        #expect(!passcode.isOpen)
    }

    /// The app can't hear a lock in the first half second after a plug-in, but the iPad says it when it is asked.
    @Test func closesAnIPadThatNeedsItsPasscodeAgain() {
        var passcode = Passcode(isNeeded: false, isOpen: true)
        passcode.startOver()
        passcode.update(isNeeded: false)
        #expect(passcode.isOpen)
        passcode.update(isNeeded: true)
        #expect(!passcode.isOpen)
    }

    @Test(arguments: [(false, false), (true, true), (true, nil)])
    func opensTheIPadOnlyWhenItIsGiven(isNeeded: Bool, isStillNeeded: Bool?) {
        var passcode = Passcode(isNeeded: isNeeded)
        _ = passcode.wasGiven(isStillNeeded: isStillNeeded)
        #expect(!passcode.isOpen)
    }

    private func unlocks(after isNeeded: Bool, stillNeeded: [Bool?]) -> [Bool] {
        var passcode = Passcode(isNeeded: isNeeded)
        return stillNeeded.map { passcode.wasGiven(isStillNeeded: $0) }
    }
}

struct PasscodesTests {
    /// An iPad can be locked unseen while its cable is out, and the thread of the last plug-in may still be busy.
    @Test func startOverAtEveryPlugIn() {
        var passcodes = Passcodes()
        let last = passcodes.plugIn("FAKE-IPAD-1")
        unlock(last)
        #expect(passcodes.isOpen("FAKE-IPAD-1"))
        let next = passcodes.plugIn("FAKE-IPAD-1")
        #expect(!passcodes.isOpen("FAKE-IPAD-1"))
        unlock(last)
        #expect(!passcodes.isOpen("FAKE-IPAD-1"))
        unlock(next)
        #expect(passcodes.isOpen("FAKE-IPAD-1"))
    }

    /// macOS pairs a device under its exact ID, so one that is written otherwise belongs to another iPad.
    @Test(arguments: ["FAKE-IPAD-2", "fake-ipad-1", "FAKEIPAD1", nil])
    func tellIPadsApart(other: String?) {
        var passcodes = Passcodes()
        unlock(passcodes.plugIn(other))
        #expect(!passcodes.isOpen("FAKE-IPAD-1"))
        unlock(passcodes.plugIn("FAKE-IPAD-1"))
        _ = passcodes.plugIn(other)
        #expect(passcodes.isOpen("FAKE-IPAD-1"))
    }

    private func unlock(_ passcode: OSAllocatedUnfairLock<Passcode>) {
        passcode.withLock {
            $0.update(isNeeded: true)
            _ = $0.wasGiven(isStillNeeded: false)
        }
    }
}

struct CableTests {
    @Test func losesAnIPadUntilItIsPluggedInAgain() {
        var cable = Cable()
        cable.plugIn("A")
        cable.learn("iPad", of: "A")
        #expect(!cable.hasLost("iPad"))
        cable.unplug("A")
        #expect(cable.hasLost("iPad"))
        // Its name takes a moment, and a locked iPad may not tell it at all.
        cable.plugIn("A")
        #expect(!cable.hasLost("iPad"))
    }

    @Test func leavesAnIPadItDoesNotKnowToSidecar() {
        var cable = Cable()
        cable.plugIn("A")
        cable.unplug("A")
        #expect(!cable.hasLost("iPad"))
    }

    @Test func keepsTheNameWhileAnotherIPadWithItIsPluggedIn() {
        var cable = Cable()
        for id in ["A", "B"] {
            cable.plugIn(id)
            cable.learn("iPad", of: id)
        }
        cable.unplug("A")
        #expect(!cable.hasLost("iPad"))
        cable.unplug("B")
        #expect(cable.hasLost("iPad"))
    }
}

struct LockScreenTests {
    @Test func typesThePasswordAndReturn() {
        let keys = typed("пА🙂1", keysBeforeTheScreenOpens: .max)
        #expect(keys == [.character("п"), .character("А"), .character("🙂"), .character("1"), .return])
    }

    @Test func stopsTypingWhenTheLockScreenIsGone() {
        #expect(typed("secret", keysBeforeTheScreenOpens: 2) == [.character("s"), .character("e")])
        #expect(typed("secret", keysBeforeTheScreenOpens: 0).isEmpty)
    }

    @Test(arguments: ["a", "Я", "€", "é", "🙂"])
    func typesAnyCharacterOnAnyKeyboardLayout(character: Character) {
        let events = Key.character(character).events
        #expect(events.map(\.type) == [.keyDown, .keyUp])
        #expect(events.allSatisfy { $0.flags.isEmpty && text(of: $0) == String(character) })
    }

    @Test func showsThePasswordFieldWithoutTypingAnything() {
        let events = Key.shift.events
        #expect(events.map(\.type) == [.flagsChanged, .flagsChanged])
        #expect(events.map(\.flags) == [.maskShift, []])
        #expect(events.allSatisfy { text(of: $0).isEmpty })
    }

    private func typed(_ password: String, keysBeforeTheScreenOpens limit: Int) -> [Key] {
        var keys: [Key] = []
        LockScreen.type(password, while: { keys.count < limit }) { keys.append($0) }
        return keys
    }

    private func text(of event: CGEvent) -> String {
        var length = 0
        var units = [UniChar](repeating: 0, count: 8)
        event.keyboardGetUnicodeString(maxStringLength: units.count, actualStringLength: &length, unicodeString: &units)
        return String(decoding: units.prefix(length), as: UTF16.self)
    }
}

struct PreferencesTests {
    @Test func readsStoredValuesAndFallsBackToDefaults() throws {
        let name = "AdvancedSidecarTests.\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        #expect(Preferences(defaults) == Preferences())

        let iPad = UUID()
        defaults.set("usbThenWiFi", forKey: Preferences.Key.mode)
        defaults.set(iPad.uuidString, forKey: Preferences.Key.iPad)
        defaults.set("sideways", forKey: Preferences.Key.arrangement)
        defaults.set("plugIn", forKey: Preferences.Key.whenClosed)
        #expect(Preferences(defaults) == Preferences(mode: .usbThenWiFi, iPad: iPad, whenClosed: .plugIn))
    }

    @Test(arguments: [(true, nil, .atOnce), (false, nil, .unlock), (true, "plugIn", .plugIn), (nil, nil, .unlock)] as [(Bool?, String?, WhenClosed)])
    func takesOverTheOldReconnectSwitch(reconnect: Bool?, chosen: String?, expected: WhenClosed) throws {
        let name = "AdvancedSidecarTests.\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        defaults.set(reconnect, forKey: "reconnect")
        defaults.set(chosen, forKey: Preferences.Key.whenClosed)
        for _ in 0..<2 { Preferences.takeOverReconnect(in: defaults) }
        #expect(Preferences(defaults).whenClosed == expected)
        #expect(defaults.object(forKey: "reconnect") == nil)
    }
}
