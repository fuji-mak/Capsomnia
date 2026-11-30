import XCTest
@testable import Capsomnia

final class HotspotPreferencesTests: XCTestCase {
    func testConfigurationDefaultsToDisabledAndTrimsSSID() {
        XCTAssertEqual(HotspotReconnectConfiguration().enabled, false)
        XCTAssertEqual(HotspotReconnectConfiguration(ssid: "  Phone \n").ssid, "Phone")
    }

    func testHotspotLabelsAndStatusesAreLocalizedForAllLanguages() throws {
        let statuses: [HotspotReconnectStatus] = [.sessionInactive, .needsSSID, .waiting,
            .joining, .needsLocation, .passwordMissing, .passwordUnreadable, .targetNotVisible,
            .interfaceUnavailable, .associationFailed]
        for language in AppLanguage.allCases {
            let strings = HotspotStrings.localized(for: language)
            XCTAssertFalse(strings.title.isEmpty)
            XCTAssertFalse(strings.password.isEmpty)
            XCTAssertTrue(strings.instantHotspot.contains("26"))
            XCTAssertNil(strings.status(.disabled))
            XCTAssertNil(strings.status(.ready))
            for status in statuses {
                XCTAssertFalse(try XCTUnwrap(strings.status(status)).isEmpty)
                if language != .english {
                    XCTAssertNotEqual(strings.status(status), HotspotStrings.localized(for: .english).status(status))
                }
            }
        }
    }
}
