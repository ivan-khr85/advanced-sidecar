import CoreGraphics
import Foundation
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
        let on = Situation().updated(iPads: [plugged], active: id, pausesEndedSession: true)
        let ended = on.updated(iPads: [plugged], active: nil, pausesEndedSession: true)
        #expect(ended.ended == [id])
        #expect(Preferences().step(in: ended) == .wait)
        #expect(ended.updated(iPads: [wireless], active: nil, pausesEndedSession: true).ended.isEmpty)
        #expect(on.updated(iPads: [plugged], active: nil, pausesEndedSession: false).ended.isEmpty)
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
}

struct LockTests {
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

    private func unlocks(after isNeeded: Bool, stillNeeded: [Bool?]) -> [Bool] {
        var passcode = Passcode(isNeeded: isNeeded)
        return stillNeeded.map { passcode.wasGiven(isStillNeeded: $0) }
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
        defaults.set(true, forKey: Preferences.Key.reconnect)
        #expect(Preferences(defaults) == Preferences(mode: .usbThenWiFi, iPad: iPad, reconnect: true))
    }
}
