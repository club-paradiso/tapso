import XCTest

/// Taps on the app, excluding keyboard strokes and passive waits. No session creation.
@MainActor
final class SetupJourneyTests: XCTestCase {
    private func button(_ app: XCUIApplication, containing text: String) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "label CONTAINS %@", text)).firstMatch
    }

    private func measureEntry(_ entry: String, query: String) {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-AppleLanguages", "(ko)", "-AppleLocale", "ko_KR"]
        app.launch()
        defer { app.terminate() }
        var count = 0
        func tap(_ target: XCUIElement) {
            XCTAssertTrue(target.waitForExistence(timeout: 12), "Missing control for \(entry) at tap \(count + 1)\n\(app.debugDescription)")
            target.tap()
            count += 1
        }
        let byNumber = entry == "route"
        tap(app.buttons[byNumber ? "live-ride-entry" : "destination-search"])
        #if BASELINE
        let field = app.textFields[byNumber ? "live-route-number" : "destination-query"]
        #else
        let field = app.searchFields.firstMatch
        #endif
        XCTAssertTrue(field.waitForExistence(timeout: 8))
        field.typeText(query)
        if byNumber {
            tap(button(app, containing: "노선 찾기"))
            tap(button(app, containing: "Omega777"))
            tap(button(app, containing: "Alpha"))
            tap(button(app, containing: "Omega777"))
        } else {
            if entry == "twoAddresses" {
                #if BASELINE
                tap(button(app, containing: "East"))
                #else
                XCTAssertTrue(app.staticTexts["East"].waitForExistence(timeout: 10))
                XCTAssertTrue(app.staticTexts["West"].waitForExistence(timeout: 10))
                XCTAssertFalse(button(app, containing: "East").exists)
                #endif
            }
            tap(button(app, containing: "Omega777"))
            tap(app.buttons["boarding-Alpha"])
            let trip = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "trip-")).firstMatch
            XCTAssertTrue(trip.waitForExistence(timeout: 10))
            if entry == "stop" {
                let labels = app.descendants(matching: .any).allElementsBoundByIndex.filter {
                    ($0.elementType == .staticText || $0.elementType == .button) && $0.frame.intersects(app.frame)
                }.map(\.label)
                print("TAPSO_TRIPS accessibilityLabelCharacters=\(labels.joined().count) labels=\(labels)")
                let shot = XCTAttachment(screenshot: app.screenshot())
                shot.name = "Trips"
                shot.lifetime = .keepAlways
                add(shot)
            }
            tap(trip)
        }
        XCTAssertTrue(app.navigationBars["버스 확인"].waitForExistence(timeout: 12), app.debugDescription)
        XCTAssertFalse(app.buttons["confirm-vehicle"].exists && app.buttons["confirm-vehicle"].isEnabled)
        print("TAPSO_SETUP entry=\(entry) taps=\(count) end=vehicleCheck")
    }

    func testStop() { measureEntry("stop", query: "777") }
    func testOneAddress() { measureEntry("oneAddress", query: "888") }
    func testTwoAddresses() { measureEntry("twoAddresses", query: "999") }
    func testRouteNumber() { measureEntry("route", query: "202") }
}
