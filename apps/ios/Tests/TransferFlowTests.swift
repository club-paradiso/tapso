import XCTest
import TapsoTransit
@testable import Tapso

/// A journey with one change, end to end on the model. Every stop and route is SYNTHETIC:
/// 202 runs 합성 정류장 1…12, and 300 runs from 합성 정류장 6 to 합성 환승도착, so nothing
/// goes from 합성 정류장 2 to 합성 환승도착 without a change at 합성 정류장 6.
@MainActor
final class TransferFlowTests: XCTestCase {
    private static let catalog: Data = {
        var stops = (1...12).map { index in
            #"{"id":"SYN-STOP-\#(index)","name":"합성 정류장 \#(index)","lat":\#(33.45 + Double(index) * 0.002),"lng":\#(126.3 + Double(index) * 0.002)}"#
        }
        stops.append(#"{"id":"SYN-STOP-X","name":"합성 환승도착","lat":33.47,"lng":126.30}"#)
        let routes = [
            #"{"routeId":"SYN-202-W","routeNo":"202","start":"합성 정류장 1","end":"합성 정류장 12","topology":"linear","stops":[0,1,2,3,4,5,6,7,8,9,10,11]}"#,
            #"{"routeId":"SYN-300","routeNo":"300","start":"합성 정류장 6","end":"합성 환승도착","topology":"linear","stops":[5,12]}"#,
        ]
        return Data(#"{"schemaVersion":"tapso-jeju-catalog-v1","label":"OFFICIAL_DERIVED","catalogVersion":"0123456789abcdef","generatedAt":"2026-12-02T00:00:00.000Z","stops":[\#(stops.joined(separator: ","))],"routes":[\#(routes.joined(separator: ","))],"unavailable":[]}"#.utf8)
    }()

    private static let stops: Data = {
        let items = (1...12).map { index in
            #"{"stopId":"SYN-STOP-\#(index)","name":"합성 정류장 \#(index)","sequence":\#(index),"latitude":\#(33.45 + Double(index) * 0.002),"longitude":\#(126.3 + Double(index) * 0.002)}"#
        }
        return Data(#"{"items":[\#(items.joined(separator: ","))],"meta":{"topology":{"kind":"linear"}}}"#.utf8)
    }()

    override func setUp() {
        super.setUp()
        StubURLProtocol.respond { request in
            switch request.url?.path {
            case "/v1/catalog": (200, Self.catalog)
            case "/v1/stops": (200, Self.stops)
            case "/v1/vehicles": (200, Data(#"{"items":[],"meta":{}}"#.utf8))
            default: (404, Data(#"{"error":"NOT_FOUND","message":"x"}"#.utf8))
            }
        }
    }

    private func makeModel(defaults: UserDefaults = UserDefaults(suiteName: "tapso.tests.\(UUID().uuidString)")!) -> TapsoAppModel {
        TapsoAppModel(
            store: JourneyStore(defaults: defaults),
            liveActivity: nil,
            api: TapsoAPIClient(session: URLSession(configuration: StubURLProtocol.configuration())),
            catalogFile: TransitCatalogFile(directory: FileManager.default.temporaryDirectory.appendingPathComponent("tapso-tests-\(UUID().uuidString)"))
        )
    }

    private func waitUntil(_ condition: () -> Bool, file: StaticString = #filePath, line: UInt = #line) async throws {
        for _ in 0..<100 {
            if condition() { return }
            try await Task.sleep(for: .milliseconds(50))
        }
        XCTFail("condition not met", file: file, line: line)
    }

    func testAPlaceWithNoDirectBusIsOfferedWithOneChangeAndTheSecondRideWaitsForTheFirst() async throws {
        let defaults = UserDefaults(suiteName: "tapso.tests.\(UUID().uuidString)")!
        let model = makeModel(defaults: defaults)
        await model.refreshCatalog()
        let index = try XCTUnwrap(model.catalogIndex)
        let destination = try XCTUnwrap(index.search("합성 환승도착").first)

        model.openSearch()
        model.chooseCatalogPlace(destination)
        XCTAssertEqual(model.boardingPlaces(towardPlaceNamed: destination.name).map(\.name), ["합성 정류장 6"], "only 300's first stop has a direct bus")
        XCTAssertTrue(model.transferOrigins(towardPlaceNamed: destination.name, query: "").isEmpty, "nothing is offered before the rider types")
        let origins = model.transferOrigins(towardPlaceNamed: destination.name, query: "합성 정류장 2")
        let origin = try XCTUnwrap(origins.first { $0.name == "합성 정류장 2" })
        XCTAssertFalse(model.transferOrigins(towardPlaceNamed: destination.name, query: "합성 정류장 6").contains { $0.name == "합성 정류장 6" }, "a place with a direct bus is not a transfer origin")

        model.chooseTransferOrigin(origin, destinationName: destination.name)
        XCTAssertEqual(model.path.last, .catalogTransfers(placeName: destination.name, boardingName: "합성 정류장 2"))
        try await waitUntil { model.transferSearch != .searching }
        guard case let .found(found) = model.transferSearch else { return XCTFail("the search did not finish") }
        let trip = try XCTUnwrap(found.first)
        XCTAssertEqual(found.count, 1)
        XCTAssertEqual([trip.first.route.routeNo, trip.transferName, trip.second.route.routeNo], ["202", "합성 정류장 6", "300"])

        // The first ride is an ordinary ride to the transfer stop.
        await model.chooseTransfer(trip, placeName: destination.name)
        try await waitUntil { model.path.last == .vehicleCheck }
        XCTAssertEqual(model.draft?.boardingSequence, 2)
        XCTAssertEqual(model.draft?.destinationSequence, 6)
        let pending = try XCTUnwrap(model.pendingTransfer)
        XCTAssertEqual([pending.transferName, pending.destinationName, pending.secondRouteNumber], ["합성 정류장 6", "합성 환승도착", "300"])

        // The plan survives a relaunch on the first bus.
        XCTAssertEqual(makeModel(defaults: defaults).pendingTransfer, pending)

        // Off the first bus at the transfer stop, and nowhere else.
        XCTAssertNil(model.transferToContinue(afterArrivingAt: "합성 정류장 7"))
        XCTAssertNil(model.transferToContinue(afterArrivingAt: "합성 정류장 6", now: pending.createdAt.addingTimeInterval(PendingTransfer.lifetime + 1)), "yesterday's plan is not offered")
        let next = try XCTUnwrap(model.transferToContinue(afterArrivingAt: "합성 정류장 6"))
        model.continueTransfer(next)
        XCTAssertEqual(model.path, [.catalogTrips(placeName: "합성 환승도착", boardingName: "합성 정류장 6")], "the ordinary trip list, read live at the transfer stop")
        XCTAssertNil(model.pendingTransfer)
        XCTAssertNil(makeModel(defaults: defaults).pendingTransfer)
    }

    func testChoosingANewDestinationDropsAnUnfinishedTransfer() async throws {
        let model = makeModel()
        await model.refreshCatalog()
        let index = try XCTUnwrap(model.catalogIndex)
        let destination = try XCTUnwrap(index.search("합성 환승도착").first)
        let origin = try XCTUnwrap(model.transferOrigins(towardPlaceNamed: destination.name, query: "합성 정류장 2").first)
        model.chooseTransferOrigin(origin, destinationName: destination.name)
        try await waitUntil { model.transferSearch != .searching }
        guard case let .found(found) = model.transferSearch, let trip = found.first else { return XCTFail("no transfer found") }
        await model.chooseTransfer(trip, placeName: destination.name)
        XCTAssertNotNil(model.pendingTransfer)

        model.chooseCatalogPlace(try XCTUnwrap(index.search("합성 정류장 10").first))
        XCTAssertNil(model.pendingTransfer)
    }
}
