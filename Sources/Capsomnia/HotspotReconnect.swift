import Foundation

struct HotspotReconnectConfiguration: Equatable {
    static let defaultRetryIntervalSeconds = 60

    var enabled = false
    var ssid = ""
    let retryIntervalSeconds: Int

    init(
        enabled: Bool = false,
        ssid: String = "",
        retryIntervalSeconds: Int = HotspotReconnectConfiguration.defaultRetryIntervalSeconds
    ) {
        self.enabled = enabled
        self.ssid = ssid.trimmingCharacters(in: .whitespacesAndNewlines)
        self.retryIntervalSeconds = max(1, retryIntervalSeconds)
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

enum HotspotScanOutcome: String {
    case notRun, notFound, found, failed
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
    var join: (String, String, HotspotJoinPermit, @escaping (HotspotJoinResult, HotspotScanOutcome) -> Void) -> Void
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
    private enum Attempt {
        case quick, fallback
    }

    private let dependencies: HotspotReconnectDependencies
    private let onStatus: (HotspotReconnectStatus) -> Void
    private(set) var status: HotspotReconnectStatus = .disabled
    private var configuration = HotspotReconnectConfiguration()
    private var active = false
    private var generation: UInt64 = 0
    private var monitorGeneration: UInt64 = 0
    private var previous: HotspotPath?
    private var started: TimeInterval?
    private var quickAttempts = 0
    private var fallbackAttempts = 0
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
        if let started {
            dependencies.log("outage_end outage_seconds=\(Int(dependencies.now() - started))")
        }
        started = nil
        quickAttempts = 0
        fallbackAttempts = 0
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
        guard path == .offline else { publish(.ready); return }

        let now = dependencies.now()
        started = now
        let timestamp = ISO8601DateFormatter().string(from: Date())
        dependencies.log("outage_start=\(timestamp) outage_seconds=0 fallback_interval_seconds=\(configuration.retryIntervalSeconds) fallback_timing=first_from_outage_then_from_attempt_end")
        if origin == .ordinaryWiFi {
            publish(.waiting)
            schedule(.quick, after: 5)
        } else {
            scheduleFallback(after: now)
        }
    }

    private func scheduleFallback(after reference: TimeInterval) {
        let deadline = reference + TimeInterval(configuration.retryIntervalSeconds)
        schedule(.fallback, after: max(0, deadline - dependencies.now()))
    }

    private func schedule(_ kind: Attempt, after delay: TimeInterval) {
        let current = generation
        cancelTimer = dependencies.schedule(delay) { [weak self] in
            guard let self, current == self.generation else { return }
            self.attempt(kind)
        }
    }

    private func finishQuick(started: TimeInterval) {
        publish(.exhausted)
        scheduleFallback(after: started)
    }

    private func attempt(_ kind: Attempt) {
        guard let started else { return }
        guard !dependencies.pathIsHealthy() else { pathChanged(.unknown); return }
        let began = dependencies.now()
        if kind == .quick, began - started >= 120 {
            finishQuick(started: started)
            return
        }
        // A cancelled CoreWLAN call can still be completing on its worker queue.
        guard !jobInFlight else { schedule(kind, after: 1); return }

        let number: Int
        switch kind {
        case .quick:
            quickAttempts += 1
            number = quickAttempts
        case .fallback:
            fallbackAttempts += 1
            number = fallbackAttempts
        }

        let log = dependencies.log
        let now = dependencies.now
        let key = kind == .quick ? "attempt" : "fallback_attempt"
        let label = "\(key)=\(number)"
        log("\(label) outage_seconds=\(Int(began - started))")
        func logResult(_ result: String, scan: HotspotScanOutcome) {
            let ended = now()
            log("\(label) scan=\(scan.rawValue) result=\(result) attempt_ms=\(Int((ended - began) * 1000)) outage_seconds=\(Int(ended - started))")
        }

        guard dependencies.locationAllowed() else {
            logResult("needsLocation", scan: .notRun)
            block(.needsLocation)
            return
        }
        let permit = HotspotJoinPermit(pathIsHealthy: dependencies.pathIsHealthy)
        self.permit = permit
        let current = generation
        let ssid = configuration.ssid
        publish(.joining)
        jobInFlight = true
        dependencies.readPassword(ssid, permit) { [weak self] result in
            guard let self else { return }
            guard current == self.generation, permit.canProceed else {
                self.jobInFlight = false
                logResult("cancelled", scan: .notRun)
                if current == self.generation { self.pathChanged(.unknown) }
                return
            }
            switch result {
            case .missing, .unreadable:
                self.jobInFlight = false
                let reason: HotspotReconnectStatus = result == .missing ? .passwordMissing : .passwordUnreadable
                logResult(String(describing: reason), scan: .notRun)
                self.block(reason)
            case .password(let password):
                self.dependencies.join(ssid, password, permit) { [weak self] result, scan in
                    guard let self else { return }
                    self.jobInFlight = false
                    logResult(String(describing: result), scan: scan)
                    guard current == self.generation else { return }
                    self.finishAttempt(kind, result: result, started: started)
                }
            }
        }
    }

    private func finishAttempt(_ kind: Attempt, result: HotspotJoinResult, started: TimeInterval) {
        switch result {
        case .associated:
            publish(.ready)
            scheduleFallback(after: kind == .quick ? started : dependencies.now())
        case .cancelled:
            pathChanged(.unknown)
        case .credentialsRejected:
            block(.credentialsRejected)
        default:
            let status: HotspotReconnectStatus = result == .targetNotVisible ? .targetNotVisible :
                result == .interfaceUnavailable ? .interfaceUnavailable : .associationFailed
            if kind == .fallback {
                publish(status)
                scheduleFallback(after: dependencies.now())
                return
            }
            let delays: [TimeInterval] = [5, 10, 20, 30]
            guard quickAttempts <= delays.count,
                  dependencies.now() + delays[quickAttempts - 1] - started < 120 else {
                finishQuick(started: started)
                return
            }
            publish(status)
            schedule(.quick, after: delays[quickAttempts - 1])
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
