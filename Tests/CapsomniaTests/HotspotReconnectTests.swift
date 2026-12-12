import XCTest
@testable import Capsomnia

final class HotspotReconnectTests: XCTestCase {
    private final class TimerJob {
        let delay: TimeInterval
        let deadline: TimeInterval
        let action: () -> Void
        var cancelled = false
        init(delay: TimeInterval, deadline: TimeInterval, action: @escaping () -> Void) {
            self.delay = delay
            self.deadline = deadline
            self.action = action
        }
        func fire() { if !cancelled { cancelled = true; action() } }
    }
    private final class Harness {
        var now: TimeInterval = 0
        var healthy = false
        var healthRead: (() -> Bool)?
        var allowed = true
        var paths: [(HotspotPath) -> Void] = []
        var stops = 0
        var timers: [TimerJob] = []
        var reads: [(HotspotPasswordRead) -> Void] = []
        var joins: [(HotspotJoinResult, HotspotScanOutcome) -> Void] = []
        var logs: [String] = []
        var permits: [HotspotJoinPermit] = []
        lazy var service = HotspotReconnectService(dependencies: HotspotReconnectDependencies(
            startPath: { [unowned self] _, callback in
                paths.append(callback)
                return { self.stops += 1 }
            },
            pathIsHealthy: { [unowned self] in healthRead?() ?? healthy },
            log: { [unowned self] in logs.append($0) },
            locationAllowed: { [unowned self] in allowed },
            readPassword: { [unowned self] _, permit, callback in permits.append(permit); reads.append(callback) },
            join: { [unowned self] _, _, permit, callback in permits.append(permit); joins.append(callback) },
            now: { [unowned self] in now },
            schedule: { [unowned self] delay, action in
                let timer = TimerJob(delay: delay, deadline: now + delay, action: action)
                timers.append(timer)
                return { timer.cancelled = true }
            }
        ))
        func start(_ ssid: String = "Phone") {
            service.setActive(true, configuration: HotspotReconnectConfiguration(enabled: true, ssid: ssid))
        }
        func path(_ path: HotspotPath) { healthy = path != .offline; paths.last?(path) }
        func outage() { path(.ordinaryWiFi); path(.offline) }
        func fire() {
            guard let timer = timers.last else { return XCTFail("Missing timer") }
            advance(to: max(timer.deadline, now))
        }
        func advance(to time: TimeInterval) {
            while let next = timers.filter({ !$0.cancelled && $0.deadline <= time })
                .min(by: { $0.deadline < $1.deadline }) {
                now = max(next.deadline, now)
                next.fire()
            }
            now = time
        }
        func missHotspot() {
            reads.last?(.password("fixture"))
            joins.last?(.targetNotVisible, .notFound)
        }
    }

    func testClassifiesOnlyIdentifiedWiFi() {
        let router = DefaultRoute(interface: "wifi", gateway: "10.0.0.1", address: "10.0.0.2")
        let phone = DefaultRoute(interface: "wifi", gateway: "172.20.10.1", address: "172.20.10.2")
        XCTAssertEqual(HotspotPath.classifyWiFi(matchesTarget: false, route: router, interface: "wifi"), .ordinaryWiFi)
        XCTAssertEqual(HotspotPath.classifyWiFi(matchesTarget: true, route: router, interface: "wifi"), .hotspot(matchesTarget: true))
        XCTAssertEqual(HotspotPath.classifyWiFi(matchesTarget: nil, route: phone, interface: "wifi"), .hotspot(matchesTarget: nil))
        XCTAssertEqual(HotspotPath.classifyWiFi(matchesTarget: nil, route: router, interface: "wifi"), .unknown)
        XCTAssertEqual(HotspotPath.classifyWiFi(matchesTarget: false, route: router, interface: "wired"), .unknown)
    }

    func testOnlyOrdinaryWiFiCanArmQuickRetries() {
        for origin in [HotspotPath.offline, .hotspot(matchesTarget: false), .hotspot(matchesTarget: true),
                       .otherRoute, .unknown, .radioOff] {
            let h = Harness(); h.start(); h.path(origin); h.path(.offline)
            XCTAssertEqual(h.timers.last?.delay, 60)
        }
        let h = Harness(); h.start(); h.outage()
        XCTAssertEqual(h.timers.last?.delay, 5)
        XCTAssertTrue(h.reads.isEmpty)
    }

    func testRecoveryRadioOffOrWiredCancelsAndLateCallbacksCannotJoin() {
        for recovery in [HotspotPath.ordinaryWiFi, .otherRoute, .radioOff, .unknown] {
            let h = Harness(); h.start(); h.outage(); h.fire()
            h.path(recovery)
            XCTAssertFalse(h.permits[0].canProceed)
            h.reads[0](.password("fixture"))
            XCTAssertTrue(h.joins.isEmpty)
        }
        let h = Harness(); h.start(); h.outage(); h.healthy = true; h.fire()
        XCTAssertTrue(h.reads.isEmpty)
    }

