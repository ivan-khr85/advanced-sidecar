import AppKit
import IOKit.pwr_mgt
import Observation
import OSLog

/// Follows the iPads nearby and starts or ends Sidecar as the preferences say.
@MainActor @Observable
final class SidecarLink {
    enum Phase: Equatable {
        case idle
        case connecting
        case failed(String)
    }

    private struct LinkError: LocalizedError {
        let errorDescription: String?
        static let noCompanion = LinkError(errorDescription: "macOS refused the display that Sidecar needs beside the iPad")
        static let closedAtOnce = LinkError(errorDescription: "Sidecar closed the session at once")
        static let noAccess = LinkError(errorDescription: "the app isn't allowed to type in Privacy & Security settings")
        static let noPassword = LinkError(errorDescription: "the keychain didn't give the password")
        static let oldPassword = LinkError(errorDescription: "the saved password is no longer right")
        static let noLockScreen = LinkError(errorDescription: "the lock screen didn't take the keyboard")
        static let lockedAgain = LinkError(errorDescription: "the iPad was locked again or unplugged")
        /// Also when the user took the permission away, which macOS tells an app only after a restart.
        static let stillLocked = LinkError(errorDescription: "the lock screen didn't take the password, or the app is no longer allowed to type")
    }

    private static let retryDelay = Duration.seconds(10)

    private(set) var situation = Situation()
    private(set) var phase = Phase.idle
    /// The iPad on the cable unlocks this Mac too.
    private(set) var unlocksMac = MacPassword.saved != nil
    /// Known only while the iPad unlocks this Mac.
    private(set) var mayType = false

    @ObservationIgnored private let sidecar = Sidecar()
    @ObservationIgnored private var unlocks: UnlockWatcher?
    @ObservationIgnored private var companion: CompanionDisplay?
    @ObservationIgnored private var work: Task<Void, Never>?
    @ObservationIgnored private var isDisconnecting = false
    @ObservationIgnored private let log = Logger(subsystem: Bundle.main.bundleIdentifier ?? "AdvancedSidecar", category: "link")

    var isSupported: Bool { sidecar != nil }
    private var preferences: Preferences { Preferences(.standard) }
    /// Sidecar repeats its last word about a display that it can't reach any more, so the cable is asked too.
    private var iPads: [IPad] {
        (sidecar?.iPads ?? []).map { iPad in
            let isLost = unlocks?.hasLost(iPad.name) ?? false
            return IPad(id: iPad.id, name: iPad.name, onUSB: iPad.onUSB && !isLost)
        }
    }

