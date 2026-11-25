import XCTest
@testable import Capsomnia

final class HotspotReconnectTests: XCTestCase {
    private final class TimerJob {
        let delay: TimeInterval
        let action: () -> Void
        var cancelled = false
        init(_ delay: TimeInterval, _ action: @escaping () -> Void) { self.delay = delay; self.action = action }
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
        var joins: [(HotspotJoinResult) -> Void] = []
        var permits: [HotspotJoinPermit] = []
        lazy var service = HotspotReconnectService(dependencies: HotspotReconnectDependencies(
            startPath: { [unowned self] _, callback in
                paths.append(callback)
                return { self.stops += 1 }
            },
            pathIsHealthy: { [unowned self] in healthRead?() ?? healthy },
            locationAllowed: { [unowned self] in allowed },
            readPassword: { [unowned self] _, permit, callback in permits.append(permit); reads.append(callback) },
            join: { [unowned self] _, _, permit, callback in permits.append(permit); joins.append(callback) },
            now: { [unowned self] in now },
            schedule: { [unowned self] delay, action in
                let timer = TimerJob(delay, action)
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
            now += timer.delay
            timer.fire()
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

    func testOnlyOrdinaryWiFiCanArmAnOutage() {
        for origin in [HotspotPath.offline, .hotspot(matchesTarget: false), .hotspot(matchesTarget: true),
                       .otherRoute, .unknown, .radioOff] {
            let h = Harness(); h.start(); h.path(origin); h.path(.offline)
            XCTAssertTrue(h.timers.isEmpty)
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
            h.fire(); h.reads.last?(.password("fixture")); h.joins.last?(.targetNotVisible)
        }
        XCTAssertEqual(h.service.status, .exhausted)
        XCTAssertEqual(h.joins.count, 5)
        XCTAssertTrue(h.timers.allSatisfy { $0.cancelled })
        let slow = Harness(); slow.start(); slow.outage(); slow.now = 121; slow.fire()
        XCTAssertEqual(slow.service.status, .exhausted)
        XCTAssertTrue(slow.reads.isEmpty)
    }

    func testConfigurationFailuresBlockUntilEdited() {
        for result in [HotspotPasswordRead.missing, .unreadable, .password("invalid")] {
            let h = Harness(); h.start(); h.outage(); h.fire(); h.reads[0](result)
            h.joins.last?(.credentialsRejected)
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

    func testWakeDiscardsHistoryAndWaitsBeforeResampling() {
        let h = Harness(); h.start(); h.outage()
        h.service.willSleep(); h.service.didWake()
        h.path(.ordinaryWiFi); h.path(.offline)
        XCTAssertTrue(h.reads.isEmpty)
        XCTAssertEqual(h.paths.count, 1)
        XCTAssertEqual(h.timers.last?.delay, 5)
        h.fire(); XCTAssertEqual(h.paths.count, 2)
        h.path(.offline)
        XCTAssertTrue(h.timers.allSatisfy { $0.cancelled })
        h.outage(); h.fire(); XCTAssertEqual(h.reads.count, 1)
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
            worker.join(ssid: "Fixture", password: "fixture", permit: permit) { result in
                XCTAssertEqual(result, recover ? .associated : .cancelled)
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