    func testStopOrCapsOffRevokesPendingPermit() {
        let h = Harness(); h.start(); h.outage(); h.fire()
        h.service.setActive(false, configuration: HotspotReconnectConfiguration(enabled: true, ssid: "Phone"))
        XCTAssertFalse(h.permits[0].canProceed)
        h.reads[0](.password("fixture"))
        XCTAssertTrue(h.joins.isEmpty)
        XCTAssertEqual(h.service.status, .sessionInactive)
    }

    func testRetriesHaveCountAndElapsedLimits() {
        let h = Harness(); h.start(); h.outage()
        for delay in [5, 5, 10, 20, 30] {
            XCTAssertEqual(h.timers.last?.delay, Double(delay))
            h.fire(); h.missHotspot()
        }
        XCTAssertEqual(h.service.status, .exhausted)
        XCTAssertEqual(h.joins.count, 5)
        XCTAssertEqual(h.timers.last?.delay, 0)
        XCTAssertEqual(h.reads.count, 5)
        h.advance(to: 70)
        XCTAssertEqual(h.reads.count, 6)
        let slow = Harness(); slow.start(); slow.outage(); slow.now = 121; slow.fire()
        XCTAssertEqual(slow.reads.count, 1)
        XCTAssertTrue(slow.logs.contains("fallback_attempt=1 outage_seconds=121"))
        XCTAssertFalse(slow.logs.contains { $0.hasPrefix("attempt=") })
    }

    func testConfigurationFailuresBlockUntilEdited() {
        for result in [HotspotPasswordRead.missing, .unreadable, .password("invalid")] {
            let h = Harness(); h.start(); h.outage(); h.fire(); h.reads[0](result)
            h.joins.last?(.credentialsRejected, .found)
            XCTAssertEqual(h.service.status, result == .missing ? .passwordMissing :
                result == .unreadable ? .passwordUnreadable : .credentialsRejected)
            h.outage()
            XCTAssertEqual(h.timers.count, 1)
            h.service.invalidateCredentialsOrPermission(); h.outage(); h.fire()
            XCTAssertEqual(h.reads.count, 2)
        }
        let h = Harness(); h.allowed = false; h.start()
        XCTAssertEqual(h.service.status, .needsLocation)
        XCTAssertTrue(h.paths.isEmpty)
        h.allowed = true; h.service.invalidateCredentialsOrPermission()
        XCTAssertEqual(h.paths.count, 1)
    }

    func testFallbackWaitsOneMinuteAfterHotspotLossAndRepeatsAfterEachResult() {
        let h = Harness(); h.start(); h.path(.hotspot(matchesTarget: true)); h.path(.offline)
        h.advance(to: 59)
        XCTAssertTrue(h.reads.isEmpty)
        h.advance(to: 60)
        XCTAssertEqual(h.reads.count, 1)
        h.advance(to: 63)
        h.missHotspot()
        XCTAssertEqual(h.service.status, .targetNotVisible)
        XCTAssertTrue(h.logs.contains { $0.hasPrefix("outage_start=") && $0.contains("fallback_interval_seconds=60 ") })
        XCTAssertTrue(h.logs.contains("fallback_attempt=1 scan=notFound result=targetNotVisible attempt_ms=3000 outage_seconds=63"))
        h.advance(to: 122)
        XCTAssertEqual(h.reads.count, 1)
        h.advance(to: 123)
        h.missHotspot()
        h.advance(to: 183)
        XCTAssertEqual(h.reads.count, 3)
        XCTAssertTrue(h.logs.contains("fallback_attempt=2 outage_seconds=123"))
    }

    func testCustomFallbackIntervalAppliesToOfflineOutageAndFollowingAttempts() {
        let h = Harness()
        h.service.setActive(true, configuration: .init(enabled: true, ssid: "Phone", retryIntervalSeconds: 7))
        h.path(.offline)
        h.advance(to: 6)
        XCTAssertTrue(h.reads.isEmpty)
        h.advance(to: 7)
        XCTAssertEqual(h.reads.count, 1)
        h.advance(to: 9)
        h.missHotspot()
        XCTAssertEqual(h.timers.last?.deadline, 16)
        XCTAssertTrue(h.logs.contains { $0.contains("fallback_interval_seconds=7 ") })

        h.advance(to: 12)
        let previousRetry = h.timers.last
        h.service.setActive(true, configuration: .init(enabled: true, ssid: "Phone", retryIntervalSeconds: 2))
        h.path(.offline)
        XCTAssertTrue(previousRetry?.cancelled == true)
        h.advance(to: 13)
        XCTAssertEqual(h.reads.count, 1)
        h.advance(to: 14)
        XCTAssertEqual(h.reads.count, 2)
        h.advance(to: 16)
        XCTAssertEqual(h.reads.count, 2)
    }

