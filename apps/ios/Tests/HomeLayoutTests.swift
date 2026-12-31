import CoreLocation
import UserNotifications
import TapsoTransit
import XCTest
@testable import Tapso

/// Home is destination-first for every rider; a repeat ride stays one tap
/// (`LIVE_RIDE_RELIABILITY_HOME_V3.md` §10).
final class HomeLayoutTests: XCTestCase {
    func testLargeStopNameKeepsShortWordsTogether() {
        let name = "제주 시청"
        let rendered = StopRow.wrappedName(name)
        XCTAssertEqual(rendered, "제\u{2060}주 시\u{2060}청")
        XCTAssertEqual(rendered.replacingOccurrences(of: "\u{2060}", with: ""), name)
    }

    private func journey(_ route: String, _ destination: String) -> SavedJourney {
        SavedJourney(
            routeID: RouteID(rawValue: "SYN-\(route)"),
            routeNumber: route,
            headsign: "합성 종점",
            boardingStopID: StopID(rawValue: "SYN-B"),
            boardingStopName: "합성 정류장",
            destinationStopID: StopID(rawValue: "SYN-\(destination)"),
            destinationStopName: destination,
            lastRiddenAt: Date(timeIntervalSince1970: 0)
        )
    }

    func testAFirstRideExplainsThenSearches() {
        let sections = HomeLayout.sections(for: JourneyLibrary(), showsDemo: false)
        XCTAssertEqual(sections.first, .intro, "the intro card carries the search field")
        XCTAssertFalse(sections.contains(.rideAgain))
        XCTAssertFalse(sections.contains(.sample), "no sample ride in a release build")
        XCTAssertEqual(sections.last, .privacy)
    }

    func testAReturningRiderIsAskedWhereTheyAreGettingOffFirst() throws {
        var library = JourneyLibrary()
        library.recordRide(journey("365", "합성 도착 A"), at: Date(timeIntervalSince1970: 100))
        let sections = HomeLayout.sections(for: library, showsDemo: true)
        XCTAssertEqual(sections.first, .destination, "destination search is the primary action, above the fold")
        let destination = try XCTUnwrap(sections.firstIndex(of: .destination))
        let rideAgain = try XCTUnwrap(sections.firstIndex(of: .rideAgain))
        let otherWays = try XCTUnwrap(sections.firstIndex(of: .otherWays))
        XCTAssertLessThan(destination, rideAgain, "the last ride is a shortcut below the question")
        XCTAssertLessThan(rideAgain, otherWays)
        XCTAssertFalse(sections.contains(.sample), "a returning rider never sees the sample")
    }

    func testTheLastRideLeadsTheRideAgainRowsAndIsNotRepeated() {
        let a = journey("365", "합성 도착 A")
        let b = journey("202", "합성 도착 B")
        let c = journey("315", "합성 도착 C")
        var library = JourneyLibrary()
        library.recordRide(b, at: Date(timeIntervalSince1970: 100))
        library.recordRide(c, at: Date(timeIntervalSince1970: 150))
        library.recordRide(a, at: Date(timeIntervalSince1970: 200))
        _ = library.toggleFavorite(id: a.id)
        _ = library.toggleFavorite(id: b.id)
        let rows = HomeLayout.rideAgainJourneys(in: library)
        XCTAssertEqual(rows.first?.id, a.id, "the latest ride first")
        XCTAssertEqual(rows.map(\.id), [a.id, b.id], "favourites follow, the latest not twice; a plain older ride is not listed")
    }

    func testManyFavouritesDoNotPushTheSearchDown() {
        var library = JourneyLibrary()
        for index in 0..<12 {
            let saved = journey("\(100 + index)", "합성 도착 \(index)")
            library.recordRide(saved, at: Date(timeIntervalSince1970: Double(index)))
            _ = library.toggleFavorite(id: saved.id)
        }
        XCTAssertEqual(HomeLayout.sections(for: library, showsDemo: false).first, .destination)
    }

