import XCTest
@testable import TapsoTransit

/// When the trip list may show the provider's arrival estimate. All values SYNTHETIC.
final class ArrivalEstimateTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    private func trips() throws -> [TripOption] {
        let stops: [JejuTransitCatalog.Stop] = [
            .init(id: "SYN-B", name: "합성탑승", lat: 33.40, lng: 126.50),
            .init(id: "SYN-M", name: "합성경유", lat: 33.40, lng: 126.51),
            .init(id: "SYN-D", name: "합성하차", lat: 33.40, lng: 126.52),
        ]
        let index = DestinationSearchIndex(catalog: JejuTransitCatalog(
            catalogVersion: "0123456789abcdef", generatedAt: "2026-12-02T00:00:00.000Z", stops: stops,
            routes: [
                .init(routeId: "SYN200A", routeNo: "200", stops: [0, 1, 2]),
                .init(routeId: "SYN300", routeNo: "300", stops: [0, 2]),
            ]
        ))
        let destination = try XCTUnwrap(index.places.first { $0.name == "합성하차" })
        let boarding = try XCTUnwrap(index.boardingPlaces(toward: destination).first { $0.name == "합성탑승" })
        return index.trips(from: boarding, to: destination)
    }

    private func id(_ trips: [TripOption], _ routeID: String) throws -> String {
        try XCTUnwrap(trips.first { $0.route.routeId == routeID }).id
    }

    func testAnEstimateBelongsToItsOwnVariantAndTheSoonestBusWins() throws {
        let trips = try trips()
        let rows = [
            TransitAPIArrival(routeId: "SYN200A", routeNo: "200", stopsAway: 6, providerEstimateSeconds: 610),
            TransitAPIArrival(routeId: "SYN200A", routeNo: "200", stopsAway: 2, providerEstimateSeconds: 215),
            // Another variant of route 300: the number matches, the bus does not go this way.
            TransitAPIArrival(routeId: "SYN300-OTHER", routeNo: "300", stopsAway: 1, providerEstimateSeconds: 60),
        ]
        let shown = ArrivalEstimates.byTrip(trips, rows: rows, receivedAt: now.addingTimeInterval(-10), now: now)
        XCTAssertEqual(shown[try id(trips, "SYN200A")], TripArrivalEstimate(minutes: 4, stopsAway: 2))
        XCTAssertNil(shown[try id(trips, "SYN300")], "a route number alone is not this trip's bus")
    }

    func testUnderAMinuteHasNoNumberAndMinutesAreNeverZero() {
        XCTAssertNil(ArrivalEstimates.minutes(0))
        XCTAssertNil(ArrivalEstimates.minutes(59))
        XCTAssertEqual(ArrivalEstimates.minutes(60), 1)
        XCTAssertEqual(ArrivalEstimates.minutes(89), 1)
        XCTAssertEqual(ArrivalEstimates.minutes(90), 2)
        XCTAssertEqual(ArrivalEstimates.minutes(1_500), 25)
    }

    func testAnOldReadAnUnknownLabelOrAnImplausibleValueShowsNothing() throws {
        let trips = try trips()
        let good = TransitAPIArrival(routeId: "SYN300", routeNo: "300", stopsAway: 3, providerEstimateSeconds: 300)
        XCTAssertEqual(ArrivalEstimates.byTrip(trips, rows: [good], receivedAt: now, now: now).count, 1)
        XCTAssertTrue(ArrivalEstimates.byTrip(trips, rows: [good], receivedAt: nil, now: now).isEmpty, "no read time, no estimate")
        let stale = now.addingTimeInterval(-Double(TripPositionFreshness.staleAfterSeconds) - 1)
        XCTAssertTrue(ArrivalEstimates.byTrip(trips, rows: [good], receivedAt: stale, now: now).isEmpty, "as old as a stale position")
        for bad in [
            TransitAPIArrival(routeId: "SYN300", routeNo: "300", stopsAway: 3, providerEstimateSeconds: 300, label: "LIVE"),
            TransitAPIArrival(routeId: "SYN300", routeNo: "300", stopsAway: 3, providerEstimateSeconds: -1),
            TransitAPIArrival(routeId: "SYN300", routeNo: "300", stopsAway: 3, providerEstimateSeconds: .infinity),
            TransitAPIArrival(routeId: "SYN300", routeNo: "300", stopsAway: 3, providerEstimateSeconds: ArrivalEstimates.maxSeconds + 1),
            TransitAPIArrival(routeId: "SYN300", routeNo: "300", stopsAway: -2, providerEstimateSeconds: 300),
        ] {
            XCTAssertTrue(ArrivalEstimates.byTrip(trips, rows: [bad], receivedAt: now, now: now).isEmpty, "\(bad)")
        }
    }

    func testTheAnswerDecodesAndCarriesItsReadTime() throws {
        let json = #"{"items":[{"routeId":"SYN300","routeNo":"300","stopsAway":3,"providerEstimateSeconds":240,"label":"PROVIDER_ESTIMATE"}],"meta":{"provider":"tago","receivedAt":"2026-12-02T08:00:00.000Z","computedAt":null,"vehicle":null}}"#
        let list = try JSONDecoder().decode(TransitAPIArrivalList.self, from: Data(json.utf8))
        XCTAssertEqual(list.items, [TransitAPIArrival(routeId: "SYN300", routeNo: "300", stopsAway: 3, providerEstimateSeconds: 240)])
        XCTAssertEqual(list.meta.receivedAt, "2026-12-02T08:00:00.000Z")
    }
}