    func testFallbackResetsAfterRouteRecoveryRadioOffOrDisabling() {
        let enabled = HotspotReconnectConfiguration(enabled: true, ssid: "Phone")
        for reset: (Harness) -> Void in [
            { $0.path(.otherRoute) },
            { $0.path(.radioOff) },
            { $0.service.setActive(false, configuration: enabled) },
            { $0.service.setActive(true, configuration: HotspotReconnectConfiguration(enabled: false, ssid: "Phone")) }
        ] {
            let h = Harness(); h.start(); h.path(.offline)
            h.advance(to: 59)
            reset(h)
            h.advance(to: 600)
            XCTAssertTrue(h.reads.isEmpty)
            h.start(); h.path(.offline)
            h.advance(to: 659)
            XCTAssertTrue(h.reads.isEmpty)
            h.advance(to: 660)
            XCTAssertEqual(h.reads.count, 1)
            XCTAssertTrue(h.logs.contains("fallback_attempt=1 outage_seconds=60"))
        }
    }

    func testWiredOnlyNeverArmsFallback() {
        let h = Harness(); h.start(); h.path(.ordinaryWiFi); h.path(.otherRoute)
        h.advance(to: 900)
        XCTAssertTrue(h.timers.isEmpty)
        XCTAssertTrue(h.reads.isEmpty)
    }

    func testWakeDiscardsHistoryAndWaitsBeforeResampling() {
        let h = Harness(); h.start(); h.path(.offline)
        h.advance(to: 59)
        h.service.willSleep()
        h.advance(to: 600)
        h.service.didWake()
        h.path(.ordinaryWiFi); h.path(.offline)
        XCTAssertEqual(h.paths.count, 1)
        h.advance(to: 604)
        XCTAssertTrue(h.reads.isEmpty)
        XCTAssertEqual(h.paths.count, 1)
        h.advance(to: 605)
        XCTAssertEqual(h.paths.count, 2)
        h.path(.offline)
        h.advance(to: 664)
        XCTAssertTrue(h.reads.isEmpty)
        h.advance(to: 665)
        XCTAssertEqual(h.reads.count, 1)
    }

    func testFallbackCannotOverlapSlowQuickAttempt() {
        let h = Harness(); h.start(); h.outage(); h.fire()
        h.reads[0](.password("fixture"))
        h.advance(to: 320)
        XCTAssertEqual(h.reads.count, 1)
        XCTAssertEqual(h.joins.count, 1)
        h.joins[0](.targetNotVisible, .notFound)
        h.advance(to: 320)
        XCTAssertEqual(h.reads.count, 2)
        h.missHotspot()
        XCTAssertEqual(h.joins.count, 2)
        XCTAssertEqual(h.timers.last?.deadline, 380)
    }

    func testFallbackStopsOnMissingOrUnreadablePasswordOrDeniedLocation() {
        for result in [HotspotPasswordRead.missing, .unreadable] {
            let h = Harness(); h.start(); h.path(.offline); h.fire()
            h.reads[0](result)
            h.advance(to: 900)
            XCTAssertEqual(h.service.status, result == .missing ? .passwordMissing : .passwordUnreadable)
            XCTAssertEqual(h.reads.count, 1)
            XCTAssertTrue(h.joins.isEmpty)
        }
        let h = Harness(); h.start(); h.path(.offline); h.allowed = false; h.fire()
        h.advance(to: 900)
        XCTAssertEqual(h.service.status, .needsLocation)
        XCTAssertTrue(h.reads.isEmpty)
    }

    func testJoinWorkerEndsAttemptWhenTargetIsNotVisible() {
        let done = expectation(description: "join completed")
        let worker = HotspotJoinWorker(scan: { ssid, _ in
            XCTAssertEqual(ssid, "Fixture")
            return .failure(.targetNotVisible)
        })
        worker.join(ssid: "Fixture", password: "fixture", permit: HotspotJoinPermit()) { result, scan in
            XCTAssertEqual(result, .targetNotVisible)
            XCTAssertEqual(scan, .notFound)
            done.fulfill()
        }
        wait(for: [done], timeout: 2)
    }

    func testJoinWorkerChecksCancellationAfterPendingScanBeforeAssociation() {
        for recover in [false, true] {
            let permit = HotspotJoinPermit()
            let entered = expectation(description: "scan entered")
            let done = expectation(description: "join completed")
            let gate = DispatchSemaphore(value: 0)
            var associated = false
            let worker = HotspotJoinWorker(scan: { _, _ in
                entered.fulfill()
                gate.wait()
                return .success { associated = true }
            })
            worker.join(ssid: "Fixture", password: "fixture", permit: permit) { result, scan in
                XCTAssertEqual(result, recover ? .associated : .cancelled)
                XCTAssertEqual(scan, .found)
                done.fulfill()
            }
            wait(for: [entered], timeout: 2)
            if !recover { permit.cancel() }
            gate.signal()
            wait(for: [done], timeout: 2)
            XCTAssertEqual(associated, recover)
        }
    }
}
