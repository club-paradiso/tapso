import XCTest
@testable import TapsoTransit

/// One count for every surface (UX audit U-03): the number, how well it is known, what it counts.
final class RideCountDisplayTests: XCTestCase {
    private func guidance(_ phase: JourneyState, _ remaining: Int, freshness: DataFreshness = .fresh, offline: Bool = false, estimated: Bool = false, rideLength: Int = 8) -> RideGuidance {
        RideGuidancePolicy.guidance(
            for: RideSignal(phase: phase, remainingStops: remaining, freshness: freshness, isOffline: offline, isEstimated: estimated),
            rideLength: rideLength
        )
    }

    func testALiveCountIsTheNumberAtFullStrength() {
        let count = guidance(.active, 5).countPresentation(remaining: 5)
        XCTAssertEqual(count, RideCountDisplay(value: 5, kind: .live, isWaiting: false))
        XCTAssertEqual(count?.text, "5")
        XCTAssertEqual(count?.isMuted, false)
    }

    func testAnEstimateIsMarkedAndMutedWhileRidingAndWhileWaiting() {
        let riding = guidance(.active, 5, estimated: true).countPresentation(remaining: 5)
        XCTAssertEqual(riding?.text, "~5")
        XCTAssertEqual(riding?.kind, .estimated)
        XCTAssertEqual(riding?.isMuted, true)
        let waiting = guidance(.active, 11, estimated: true).countPresentation(remaining: 11)
        XCTAssertEqual(waiting, RideCountDisplay(value: 3, kind: .estimated, isWaiting: true), "3 stops before boarding an 8-stop ride")
        XCTAssertEqual(waiting?.text, "~3")
    }

    func testAnOldCountIsLastKnown() {
        let delayed = guidance(.active, 5, freshness: .aging).countPresentation(remaining: 5)
        XCTAssertEqual(delayed?.kind, .lastKnown)
        XCTAssertEqual(delayed?.text, "5")
        XCTAssertEqual(delayed?.isMuted, true)
        XCTAssertEqual(guidance(.active, 5, offline: true).countPresentation(remaining: 5)?.kind, .lastKnown)
    }

    func testAWithheldOrUnknownCountHasNoPresentation() {
        XCTAssertNil(guidance(.arrived, 0).countPresentation(remaining: 0))
        XCTAssertNil(guidance(.active, -1).countPresentation(remaining: -1))
    }

    func testWaitingCountsTheBusToTheBoardingStop() {
        let waiting = guidance(.active, 10).countPresentation(remaining: 10)
        XCTAssertEqual(waiting, RideCountDisplay(value: 2, kind: .live, isWaiting: true))
    }
}
