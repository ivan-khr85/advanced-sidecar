import Foundation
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
    }

    private static let retryDelay = Duration.seconds(10)

    private(set) var situation = Situation()
    private(set) var phase = Phase.idle

    @ObservationIgnored private let sidecar = Sidecar()
    @ObservationIgnored private var unlocks: UnlockWatcher?
    @ObservationIgnored private var companion: CompanionDisplay?
    @ObservationIgnored private var work: Task<Void, Never>?
    @ObservationIgnored private let log = Logger(subsystem: Bundle.main.bundleIdentifier ?? "AdvancedSidecar", category: "link")

    var isSupported: Bool { sidecar != nil }
    private var preferences: Preferences { Preferences(.standard) }

    init() {
        guard isSupported else {
            log.error("Sidecar is missing or has changed in this version of macOS")
            return
        }
        for name in Sidecar.changeNotifications + [UserDefaults.didChangeNotification] {
            NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.update() }
            }
        }
        RemoteRequest.connect.observe { [weak self] in self?.connect() }
        RemoteRequest.disconnect.observe { [weak self] in self?.disconnect() }
        unlocks = UnlockWatcher { [weak self] name in
            Task { @MainActor in self?.resume(name) }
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
        situation.ended.remove(iPad.id)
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

    /// Whoever unlocks the iPad on the cable wants to see its display.
    private func resume(_ name: String) {
        refresh()
        guard let iPad = situation.iPads.first(where: { $0.onUSB && $0.name == name }) else { return }
        log.notice("Unlocked")
        situation.ended.remove(iPad.id)
        if situation.active == iPad.id { wakeScreen() }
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
            if situation.active == nil { companion = nil }
        case .connect(let iPad):
            run { await self.start(iPad) }
        case .disconnect(let id):
            run { await self.end(id) }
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
        guard let sidecar else { return }
        let next = situation.updated(
            iPads: sidecar.iPads,
            active: sidecar.active,
            pausesEndedSession: work == nil && !preferences.reconnect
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
        guard sidecar.active == iPad.id else { throw LinkError.closedAtOnce }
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
        do {
            try await sidecar.disconnect(id)
            log.notice("Disconnected")
        } catch {
            log.error("Not disconnected: \(error.localizedDescription, privacy: .public)")
            try? await Task.sleep(for: Self.retryDelay)
        }
    }

    private func isPlugged(_ id: UUID) -> Bool {
        sidecar?.iPads.contains { $0.id == id && $0.onUSB } ?? false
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
