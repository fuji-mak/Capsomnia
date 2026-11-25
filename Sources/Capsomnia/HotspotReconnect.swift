import Foundation
import Network

struct HotspotReconnectConfiguration: Equatable {
    var enabled = false
    var ssid = ""

    init(enabled: Bool = false, ssid: String = "") {
        self.enabled = enabled
        self.ssid = ssid.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

enum HotspotReconnectStatus: Equatable {
    case disabled, sessionInactive, needsSSID, ready, waiting, joining
    case exhausted, credentialsRejected, needsLocation, passwordMissing, passwordUnreadable
    case targetNotVisible, interfaceUnavailable, associationFailed
}

enum HotspotPasswordRead: Equatable {
    case password(String), missing, unreadable
}

enum HotspotJoinResult: Equatable {
    case associated, credentialsRejected, cancelled, targetNotVisible, interfaceUnavailable, failed
}

enum HotspotPath: Equatable {
    case ordinaryWiFi, hotspot(matchesTarget: Bool?), otherRoute, radioOff, offline, unknown

    static func classifyWiFi(matchesTarget: Bool?, route: DefaultRoute, interface: String?) -> Self {
        if matchesTarget == true { return .hotspot(matchesTarget: true) }
        guard let interface, route.interface == interface, let gateway = route.gateway,
              let address = route.address else { return .unknown }
        if MobileHotspotRoute.isMobileHotspot(gateway: gateway, address: address) {
            return .hotspot(matchesTarget: matchesTarget)
        }
        return matchesTarget == false ? .ordinaryWiFi : .unknown
    }
}

final class HotspotJoinPermit {
    private let lock = NSLock()
    private var valid = true
    private let pathIsHealthy: () -> Bool

    init(pathIsHealthy: @escaping () -> Bool = { false }) {
        self.pathIsHealthy = pathIsHealthy
    }

    func cancel() {
        lock.lock()
        valid = false
        lock.unlock()
    }

    var canProceed: Bool {
        lock.lock()
        let current = valid
        lock.unlock()
        return current && !pathIsHealthy()
    }
}

struct HotspotReconnectDependencies {
    // Completion handlers and path updates must be delivered on the main thread.
    var startPath: (String, @escaping (HotspotPath) -> Void) -> (() -> Void)
    var pathIsHealthy: () -> Bool
    var log: (String) -> Void = { _ in }
    var locationAllowed: () -> Bool
    var readPassword: (String, HotspotJoinPermit, @escaping (HotspotPasswordRead) -> Void) -> Void
    var join: (String, String, HotspotJoinPermit, @escaping (HotspotJoinResult) -> Void) -> Void
    var now: () -> TimeInterval = { ProcessInfo.processInfo.systemUptime }
    var schedule: (TimeInterval, @escaping () -> Void) -> (() -> Void) = { delay, action in
        let timer = Timer(timeInterval: delay, repeats: false) { _ in action() }
        RunLoop.main.add(timer, forMode: .common)
        return { timer.invalidate() }
    }
}

/// Call only on the main thread. One physical job remains occupied until its callback,
/// even after cancellation, because CoreWLAN association cannot be interrupted.
final class HotspotReconnectService {
    private let dependencies: HotspotReconnectDependencies
    private let onStatus: (HotspotReconnectStatus) -> Void
    private(set) var status: HotspotReconnectStatus = .disabled
    private var configuration = HotspotReconnectConfiguration()
    private var active = false
    private var generation: UInt64 = 0
    private var monitorGeneration: UInt64 = 0
    private var previous: HotspotPath?
    private var started: TimeInterval?
    private var attempts = 0
    private var blocked: HotspotReconnectStatus?
    private var sleeping = false
    private var resumeAfter: TimeInterval = 0
    private var stopPath: (() -> Void)?
    private var cancelTimer: (() -> Void)?
    private var permit: HotspotJoinPermit?
    private var jobInFlight = false

    init(dependencies: HotspotReconnectDependencies, onStatus: @escaping (HotspotReconnectStatus) -> Void = { _ in }) {
        self.dependencies = dependencies
        self.onStatus = onStatus
    }

    func setActive(_ capsLockOn: Bool, configuration: HotspotReconnectConfiguration) {
        guard self.configuration != configuration || active != capsLockOn else { return }
        if self.configuration != configuration { blocked = nil }
        reset()
        self.configuration = configuration
        active = capsLockOn
        startIfNeeded()
    }

    func invalidateCredentialsOrPermission() {
        blocked = nil
        reset()
        startIfNeeded()
    }

    func willSleep() {
        sleeping = true
        reset()
    }

    func didWake() {
        reset()
        sleeping = false
        resumeAfter = dependencies.now() + 5
        startIfNeeded()
    }

    func stop() {
        reset()
        active = false
        publish(.disabled)
    }

    private func reset() {
        monitorGeneration += 1
        stopPath?()
        stopPath = nil
        previous = nil
        cancelOutage()
    }

    private func cancelOutage() {
        generation += 1
        permit?.cancel()
        permit = nil
        cancelTimer?()
        cancelTimer = nil
        started = nil
        attempts = 0
    }

    private func startIfNeeded() {
        guard configuration.enabled else { publish(.disabled); return }
        guard !configuration.ssid.isEmpty else { publish(.needsSSID); return }
        guard active else { publish(.sessionInactive); return }
        guard !sleeping else { return }
        let remaining = resumeAfter - dependencies.now()
        if remaining > 0 {
            publish(.waiting)
            cancelTimer = dependencies.schedule(remaining) { [weak self] in self?.startIfNeeded() }
            return
        }
        if let blocked { publish(blocked); return }
        guard dependencies.locationAllowed() else { block(.needsLocation); return }
        publish(.ready)
        let current = monitorGeneration
        stopPath = dependencies.startPath(configuration.ssid) { [weak self] path in
            guard let self, current == self.monitorGeneration else { return }
            self.pathChanged(path)
        }
    }

    private func pathChanged(_ path: HotspotPath) {
        guard previous != path else { return }
        dependencies.log("path from=\(String(describing: previous)) to=\(path)")
        let origin = previous
        previous = path
        cancelOutage()
        guard path == .offline, origin == .ordinaryWiFi else {
            dependencies.log("skip reason=\(path == .offline ? "origin_not_ordinary" : "path_not_offline")")
            publish(.ready)
            return
        }
        started = dependencies.now()
        publish(.waiting)
        schedule(5)
    }

    private func schedule(_ delay: TimeInterval) {
        let current = generation
        cancelTimer = dependencies.schedule(delay) { [weak self] in
            guard let self, current == self.generation else { return }
            self.attempt()
        }
    }

    private func attempt() {
        guard let started else { return }
        guard !dependencies.pathIsHealthy() else { pathChanged(.unknown); return }
        guard dependencies.now() - started < 120 else { publish(.exhausted); return }
        // A cancelled CoreWLAN call can still be completing on its worker queue.
        guard !jobInFlight else { schedule(1); return }
        guard dependencies.locationAllowed() else { block(.needsLocation); return }
        let permit = HotspotJoinPermit(pathIsHealthy: dependencies.pathIsHealthy)
        self.permit = permit
        let current = generation
        let ssid = configuration.ssid
        attempts += 1
        let began = dependencies.now()
        dependencies.log("attempt=\(attempts) outage_seconds=\(Int(began - started))")
        publish(.joining)
        jobInFlight = true
        dependencies.readPassword(ssid, permit) { [weak self] result in
            guard let self else { return }
            guard current == self.generation, permit.canProceed else {
                self.jobInFlight = false
                if current == self.generation { self.pathChanged(.unknown) }
                return
            }
            switch result {
            case .missing, .unreadable:
                self.jobInFlight = false
                self.block(result == .missing ? .passwordMissing : .passwordUnreadable)
            case .password(let password):
                self.dependencies.join(ssid, password, permit) { [weak self] result in
                    guard let self else { return }
                    self.jobInFlight = false
                    self.dependencies.log("result=\(result) attempt_ms=\(Int((self.dependencies.now() - began) * 1000)) outage_seconds=\(Int(self.dependencies.now() - started))")
                    guard current == self.generation else { return }
                    switch result {
                    case .associated: self.publish(.ready)
                    case .cancelled: self.pathChanged(.unknown)
                    case .credentialsRejected: self.block(.credentialsRejected)
                    default:
                        let delays: [TimeInterval] = [5, 10, 20, 30]
                        guard self.attempts <= delays.count,
                              self.dependencies.now() + delays[self.attempts - 1] - started < 120 else {
                            self.publish(.exhausted); return
                        }
                        self.publish(result == .targetNotVisible ? .targetNotVisible :
                            result == .interfaceUnavailable ? .interfaceUnavailable : .associationFailed)
                        self.schedule(delays[self.attempts - 1])
                    }
                }
            }
        }
    }

    private func block(_ reason: HotspotReconnectStatus) {
        blocked = reason
        reset()
        publish(reason)
    }

    private func publish(_ status: HotspotReconnectStatus) {
        guard self.status != status else { return }
        self.status = status
        dependencies.log("status=\(status)")
        onStatus(status)
    }
}