    init() {
        guard isSupported else {
            log.error("Sidecar is missing or has changed in this version of macOS")
            return
        }
        Preferences.takeOverReconnect(in: .standard)
        for name in Sidecar.changeNotifications + [UserDefaults.didChangeNotification, NSMenu.didBeginTrackingNotification] {
            NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.update() }
            }
        }
        RemoteRequest.connect.observe { [weak self] in self?.connect() }
        RemoteRequest.disconnect.observe { [weak self] in self?.disconnect() }
        unlocks = UnlockWatcher { [weak self] iPad in
            Task { @MainActor in await self?.resume(iPad) }
        } onCable: { [weak self] in
            Task { @MainActor in self?.update() }
        }
        // An unlocked iPad opens the Mac that is locked now, not one that is locked again later.
        DistributedNotificationCenter.default().addObserver(forName: LockScreen.opened, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.situation.opener = nil }
        }
        update()
    }

    /// Connects an iPad at once, over Wi-Fi if it isn't on USB; without one, the iPad the preferences would pick.
    func connect(_ iPad: IPad? = nil) {
        refresh()
        guard situation.active == nil, phase != .connecting else { return }
        let candidates = situation.iPads.filter { preferences.iPad == nil || preferences.iPad == $0.id }
        guard let iPad = iPad ?? candidates.first(where: \.onUSB) ?? candidates.first else {
            log.notice("Asked to connect, but no iPad is nearby")
            return
        }
        situation.paused.remove(iPad.id)
        situation.ended[iPad.id] = nil
        situation.failures = 0
        situation.requested = iPad.id
        work?.cancel()
        update()
    }

    func disconnect() {
        refresh()
        guard let active = situation.active else { return }
        situation.paused.insert(active)
        update()
    }

    /// Lets the iPad on the cable unlock this Mac, after its user has entered the password.
    func startUnlockingMac() {
        refresh()
        guard let iPad = situation.iPads.first(where: { $0.onUSB && (preferences.iPad == nil || preferences.iPad == $0.id) }),
              let hardwareID = unlocks?.hardwareID(of: iPad.name)
        else {
            SystemDialog.tell("This Mac doesn't know the iPad yet", "Unlock the iPad, plug it in again and tap Trust if it asks.")
            return
        }
        Task {
            do {
                guard let password = await askPassword(for: iPad, hardwareID) else { return }
                try password.save()
                unlocksMac = true
                LockScreen.askToType()
                refresh()
                if #available(macOS 27.3, *), !mayType { await allowTyping() }
            } catch {
                SystemDialog.tell("The password was not saved", error.localizedDescription)
            }
        }
    }

    /// Since 27.3 macOS doesn't ask for this permission, and the app isn't on the list until the user adds it.
    func allowTyping() async {
        if #available(macOS 27.3, *) {
            let steps = """
                In the list that opens, click +, choose Advanced Sidecar and then Override System Protections.

                This permission lets an app control the whole Mac. Advanced Sidecar uses it only to type your password \
                on the lock screen.
                """
            guard await SystemDialog.confirm("Allow Advanced Sidecar to type your password", steps, "Open System Settings") else { return }
        }
        LockScreen.openSettings()
    }

    private func askPassword(for iPad: IPad, _ hardwareID: String) async -> MacPassword? {
        let explanation = """
            Enter your password for this Mac. Advanced Sidecar keeps it in your keychain and types it on the lock screen \
            when you unlock this iPad on its cable.

            Anyone who can unlock the iPad will be able to unlock the Mac.
            """
        var message = explanation
        while let value = await SystemDialog.askPassword("Unlock this Mac with “\(iPad.name)”?", message) {
            let password = MacPassword(iPad: hardwareID, value: value)
            if await password.isAccepted() { return password }
            message = "This password is wrong. Try again.\n\n" + explanation
        }
        return nil
    }

    func stopUnlockingMac() {
        MacPassword.forget()
        if MacPassword.isInKeychain {
            SystemDialog.tell(
                "Your password is still in the keychain",
                "Advanced Sidecar couldn't delete it. Open Keychain Access, find “\(MacPassword.service)” and delete it there."
            )
        }
        unlocksMac = MacPassword.saved != nil
    }

    /// Whoever unlocks the iPad on the cable wants to see its display.
    private func resume(_ unlocked: UnlockedIPad) async {
        log.notice("Unlocked, with its passcode: \(unlocked.byPasscode)")
        var isMacLocked = LockScreen.isUp
        // Sidecar notices the cable up to two seconds after the iPad can be asked over USB.
        let isSeen = await waitUntil {
            isMacLocked = isMacLocked && LockScreen.isUp
            return plugged(unlocked.name) != nil
        }
        guard isSeen, let iPad = plugged(unlocked.name) else {
            log.notice("Sidecar doesn't see the unlocked iPad on USB")
            return
        }
        refresh()
        if preferences.whenClosed != .plugIn { situation.unlock(iPad.id, lockedAt: unlocked.lockedAt) }
        if preferences.keepsClosed(iPad.id, in: situation) {
            log.notice("The display was closed on this iPad and stays closed")
        } else if unlocksMac, isMacLocked {
            let isAllowed = unlocked.isGenuine && MacPassword.saved?.iPad == unlocked.hardwareID
            log.notice("The Mac is locked, this iPad may unlock it: \(isAllowed)")
            if isAllowed, unlocked.byPasscode { situation.opener = iPad.id }
        }
        if situation.active == iPad.id { wakeScreen() }
        // The last attempt failed perhaps only because the iPad was locked.
        if case .failed = phase { work?.cancel() }
        update()
    }

    /// Ends a session that would be left without its cable watcher.
    func stop() async {
        guard let active = situation.active, situation.cabled else { return }
        try? await sidecar?.disconnect(active)
    }

    private func update() {
        refresh()
        guard work == nil else { return }
        switch preferences.step(in: situation) {
        case .wait:
            situation.opener = nil
            if situation.active == nil { companion = nil }
        case .connect(let iPad):
            run { await self.start(iPad) }
        case .disconnect(let id):
            run { await self.end(id) }
        case .unlockMac:
            run { await self.unlockMac() }
        }
    }

    private func run(_ job: @escaping @MainActor () async -> Void) {
        work = Task {
            await job()
            work = nil
            update()
        }
    }

    private func refresh() {
        if unlocksMac { mayType = LockScreen.mayType }
        guard let sidecar else { return }
        let next = situation.updated(
            iPads: iPads,
            active: sidecar.active,
            // Sidecar ends a session by itself when the iPad would be the only display.
            pausesEndedSession: !isDisconnecting && (companion != nil || !Displays.monitors.isEmpty)
        )
        guard next != situation else { return }
        let isDisplayBack = next.isDisplayBack(since: situation)
        situation = next
        log.notice("Nearby: \(next.iPads.count), on USB: \(next.plugged.count), display on: \(next.active != nil)")
        // Sidecar lets go of the iPad when the Mac's screen falls asleep, and comes back when it wakes up.
        if isDisplayBack { wakeScreen() }
    }

    private func start(_ iPad: IPad) async {
        phase = .connecting
        do {
            try await open(iPad)
            situation.failures = 0
            log.notice("Connected, data link \(self.sidecar?.dataLink(of: iPad.id) ?? -1)")
        } catch {
            let failure = error as NSError
            phase = .failed(failure.domain == "SidecarErrorDomain" ? "The iPad didn't answer" : failure.localizedDescription)
            situation.recordFailure(of: iPad.id)
            log.error("Not connected: \(failure.localizedDescription, privacy: .public) (\(failure.domain, privacy: .public) \(failure.code))")
            try? await Task.sleep(for: Self.retryDelay)
        }
        phase = .idle
    }

    private func open(_ iPad: IPad) async throws {
        guard let sidecar else { return }
        situation.requested = nil
        if let endedAt = situation.ended.removeValue(forKey: iPad.id) {
            // A start fails while the iPad locks itself after the display was closed.
            try await Task.sleep(until: endedAt + .seconds(1), clock: .continuous)
        }
        wakeScreen()
        if Displays.monitors.isEmpty {
            // macOS refuses new displays for a moment while the screen wakes up.
            guard await waitUntil(showCompanion) else { throw LinkError.noCompanion }
        }
        try await sidecar.connect(iPad.id)
        if await waitUntil({ Displays.screen(of: iPad.id) != nil }), let screen = Displays.screen(of: iPad.id) {
            Displays.arrange(screen, as: preferences.arrangement, companion: companion?.id)
        }
        // Sidecar can report success and still close the session a moment later.
        try await Task.sleep(for: .seconds(2))
        refresh()
        guard situation.active == iPad.id || situation.ended[iPad.id] != nil else { throw LinkError.closedAtOnce }
    }

    private func end(_ id: UUID) async {
        guard let sidecar else { return }
        if !situation.paused.contains(id) {
            // The goodbye never reaches the iPad over a dead cable, so let Sidecar move to Wi-Fi first.
            let moved = await waitUntil { sidecar.isWireless(id) || sidecar.active != id || isPlugged(id) }
            log.notice("Unplugged, data link \(sidecar.dataLink(of: id) ?? -1), moved: \(moved)")
            refresh()
            guard preferences.step(in: situation) == .disconnect(id) else { return }
        }
        isDisconnecting = true
        defer { isDisconnecting = false }
        do {
            try await sidecar.disconnect(id)
            log.notice("Disconnected")
        } catch {
            log.error("Not disconnected: \(error.localizedDescription, privacy: .public)")
            try? await Task.sleep(for: Self.retryDelay)
        }
    }

    /// Types the password once. If macOS doesn't take it, the lock screen waits for the user as always.
    private func unlockMac() async {
        situation.opener = nil
        do {
            try await typePassword()
            log.notice("Mac unlocked")
        } catch {
            log.error("Mac not unlocked: \(error.localizedDescription, privacy: .public)")
        }
    }

    private func typePassword() async throws {
        guard let password = MacPassword.saved else { throw LinkError.noPassword }
        guard await password.isAccepted() else {
            stopUnlockingMac()
            throw LinkError.oldPassword
        }
        guard let process = await readyLockScreen() else {
            guard LockScreen.isUp else { return }
            throw LinkError.noLockScreen
        }
        // Sidecar can need a minute to get here, and the owner of the iPad may have locked it and left.
        guard let unlocks, unlocks.isOpen(password.iPad) else { throw LinkError.lockedAgain }
        LockScreen.type(password.value, into: process)
        // macOS drops the keys of an app that isn't allowed to type, so only now it is certain.
        guard await waitUntil({ !LockScreen.isUp }) else { throw LockScreen.mayType ? LinkError.stillLocked : LinkError.noAccess }
    }

    private func readyLockScreen() async -> pid_t? {
        // A lock screen that nobody uses soon turns the display off, perhaps just now.
        for _ in 0..<3 {
            wakeScreen()
            // Whoever opens the Mac in the meantime may lock it again, and then it has to stay locked.
            guard await waitUntil({ LockScreen.process != nil || !LockScreen.isUp }), LockScreen.isUp else { return nil }
            LockScreen.showPasswordField()
            // It takes a moment to appear.
            try? await Task.sleep(for: .milliseconds(500))
            if let process = LockScreen.process { return process }
        }
        return nil
    }

    private func isPlugged(_ id: UUID) -> Bool {
        iPads.contains { $0.id == id && $0.onUSB }
    }

    private func plugged(_ name: String) -> IPad? {
        iPads.first { $0.name == name && $0.onUSB }
    }

    private func showCompanion() -> Bool {
        companion = companion ?? CompanionDisplay()
        return companion.map { Displays.online.contains($0.id) } ?? false
    }

    private func waitUntil(_ condition: () -> Bool) async -> Bool {
        for _ in 0..<100 where !condition() {
            try? await Task.sleep(for: .milliseconds(100))
        }
        return condition()
    }

    private func wakeScreen() {
        var assertion = IOPMAssertionID(kIOPMNullAssertionID)
        IOPMAssertionDeclareUserActivity("iPad connected" as CFString, kIOPMUserActiveLocal, &assertion)
        Task {
            // While it lasts, a screen that somebody puts to sleep wakes up again at once.
            try? await Task.sleep(for: .seconds(5))
            IOPMAssertionRelease(assertion)
        }
    }
}
