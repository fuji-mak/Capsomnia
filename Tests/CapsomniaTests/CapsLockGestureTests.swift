import XCTest
@testable import Capsomnia

final class CapsLockGestureTests: XCTestCase {
    func testRepeatedTapsOnlySwitchInput() {
        var press = CapsLockPress()
        for start in [1.0, 2.0, 3.0] {
            XCTAssertTrue(press.begin(at: start))
            XCTAssertEqual(press.release(at: start + 0.499), .switchInput)
            XCTAssertNil(press.hold())
        }
    }

    func testLongHoldNeverSwitchesInputOrRepeats() {
        var press = CapsLockPress()
        XCTAssertTrue(press.begin(at: 0))
        XCTAssertFalse(press.begin(at: 0.2))
        XCTAssertEqual(press.hold(), .toggleAwake)
        XCTAssertNil(press.hold())
        XCTAssertNil(press.release(at: 2))
        XCTAssertNil(press.release(at: 2))
    }

    func testBoundaryIfTimerIsDelayed() {
        var press = CapsLockPress()
        XCTAssertTrue(press.begin(at: 1))
        XCTAssertEqual(press.release(at: 1.5), .toggleAwake)
        XCTAssertNil(press.hold())
        XCTAssertTrue(press.begin(at: 2))
        XCTAssertEqual(press.release(at: 2.05), .switchInput)
    }

    func testMappingPreservesOtherKeysAndRejectsConflicts() {
        let other = [CapsLockMapping.source: 1, CapsLockMapping.destination: 2]
        let pair = CapsLockMapping.pair
        XCTAssertEqual(CapsLockMapping.addingMapping(to: [other], restoring: false), [other, pair])
        XCTAssertNil(CapsLockMapping.addingMapping(to: [pair], restoring: false))
        XCTAssertEqual(CapsLockMapping.addingMapping(to: [other, pair], restoring: true), [other, pair])
        for conflict in [
            [CapsLockMapping.source: CapsLockMapping.capsLock, CapsLockMapping.destination: 3],
            [CapsLockMapping.source: 4, CapsLockMapping.destination: CapsLockMapping.f18],
            [CapsLockMapping.source: CapsLockMapping.f18, CapsLockMapping.destination: 5]
        ] {
            XCTAssertNil(CapsLockMapping.addingMapping(to: [conflict], restoring: false))
        }
    }
}