    func testRecentStopChipsDoNotRepeatTheRideAgainRows() {
        let a = journey("365", "합성 도착 A")
        let b = journey("202", "합성 도착 B")
        var library = JourneyLibrary()
        library.recordRide(b, at: Date(timeIntervalSince1970: 100))
        library.recordRide(a, at: Date(timeIntervalSince1970: 200))
        XCTAssertEqual(HomeLayout.rideAgainJourneys(in: library).map(\.id), [a.id])
        XCTAssertEqual(HomeLayout.recentDestinationNames(in: library), ["합성 도착 B"], "the last ride's stop is a row, not also a chip")
    }

    func testAReturningRiderFindsGuideAndPrivacyInSettingsNotOnHome() {
        var library = JourneyLibrary()
        library.recordRide(journey("365", "합성 도착 A"), at: Date(timeIntervalSince1970: 100))
        let sections = HomeLayout.sections(for: library, showsDemo: false)
        XCTAssertFalse(sections.contains(.privacy))
        XCTAssertEqual(sections, [.destination, .rideAgain, .home, .otherWays])
    }

    func testInTheEveningARegisteredHomeComesRightBelowTheQuestion() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try XCTUnwrap(TimeZone(identifier: "Asia/Seoul"))
        func at(_ hour: Int) throws -> Date { try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 12, day: 14, hour: hour))) }
        var library = JourneyLibrary()
        library.recordRide(journey("365", "합성 도착 A"), at: Date(timeIntervalSince1970: 100))
        let evening = HomeLayout.sections(for: library, showsDemo: false, hasHome: true, now: try at(21), calendar: calendar)
        XCTAssertEqual(Array(evening.prefix(2)), [.destination, .home], "the question stays first")
        let morning = HomeLayout.sections(for: library, showsDemo: false, hasHome: true, now: try at(8), calendar: calendar)
        XCTAssertEqual(Array(morning.prefix(2)), [.destination, .rideAgain])
        let noHome = HomeLayout.sections(for: library, showsDemo: false, hasHome: false, now: try at(21), calendar: calendar)
        XCTAssertEqual(Array(noHome.prefix(2)), [.destination, .rideAgain], "an unregistered home never jumps up")
        XCTAssertTrue(HomeLayout.isEvening(try at(4), calendar: calendar))
        XCTAssertFalse(HomeLayout.isEvening(try at(5), calendar: calendar))
    }

    func testPermissionWordsCoverEveryStatus() {
        XCTAssertEqual(PermissionSnapshot.notificationKey(.notDetermined), "settings.status.notAsked")
        XCTAssertEqual(PermissionSnapshot.notificationKey(.denied), "settings.status.off")
        XCTAssertEqual(PermissionSnapshot.notificationKey(.provisional), "settings.status.on")
        XCTAssertEqual(PermissionSnapshot.locationKey(.authorizedAlways), "settings.status.always")
        XCTAssertEqual(PermissionSnapshot.locationKey(.authorizedWhenInUse), "settings.status.whileUsing")
        XCTAssertEqual(PermissionSnapshot.locationKey(.restricted), "settings.status.off")
    }

    @MainActor
    func testRepeatingTheLastRideIsStillOneTapToTheBusCheck() async throws {
        let model = TapsoAppModel(store: JourneyStore(defaults: UserDefaults(suiteName: "tapso.tests.\(UUID().uuidString)")!), liveActivity: nil)
        model.speed = .manual
        model.startDemo()
        await model.confirmVehicle(try XCTUnwrap(model.vehicleCheck.proposals.first))
        await model.finishRide()
        model.dismissOutcome()
        let latest = try XCTUnwrap(HomeLayout.rideAgainJourneys(in: model.library).first)
        model.rideAgain(latest)
        XCTAssertEqual(model.path, [.vehicleCheck])
    }
}

