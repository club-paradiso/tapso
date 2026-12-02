import XCTest
@testable import TapsoTransit

/// "Which trip should I take, and why?" Every route, stop and coordinate here
/// is SYNTHETIC: a short variant (1 stop to ride), its twin under a second
/// route ID, and a long variant (3 stops to ride), all from 합성탑승 to 합성하차.
final class TripRankingTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    private func index() -> DestinationSearchIndex {
        var stops: [JejuTransitCatalog.Stop] = [
            .init(id: "SYN-B", name: "합성탑승", lat: 33.400, lng: 126.500),
            .init(id: "SYN-D", name: "합성하차", lat: 33.390, lng: 126.500),
            .init(id: "SYN-M1", name: "합성경유1", lat: 33.400, lng: 126.510),
            .init(id: "SYN-M2", name: "합성경유2", lat: 33.390, lng: 126.510),
        ]
        // Indexes 4...9: stops before boarding, 0.0045° (~0.5 km) apart.
        for k in 1...6 { stops.append(.init(id: "SYN-P\(k)", name: "합성이전\(k)", lat: 33.400 + 0.0045 * Double(k), lng: 126.500)) }
        let before = [9, 8, 7, 6, 5, 4]
        return DestinationSearchIndex(catalog: JejuTransitCatalog(
            catalogVersion: "0123456789abcdef", generatedAt: "2026-12-01T00:00:00.000Z", stops: stops,
            routes: [
                .init(routeId: "SYN200", routeNo: "200", stops: before + [0, 2, 3, 1]),
                .init(routeId: "SYN300B", routeNo: "300", stops: before + [0, 1]),
                .init(routeId: "SYN300", routeNo: "300", stops: before + [0, 1]),
            ]
        ))
    }

    private func trips(_ index: DestinationSearchIndex) throws -> [TripOption] {
        let destination = try XCTUnwrap(index.places.first { $0.name == "합성하차" })
        let boarding = try XCTUnwrap(index.boardingPlaces(toward: destination).first { $0.name == "합성탑승" })
        return index.trips(from: boarding, to: destination)
    }

    private func ids(_ ranked: [RankedTrip]) -> [String] { ranked.map(\.trip.route.routeId) }

    func testWithoutBusPositionsTheOrderIsShortestRideAndNothingIsBest() throws {
        let index = index()
        let ranked = TripRanking.rank(try trips(index), approaches: [:], readAt: nil, now: now)
        XCTAssertEqual(ids(ranked), ["SYN300", "SYN300B", "SYN200"], "fewest stops, then route number, then route ID")
        XCTAssertFalse(ranked.contains { $0.isBest })
        XCTAssertEqual(ranked.map(\.isShortest), [true, true, false])
        XCTAssertEqual(ranked[2].reasons, [.ride(stops: 3)])
    }

    // MARK: Shortest by distance

    /// Stops do not compare across routes: here the "express" rides 2 stops over a long
    /// detour and the local rides 3 stops straight there. Every coordinate is SYNTHETIC.
    private func detourIndex(missingCoordinate: Bool = false) -> DestinationSearchIndex {
        let stops: [JejuTransitCatalog.Stop] = [
            .init(id: "SYN-B", name: "합성탑승", lat: 33.400, lng: 126.500),
            .init(id: "SYN-D", name: "합성하차", lat: 33.400, lng: 126.530),
            // The express's one stop in between: far to the north.
            .init(id: "SYN-X", name: "합성우회", lat: 33.460, lng: 126.515),
            // The local's two stops in between: on the line.
            .init(id: "SYN-L1", name: "합성직선1", lat: 33.400, lng: 126.510),
            .init(id: "SYN-L2", name: "합성직선2", lat: missingCoordinate ? nil : 33.400, lng: missingCoordinate ? nil : 126.520),
        ]
        return DestinationSearchIndex(catalog: JejuTransitCatalog(
            catalogVersion: "0123456789abcdef", generatedAt: "2026-12-01T00:00:00.000Z", stops: stops,
            routes: [
                .init(routeId: "SYN-EXPRESS", routeNo: "100", stops: [0, 2, 1]),
                .init(routeId: "SYN-LOCAL", routeNo: "400", stops: [0, 3, 4, 1]),
            ]
        ))
    }

    private func rideMeters(_ index: DestinationSearchIndex, _ trips: [TripOption]) -> [String: Int] {
        Dictionary(uniqueKeysWithValues: trips.compactMap { trip in index.rideMeters(of: trip).map { (trip.id, $0) } })
    }

    func testShortestIsTheLeastRoadNotTheFewestStops() throws {
        let index = detourIndex()
        let all = try trips(index)
        let meters = rideMeters(index, all)
        let express = try XCTUnwrap(all.first { $0.route.routeId == "SYN-EXPRESS" })
        let local = try XCTUnwrap(all.first { $0.route.routeId == "SYN-LOCAL" })
        XCTAssertLessThan(express.stopCount, local.stopCount)
        XCTAssertGreaterThan(try XCTUnwrap(meters[express.id]), 4 * (try XCTUnwrap(meters[local.id])))

        let ranked = TripRanking.rank(all, approaches: [:], readAt: nil, now: now, rideMeters: meters)
        XCTAssertEqual(ids(ranked), ["SYN-LOCAL", "SYN-EXPRESS"], "without bus positions the order is the shorter road")
        XCTAssertEqual(ranked.map(\.shortestBy), [.distance, nil])
        XCTAssertEqual(ranked.map(\.rideMeters), [meters[local.id], meters[express.id]])

        // Without the distances the same list falls back to stops, and says so.
        let byStops = TripRanking.rank(all, approaches: [:], readAt: nil, now: now)
        XCTAssertEqual(ids(byStops), ["SYN-EXPRESS", "SYN-LOCAL"])
        XCTAssertEqual(byStops.map(\.shortestBy), [.stops, nil])
    }

    func testOneMissingCoordinateFallsBackToStopsForTheWholeList() throws {
        let index = detourIndex(missingCoordinate: true)
        let all = try trips(index)
        let meters = rideMeters(index, all)
        XCTAssertEqual(meters.count, 1, "the local's road is not known: never guessed")
        let ranked = TripRanking.rank(all, approaches: [:], readAt: nil, now: now, rideMeters: meters)
        XCTAssertEqual(ranked.map(\.shortestBy), [.stops, nil], "one basis for the whole list")
        XCTAssertEqual(ids(ranked), ["SYN-EXPRESS", "SYN-LOCAL"])
    }

    func testRoadsWithinAHundredMetresAreTheSameLength() throws {
        let index = index()
        let all = try trips(index)
        var meters = rideMeters(index, all)
        let twins = all.filter { $0.route.routeNo == "300" }
        // The twins ride the same road; shift one by less than the tolerance.
        meters[twins[0].id] = try XCTUnwrap(meters[twins[0].id]) + TripRanking.sameRoadMeters - 1
        let ranked = TripRanking.rank(all, approaches: [:], readAt: nil, now: now, rideMeters: meters)
        XCTAssertEqual(ids(ranked), ["SYN300", "SYN300B", "SYN200"], "a difference under the tolerance does not reorder")
        XCTAssertEqual(ranked.map(\.shortestBy), [.distance, .distance, nil])

        // All the same length: nothing is "shortest".
        let same = TripRanking.rank(twins, approaches: [:], readAt: nil, now: now, rideMeters: meters)
        XCTAssertEqual(same.map(\.shortestBy), [nil, nil])
    }

    func testAnObservedApproachingBusOutranksAShorterRide() throws {
        let index = index()
        let all = try trips(index)
        let long = try XCTUnwrap(all.first { $0.route.routeId == "SYN200" })
        let approach = try XCTUnwrap(index.approach(of: long, vehicleSequences: [4]))
        let ranked = TripRanking.rank(all, approaches: [long.id: approach], readAt: now.addingTimeInterval(-20), now: now)
        XCTAssertEqual(ids(ranked), ["SYN200", "SYN300", "SYN300B"])
        XCTAssertEqual(ranked.map(\.isBest), [true, false, false])
        XCTAssertEqual(ranked.map(\.isShortest), [false, true, true], "best and shortest are separate claims")
        XCTAssertEqual(ranked[0].reasons, [.busApproaching(approach, ageSeconds: 20), .ride(stops: 3)])
        XCTAssertEqual(ranked[0].reasons.map(\.kind), [.observed, .fixed])
    }

    func testAmongApproachingBusesTheNearerComesFirstAndTiesFallToTheShorterRide() throws {
        let index = index()
        let all = try trips(index)
        let long = try XCTUnwrap(all.first { $0.route.routeId == "SYN200" })
        let short = try XCTUnwrap(all.first { $0.route.routeId == "SYN300" })
        let twin = try XCTUnwrap(all.first { $0.route.routeId == "SYN300B" })
        let near = try XCTUnwrap(index.approach(of: long, vehicleSequences: [5]))
        let far = try XCTUnwrap(index.approach(of: short, vehicleSequences: [2]))
        var ranked = TripRanking.rank(all, approaches: [long.id: near, short.id: far], readAt: now, now: now)
        XCTAssertEqual(ids(ranked), ["SYN200", "SYN300", "SYN300B"])
        XCTAssertEqual(ranked.filter(\.isBest).count, 1)

        let same = try XCTUnwrap(index.approach(of: twin, vehicleSequences: [5]))
        ranked = TripRanking.rank(all, approaches: [long.id: near, twin.id: same], readAt: now, now: now)
        XCTAssertEqual(ids(ranked), ["SYN300B", "SYN200", "SYN300"], "equally near buses: the shorter ride first")
    }

    func testStalePositionsAreNotEvidence() throws {
        let index = index()
        let all = try trips(index)
        let long = try XCTUnwrap(all.first { $0.route.routeId == "SYN200" })
        let approach = try XCTUnwrap(index.approach(of: long, vehicleSequences: [4]))
        let readAt = now.addingTimeInterval(-(TripPositionFreshness.staleAfterSeconds + 1))
        let ranked = TripRanking.rank(all, approaches: [long.id: approach], readAt: readAt, now: now)
        XCTAssertEqual(ids(ranked), ["SYN300", "SYN300B", "SYN200"])
        XCTAssertFalse(ranked.contains { $0.isBest })
        XCTAssertFalse(ranked.flatMap(\.reasons).contains { $0.kind == .observed })
    }

    func testTheOrderDoesNotDependOnTheOrderOfTheInput() throws {
        let index = index()
        let all = try trips(index)
        let long = try XCTUnwrap(all.first { $0.route.routeId == "SYN200" })
        let approach = try XCTUnwrap(index.approach(of: long, vehicleSequences: [4]))
        for approaches in [[:], [long.id: approach]] as [[String: TripApproach]] {
            let expected = ids(TripRanking.rank(all, approaches: approaches, readAt: now, now: now))
            for permutation in [[0, 1, 2], [0, 2, 1], [1, 0, 2], [1, 2, 0], [2, 0, 1], [2, 1, 0]] {
                let shuffled = permutation.map { all[$0] }
                XCTAssertEqual(ids(TripRanking.rank(shuffled, approaches: approaches, readAt: now, now: now)), expected)
            }
        }
    }

    func testShortestIsNotClaimedWhenEveryTripIsAsShort() throws {
        let index = index()
        let twins = try trips(index).filter { $0.route.routeNo == "300" }
        XCTAssertFalse(TripRanking.rank(twins, approaches: [:], readAt: nil, now: now).contains { $0.isShortest })
        XCTAssertFalse(TripRanking.rank([twins[0]], approaches: [:], readAt: nil, now: now)[0].isShortest)
    }

    func testAWalkIsAnEstimateAndAScheduleNoteIsScheduledAndNeitherChangesTheOrder() throws {
        let index = index()
        let all = try trips(index)
        let plain = TripRanking.rank(all, approaches: [:], readAt: nil, now: now)
        let ranked = TripRanking.rank(
            all, approaches: [:], readAt: nil, now: now, walkStraightLineMeters: 300,
            scheduleNotes: ["300": .lastScheduledDeparturePassed]
        )
        XCTAssertEqual(ids(ranked), ids(plain))
        XCTAssertEqual(ranked[0].reasons, [
            .ride(stops: 1), .walk(minutes: NearbyStops.walkMinutes(forStraightLine: 300), straightLineMeters: 300),
            .schedule(.lastScheduledDeparturePassed),
        ])
        XCTAssertEqual(ranked[0].reasons.map(\.kind), [.fixed, .estimate, .scheduled])
        XCTAssertEqual(ranked[2].reasons.map(\.kind), [.fixed, .estimate], "a note is for its own route number only")
    }
}
