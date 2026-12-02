import XCTest
@testable import TapsoTransit

/// Where a screen may draw the confirmed bus between two stop counts. All values SYNTHETIC.
final class RideBetweenStopsTests: XCTestCase {
    private func progress(_ sequence: Int, remaining: Int = 5, source: String = "provider_stop_sequence", toward: Double?) throws -> JourneySessionSnapshot.Progress {
        var fields = #""currentStopSequence":\#(sequence),"remainingStops":\#(remaining),"phase":"active","source":"\#(source)""#
        if let toward { fields += #","towardNextStop":\#(toward)"# }
        return try JSONDecoder().decode(JourneySessionSnapshot.Progress.self, from: Data("{\(fields)}".utf8))
    }

    private func guidance(_ phase: JourneyState, _ remaining: Int, freshness: DataFreshness = .fresh, estimated: Bool = false, rideLength: Int = 30) -> RideGuidance {
        RideGuidancePolicy.guidance(
            for: RideSignal(phase: phase, remainingStops: remaining, freshness: freshness, isEstimated: estimated),
            rideLength: rideLength
        )
    }

    func testAnAnswerWithoutTheFieldDecodesAndPlacesNothing() throws {
        let plain = try progress(4, toward: nil)
        XCTAssertNil(plain.towardNextStop)
        XCTAssertNil(RideBetweenStops.after(plain, previous: nil))
        XCTAssertNil(RideBetweenStops.after(nil, previous: RideBetweenStops(stopSequence: 4, share: 0.3)))
    }

    func testWithinOneStopTheShareNeverGoesBack() throws {
        let first = try XCTUnwrap(RideBetweenStops.after(try progress(4, toward: 0.3), previous: nil))
        XCTAssertEqual(first, RideBetweenStops(stopSequence: 4, share: 0.3))
        let scatter = RideBetweenStops.after(try progress(4, toward: 0.2), previous: first)
        XCTAssertEqual(scatter?.share, 0.3, "GPS scatter does not walk the marker backwards")
        let ahead = RideBetweenStops.after(try progress(4, toward: 0.6), previous: first)
        XCTAssertEqual(ahead?.share, 0.6)
        let silent = RideBetweenStops.after(try progress(4, toward: nil), previous: ahead)
        XCTAssertEqual(silent?.share, 0.6, "an answer without a share keeps what this stop showed")
    }

    func testANewStopStartsFromItsOwnReading() throws {
        let previous = RideBetweenStops(stopSequence: 4, share: 0.8)
        XCTAssertEqual(RideBetweenStops.after(try progress(5, remaining: 4, toward: 0.1), previous: previous), RideBetweenStops(stopSequence: 5, share: 0.1))
        XCTAssertNil(RideBetweenStops.after(try progress(5, remaining: 4, toward: nil), previous: previous), "never a share measured from another stop")
    }

    func testOnlyTheProvidersOwnStopOrderQualifies() throws {
        XCTAssertNil(RideBetweenStops.after(try progress(4, source: "retained_last_known", toward: 0.5), previous: nil))
        XCTAssertNil(RideBetweenStops.after(try progress(4, source: "near_stop_estimate", toward: 0.5), previous: nil))
        XCTAssertNil(RideBetweenStops.after(try progress(9, remaining: 0, toward: 0.5), previous: nil), "at the destination there is no next stop")
        XCTAssertEqual(RideBetweenStops.after(try progress(4, toward: 3), previous: nil)?.share, 0.9, "a share past the bound is capped")
        XCTAssertNil(RideBetweenStops.after(try progress(4, toward: -0.2), previous: nil))
    }

    func testTheShareIsDrawnOnlyBesideALiveCountOfTheRidersOwnRide() {
        XCTAssertEqual(RideBetweenStops.drawable(0.4, guidance: guidance(.active, 8), remaining: 8), 0.4)
        XCTAssertEqual(RideBetweenStops.drawable(0.4, guidance: guidance(.approachingDestination, 2), remaining: 2), 0.4)
        XCTAssertEqual(RideBetweenStops.drawable(0.4, guidance: guidance(.nextStopIsDestination, 1), remaining: 1), 0.4)
        XCTAssertEqual(RideBetweenStops.drawable(nil, guidance: guidance(.active, 8), remaining: 8), 0)
        XCTAssertEqual(RideBetweenStops.drawable(0.4, guidance: guidance(.active, 8, freshness: .stale), remaining: 8), 0, "an aged count stays on its stop")
        XCTAssertEqual(RideBetweenStops.drawable(0.4, guidance: guidance(.active, 8, estimated: true), remaining: 8), 0, "never on top of an estimate")
        XCTAssertEqual(RideBetweenStops.drawable(0.4, guidance: guidance(.active, 14, rideLength: 10), remaining: 14), 0, "the bus has not reached the rider yet")
        XCTAssertEqual(RideBetweenStops.drawable(0.4, guidance: guidance(.arrived, 0), remaining: 0), 0)
    }

    func testTheRailPositionMovesBetweenTwoCountsAndNeverReachesTheNextOne() {
        XCTAssertEqual(RideBetweenStops.railProgress(remaining: 8, total: 10), 0.2, accuracy: 1e-9)
        XCTAssertEqual(RideBetweenStops.railProgress(remaining: 8, total: 10, towardNext: 0.5), 0.25, accuracy: 1e-9)
        XCTAssertLessThan(RideBetweenStops.railProgress(remaining: 8, total: 10, towardNext: 5), RideBetweenStops.railProgress(remaining: 7, total: 10))
        XCTAssertEqual(RideBetweenStops.railProgress(remaining: 0, total: 10, towardNext: 0.5), 1, "arrived is the destination")
        XCTAssertEqual(RideBetweenStops.railProgress(remaining: -1, total: 10, towardNext: 0.5), 0, "an unknown count is no progress")
        XCTAssertEqual(RideBetweenStops.railProgress(remaining: 14, total: 10, towardNext: 0.5), 0.05, accuracy: 1e-9)
    }
}
