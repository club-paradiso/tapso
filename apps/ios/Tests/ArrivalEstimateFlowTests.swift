import XCTest
import TapsoTransit
@testable import Tapso

/// The trip list reads the provider's arrival estimates for the boarding stop beside the
/// bus positions. Every stop, route and value is SYNTHETIC.
@MainActor
final class ArrivalEstimateFlowTests: XCTestCase {
    private static let catalog: Data = {
        let stops = (1...6).map { index in
            #"{"id":"SYN-STOP-\#(index)","name":"합성 정류장 \#(index)","lat":\#(33.45 + Double(index) * 0.002),"lng":\#(126.3 + Double(index) * 0.002)}"#
        }
        let route = #"{"routeId":"SYN-202-W","routeNo":"202","start":"합성 정류장 1","end":"합성 정류장 6","topology":"linear","stops":[0,1,2,3,4,5]}"#
        return Data(#"{"schemaVersion":"tapso-jeju-catalog-v1","label":"OFFICIAL_DERIVED","catalogVersion":"0123456789abcdef","generatedAt":"2026-12-02T00:00:00.000Z","stops":[\#(stops.joined(separator: ","))],"routes":[\#(route)],"unavailable":[]}"#.utf8)
    }()

    private func makeModel() -> TapsoAppModel {
        TapsoAppModel(
            store: JourneyStore(defaults: UserDefaults(suiteName: "tapso.tests.\(UUID().uuidString)")!),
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

    private func open(_ model: TapsoAppModel) async throws -> TripOption {
        await model.refreshCatalog()
        let index = try XCTUnwrap(model.catalogIndex)
        let place = try XCTUnwrap(index.search("합성 정류장 5").first)
        model.openSearch()
        model.chooseCatalogPlace(place)
        let boarding = try XCTUnwrap(model.boardingPlaces(towardPlaceNamed: place.name).first { $0.name == "합성 정류장 2" })
        model.chooseBoardingPlace(boarding, destinationName: place.name)
        return try XCTUnwrap(model.trips(fromBoardingNamed: "합성 정류장 2", toPlaceNamed: place.name).first)
    }

    func testTheTripListReadsEstimatesForItsBoardingStopOnly() async throws {
        let received = ISO8601DateFormatter.tapsoEvidence.string(from: Date())
        StubURLProtocol.respond { request in
            switch request.url?.path {
            case "/v1/catalog": (200, Self.catalog)
            case "/v1/vehicles": (200, Data(#"{"items":[{"vehicleId":"SYN-1","stopSequence":1}],"meta":{}}"#.utf8))
            case "/v1/arrivals": (200, Data(#"{"items":[{"routeId":"SYN-202-W","routeNo":"202","stopsAway":1,"providerEstimateSeconds":185,"label":"PROVIDER_ESTIMATE"}],"meta":{"receivedAt":"\#(received)","computedAt":null,"vehicle":null}}"#.utf8))
            default: (404, Data(#"{"error":"NOT_FOUND","message":"x"}"#.utf8))
            }
        }
        let model = makeModel()
        let trip = try await open(model)
        try await waitUntil { !model.tripEstimateRows.isEmpty }

        let asked = StubURLProtocol.recorded.filter { $0.url?.path == "/v1/arrivals" }
        XCTAssertEqual(asked.count, 1, "one read per boarding pole")
        let query = URLComponents(url: try XCTUnwrap(asked.first?.url), resolvingAgainstBaseURL: false)?.queryItems ?? []
        XCTAssertEqual(query.first { $0.name == "stopId" }?.value, "SYN-STOP-2")
        XCTAssertEqual(Set(query.map(\.name)), ["stopId", "cityCode"], "the stop and the city, nothing about the rider")

        let shown = ArrivalEstimates.byTrip([trip], rows: model.tripEstimateRows, receivedAt: model.tripEstimatesReceivedAt, now: Date())
        XCTAssertEqual(shown[trip.id], TripArrivalEstimate(minutes: 3, stopsAway: 1))
    }

    func testWithoutEstimatesTheTripListStillShowsPositions() async throws {
        StubURLProtocol.respond { request in
            switch request.url?.path {
            case "/v1/catalog": (200, Self.catalog)
            case "/v1/vehicles": (200, Data(#"{"items":[{"vehicleId":"SYN-1","stopSequence":1}],"meta":{}}"#.utf8))
            // The server, or the provider behind it, has no estimates to give.
            default: (404, Data(#"{"error":"NOT_FOUND","message":"x"}"#.utf8))
            }
        }
        let model = makeModel()
        let trip = try await open(model)
        try await waitUntil { model.tripArrivals[trip.id].map { $0 != .loading } ?? false }
        XCTAssertEqual(model.tripArrivals[trip.id]?.stops, 1)
        XCTAssertTrue(model.tripEstimateRows.isEmpty)
        XCTAssertNil(model.tripEstimatesReceivedAt)
    }
}
