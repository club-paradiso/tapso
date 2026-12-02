import XCTest
@testable import Tapso

/// The "돌아갈 시간" countdown speaks the language it was started in, not the extension's.
final class ReturnCountdownLanguageTests: XCTestCase {
    private func attributes(language: String?) -> TapsoReturnAttributes {
        // SYNTHETIC.
        TapsoReturnAttributes(routeID: "SYN-202-E", routeNumber: "202", startStopName: "합성출발", endStopName: "합성도착",
                              beAtStopByText: "21:40", lastDeparture: "24:10", language: language)
    }

    func testEveryLineFollowsTheCountdownsLanguage() {
        for language in ["ko", "en", "zh-Hans", "ja"] {
            let attributes = attributes(language: language)
            XCTAssertEqual(ReturnText.headline(attributes, isLate: false),
                           String(format: RideText.string("returnTrip.level.leaveBy", language: language), "21:40"), language)
            XCTAssertEqual(ReturnText.detail(attributes, isLate: true),
                           String(format: RideText.string("returnTrip.activity.late.body", language: language), RideText.clock("24:10", language: language)), language)
            XCTAssertTrue(ReturnText.accessibility(attributes, isLate: false).contains(
                String(format: RideText.string("a11y.route", language: language), "202")), language)
        }
        XCTAssertNotEqual(ReturnText.headline(attributes(language: "en"), isLate: false),
                          ReturnText.headline(attributes(language: "ko"), isLate: false))
    }

    func testACountdownStartedBeforeTheLanguageFieldStillDecodes() throws {
        let old = #"{"routeID":"SYN-202-E","routeNumber":"202","startStopName":"합성출발","endStopName":"합성도착","beAtStopByText":"21:40","lastDeparture":"21:50"}"#
        let decoded = try JSONDecoder().decode(TapsoReturnAttributes.self, from: Data(old.utf8))
        XCTAssertNil(decoded.language)
        XCTAssertEqual(decoded.lastDeparture, "21:50")
    }
}
