import XCTest
@testable import TapsoTransit

/// One change between two buses. Every stop, route and coordinate is SYNTHETIC.
///
///   합성출발 ─ 100 ─ 합성환승A ─ 100 ─ 합성종점1
///   합성출발 ─ 200 ─ 합성먼길 ─ 합성환승B ─ 200 ─ 합성종점2
///   합성환승A[동] ─ 300 ─ 합성도착          (the pole across the road from 100's)
///   합성환승B ─ 400 ─ 합성도착
///   합성출발 ─ 500 ─ 합성직행도착           (a direct bus, to another destination)
final class TransferSearchTests: XCTestCase {
    private func index(missingCoordinate: Bool = false, farPole: Bool = false) -> DestinationSearchIndex {
        let stops: [JejuTransitCatalog.Stop] = [
            .init(id: "SYN-O", name: "합성출발", lat: 33.400, lng: 126.500),                         // 0
            .init(id: "SYN-A", name: "합성환승A[서]", lat: 33.400, lng: 126.510),                     // 1
            .init(id: "SYN-A2", name: "합성환승A[동]", lat: farPole ? 33.410 : 33.4002, lng: 126.510), // 2
            .init(id: "SYN-T1", name: "합성종점1", lat: 33.400, lng: 126.520),                        // 3
            .init(id: "SYN-F", name: "합성먼길", lat: 33.440, lng: 126.505),                          // 4
            .init(id: "SYN-B", name: "합성환승B", lat: missingCoordinate ? nil : 33.400, lng: missingCoordinate ? nil : 126.512), // 5
            .init(id: "SYN-T2", name: "합성종점2", lat: 33.390, lng: 126.520),                        // 6
            .init(id: "SYN-D", name: "합성도착", lat: 33.410, lng: 126.515),                          // 7
            .init(id: "SYN-X", name: "합성직행도착", lat: 33.380, lng: 126.500),                      // 8
        ]
        return DestinationSearchIndex(catalog: JejuTransitCatalog(
            catalogVersion: "0123456789abcdef", generatedAt: "2026-12-02T00:00:00.000Z", stops: stops,
            routes: [
                .init(routeId: "SYN100", routeNo: "100", stops: [0, 1, 3]),
                .init(routeId: "SYN200", routeNo: "200", stops: [0, 4, 5, 6]),
                .init(routeId: "SYN300", routeNo: "300", stops: [2, 7]),
                .init(routeId: "SYN400", routeNo: "400", stops: [5, 7]),
                .init(routeId: "SYN500", routeNo: "500", stops: [0, 8]),
            ]
        ))
    }

    private func place(_ index: DestinationSearchIndex, _ name: String) throws -> DestinationPlace {
        try XCTUnwrap(index.places.first { $0.name == name })
    }

    private func origin(_ index: DestinationSearchIndex, _ name: String) throws -> BoardingPlace {
        try XCTUnwrap(index.originPlaces().first { $0.name == name })
    }

    private func search(_ index: DestinationSearchIndex, from: String = "합성출발", to: String = "합성도착") throws -> [TransferTrip] {
        index.transferTrips(from: try origin(index, from), to: try place(index, to))
    }

    func testOriginPlacesIncludeFirstStopsAndLeaveOutPlacesNoBusLeaves() {
        let names = index().originPlaces().map(\.name)
        XCTAssertTrue(names.contains("합성출발"), "a stop that is only ever a first stop is still somewhere to board")
        XCTAssertTrue(names.contains("합성환승A"))
        XCTAssertFalse(names.contains("합성종점2"), "no bus leaves a last stop")
        XCTAssertFalse(names.contains("합성도착"))
        XCTAssertEqual(names, names.sorted())
    }

    func testNoDirectBusButTwoWaysWithOneChangeShortestRoadFirst() throws {
        let index = index()
        XCTAssertTrue(index.trips(from: try origin(index, "합성출발"), to: try place(index, "합성도착")).isEmpty, "no direct bus")
        let found = try search(index)
        XCTAssertEqual(found.map { "\($0.first.route.routeNo)>\($0.second.route.routeNo)@\($0.transferName)" }, ["100>300@합성환승A", "200>400@합성환승B"])
        let short = found[0], long = found[1]
        XCTAssertLessThan(try XCTUnwrap(short.rideMeters), try XCTUnwrap(long.rideMeters), "ordered by the road ridden")
        XCTAssertEqual(short.stopCount, 2)
        XCTAssertEqual(long.stopCount, 3)
        // The first ride ends where the rider changes; the second ends at the destination.
        XCTAssertEqual(short.first.boardingStopID, "SYN-O")
        XCTAssertEqual(short.first.destinationStopID, "SYN-A")
        XCTAssertEqual(short.second.boardingStopID, "SYN-A2", "the pole of the same name across the road")
        XCTAssertEqual(short.second.destinationStopID, "SYN-D")
        XCTAssertEqual(try XCTUnwrap(short.walkMeters), 22, accuracy: 3)
        XCTAssertEqual(long.walkMeters, 0, "the same pole")
    }

    func testADirectVariantIsNeverAFirstBus() throws {
        let index = index()
        XCTAssertTrue(try search(index, to: "합성직행도착").isEmpty, "500 goes there itself; no other bus does")
        XCTAssertTrue(try search(index, to: "합성종점1").isEmpty, "100 goes there itself")
    }

    func testPolesOfOneNameTooFarApartAreNotOnePlaceToChange() throws {
        let found = try search(index(farPole: true))
        XCTAssertEqual(found.map(\.transferName), ["합성환승B"], "1.1 km between the two 합성환승A poles is not a transfer")
    }

    func testOneMissingCoordinateRanksTheWholeSetByStops() throws {
        let found = try search(index(missingCoordinate: true))
        XCTAssertEqual(found.map(\.transferName), ["합성환승A", "합성환승B"])
        XCTAssertNil(found[1].rideMeters, "never guessed")
        XCTAssertNil(found[1].walkMeters)
        XCTAssertNotNil(found[0].rideMeters)
    }

    func testTheResultDoesNotDependOnCatalogOrderAndRespectsTheLimit() throws {
        let index = index()
        let reversed = DestinationSearchIndex(catalog: JejuTransitCatalog(
            catalogVersion: index.catalog.catalogVersion, generatedAt: index.catalog.generatedAt,
            stops: index.catalog.stops, routes: index.catalog.routes.reversed()
        ))
        XCTAssertEqual(try search(reversed).map(\.id), try search(index).map(\.id))
        let one = index.transferTrips(from: try origin(index, "합성출발"), to: try place(index, "합성도착"), limit: 1)
        XCTAssertEqual(one.map(\.transferName), ["합성환승A"])
    }

    func testBoardingAtTheDestinationOrAnUnknownPlaceFindsNothing() throws {
        let index = index()
        let destination = try place(index, "합성도착")
        let atDestination = BoardingPlace(name: destination.name, stopIndexes: destination.stopIndexes, routeCount: 0, latitude: nil, longitude: nil)
        XCTAssertTrue(index.transferTrips(from: atDestination, to: destination).isEmpty)
        let nowhere = BoardingPlace(name: "합성없음", stopIndexes: [], routeCount: 0, latitude: nil, longitude: nil)
        XCTAssertTrue(index.transferTrips(from: nowhere, to: destination).isEmpty)
    }
}