/// "어디서 타요?" without typing (`TAPSO_V6_CLARITY.md`, D1).
/// The rules under test are statics on SwiftUI views, which are main-actor isolated.
@MainActor
final class BoardingListTests: XCTestCase {
    private func place(_ name: String, routes: Int) -> BoardingPlace {
        BoardingPlace(name: name, stopIndexes: [0], routeCount: routes, latitude: nil, longitude: nil)
    }

    func testMostBusesFirstAndEqualCountsKeepCatalogOrder() {
        let places = [place("합성 가", routes: 1), place("합성 나", routes: 3), place("합성 다", routes: 1), place("합성 라", routes: 3)]
        XCTAssertEqual(CatalogBoardingContent.listed(places).map(\.name), ["합성 나", "합성 라", "합성 가", "합성 다"])
    }

    func testPastTheLimitTheListIsStillThereNotAPromptToTypeAgain() {
        let places = (0..<20).map { place("합성 \($0)", routes: $0 % 4) }
        XCTAssertEqual(CatalogBoardingContent.listed(places).count, 20, "nothing is dropped; the screen shows 12 then 모두 보기")
        XCTAssertEqual(CatalogBoardingContent.listAllLimit, 12)
    }

    func testThePlaceSearchTakesOverFromTwoLetters() {
        XCTAssertFalse(CatalogDestinationSearchContent.placeLookupRuns("제"))
        XCTAssertTrue(CatalogDestinationSearchContent.placeLookupRuns("제주"))
    }

    func testPlaceCandidatesUseOnlyOfficialDestinationStopsAndBoundedFallback() throws {
        // SYNTHETIC: one origin, one eligible nearby destination, one farther destination.
        let index = DestinationSearchIndex(catalog: JejuTransitCatalog(
            catalogVersion: "synthetic-v6",
            generatedAt: "2026-12-15T00:00:00Z",
            stops: [
                .init(id: "SYN-0", name: "합성 기점", lat: 33.5, lng: 126.5),
                .init(id: "SYN-1", name: "합성 내릴 곳", lat: 33.501, lng: 126.5),
                .init(id: "SYN-2", name: "합성 먼 곳", lat: 33.512, lng: 126.5),
            ],
            routes: [.init(routeId: "SYN-A", routeNo: "999", start: "합성 기점", end: "합성 먼 곳", stops: [0, 1, 2])]
        ))
        let near = PlaceStopCandidates.make(for: PlaceCandidate(name: "합성", address: "주소 A", latitude: 33.5, longitude: 126.5), index: index)
        XCTAssertEqual(near.nearby.map(\.place.name), ["합성 내릴 곳"])
        XCTAssertFalse(near.usesFarRadius)

        let far = PlaceStopCandidates.make(for: PlaceCandidate(name: "합성", address: "주소 B", latitude: 33.491, longitude: 126.5), index: index)
        XCTAssertEqual(far.nearby.map(\.place.name), ["합성 내릴 곳"])
        XCTAssertTrue(far.usesFarRadius)
        XCTAssertGreaterThan(try XCTUnwrap(far.nearby.first).distanceMeters, 800)

        let away = PlaceStopCandidates.make(for: PlaceCandidate(name: "합성", address: nil, latitude: 33.8, longitude: 126.5), index: index)
        XCTAssertTrue(away.nearby.isEmpty)
        XCTAssertFalse(away.usesFarRadius)
        let outside = PlaceStopCandidates.make(for: PlaceCandidate(name: "합성", address: nil, latitude: 37.5, longitude: 127), index: index)
        XCTAssertTrue(outside.nearby.isEmpty)
        XCTAssertFalse(outside.usesFarRadius)
    }

    func testSameNamedPlaceResultsKeepTheirAddressesDistinct() {
        let a = PlaceCandidate(name: "합성", address: "주소 A", latitude: 33.5, longitude: 126.5)
        let b = PlaceCandidate(name: "합성", address: "주소 B", latitude: 33.5, longitude: 126.5)
        XCTAssertNotEqual(a.id, b.id)
    }

    func testBothManualAndNearbyRouteStopsKeepProviderSequenceAndExcludeUnreachableStops() {
        // The same pole repeats on a loop. Its occurrences must not collapse by stop ID/name.
        let pole = Stop(id: StopID(rawValue: "SYN-POLE"), name: "합성 정류장",
                        coordinate: Coordinate(latitude: 33.5, longitude: 126.5))
        let a = RouteStop(stop: pole, sequence: 1)
        let b = RouteStop(stop: pole, sequence: 4)
        let end = RouteStop(stop: pole, sequence: 7)
        let all = [a, b, end]
        XCTAssertEqual(SetupStopSelection.eligible(all, boarding: nil, fixedDestination: end), [a, b])
        XCTAssertEqual(SetupStopSelection.eligible(all, boarding: b, fixedDestination: nil), [end])
        XCTAssertEqual(SetupStopSelection.eligible(all, boarding: nil, fixedDestination: nil), [a, b])
        let eligible = SetupStopSelection.eligible(all, boarding: nil, fixedDestination: end)
        XCTAssertEqual(SetupStopSelection.nearby(eligible, coordinate: pole.coordinate, surveyed: true).map(\.stop.sequence), [1, 4])
        XCTAssertTrue(SetupStopSelection.nearby(eligible, coordinate: pole.coordinate, surveyed: false).isEmpty)
        XCTAssertTrue(SetupStopSelection.nearby(eligible, coordinate: Coordinate(latitude: 33.9, longitude: 126.5), surveyed: true).isEmpty)
        XCTAssertTrue(SetupStopSelection.nearby(eligible, coordinate: Coordinate(latitude: 37.5, longitude: 127), surveyed: true).isEmpty)
    }

}

@MainActor
final class TripSpeechTests: XCTestCase {
    func testBoardingRouteCountNeverImpliesLiveBuses() {
        XCTAssertEqual(RideText.routeCount(1, language: "en"), "1 route")
        XCTAssertEqual(RideText.routeCount(3, language: "en"), "3 routes")
        XCTAssertEqual(RideText.routeCount(1, language: "ko"), "1개 노선")
        XCTAssertEqual(RideText.routeCount(3, language: "ja"), "3路線")
        XCTAssertEqual(RideText.routeCount(3, language: "zh-Hans"), "3条线路")
    }

    func testPositionPrecedesStopsAndStalePositionIsNeverAnnouncedAsCurrent() throws {
        func sentence(stale: Bool, meters: Int? = 1350, stops: Int = 3) -> String {
            CatalogTripsContent.sentence(
                route: "SYN-365", direction: "East", boarding: "Origin", destination: "Museum",
                detail: "via Hall", position: .approaching(TripApproach(stopsAway: stops, metersAway: meters)),
                stale: stale, estimate: "ETA", nearest: true, shortest: nil
            )
        }
        let fresh = sentence(stale: false)
        let position = String(format: RideText.string("a11y.compact.waiting"), 3)
        let distance = String(format: RideText.string("distance.about"), RideText.distance(1350))
        XCTAssertFalse(sentence(stale: false, meters: nil).contains(distance))
        XCTAssertFalse(sentence(stale: false, stops: 0).contains(distance))
        var tail = fresh[...]
        for part in ["SYN-365", "East", position, distance, "ETA", "Origin", "Museum", "via Hall"] {
            tail = tail[try XCTUnwrap(tail.range(of: part)).upperBound...]
        }
        let old = sentence(stale: true)
        XCTAssertFalse(old.contains(position))
        XCTAssertFalse(old.contains(distance))
        XCTAssertFalse(old.contains(RideText.string("boardFirst.trips.soonest")))
        XCTAssertTrue(old.contains(RideText.string("boardFirst.arrival.unavailable")))
    }
}
