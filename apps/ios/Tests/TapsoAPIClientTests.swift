import CoreLocation
import Foundation
import TapsoTransit
import XCTest
@testable import Tapso

/// The app's one network client and the live ride flow it drives, against a
/// stubbed transport. Payloads are SYNTHETIC and shaped like the server's own
/// (`fixtures/journey/session-views-v1.json`, generated from the coordinator).
/// No request leaves the test process.
@MainActor
final class TapsoAPIClientTests: XCTestCase {
    // Every test starts with `StubURLProtocol.respond` or `.fail`, which also clears what earlier tests recorded.

    override func setUp() async throws {
        StubURLProtocol.beginTest()
    }

    // MARK: Client

    func testRoutesAsksTheTapsoAPIForEveryVariantOfANumber() async throws {
        StubURLProtocol.respond { _ in (200, Payload.routes) }
        let routes = try await makeClient().routes(number: "202")
        XCTAssertEqual(routes.map(\.routeId), ["SYN-202-W", "SYN-202-E"])
        let request = try XCTUnwrap(StubURLProtocol.recorded.first)
        XCTAssertEqual(request.url?.host, "tapso-api.vercel.app")
        XCTAssertEqual(request.url?.path, "/v1/routes")
        let query = URLComponents(url: try XCTUnwrap(request.url), resolvingAgainstBaseURL: false)?.queryItems ?? []
        XCTAssertEqual(query.first { $0.name == "cityCode" }?.value, "39")
        XCTAssertEqual(query.first { $0.name == "routeNo" }?.value, "202")
    }

    /// The saved-stop nudge (`AUTO_START.md`, M3) reads the route's buses and
    /// sends the route and city only: never a position.
    func testVehicleStopSequencesSendsTheRouteAndNothingAboutTheRider() async throws {
        StubURLProtocol.respond { _ in
            (200, Data(#"{"items":[{"vehicleId":"SYN-1","stopSequence":7},{"vehicleId":"SYN-2"}],"meta":{}}"#.utf8))
        }
        let sequences = try await makeClient().vehicleStopSequences(routeID: "SYN-202-W", cityCode: "39")
        XCTAssertEqual(sequences, [7, nil])
        let request = try XCTUnwrap(StubURLProtocol.recorded.first)
        XCTAssertEqual(request.httpMethod, "GET")
        XCTAssertEqual(request.url?.path, "/v1/vehicles")
        let query = URLComponents(url: try XCTUnwrap(request.url), resolvingAgainstBaseURL: false)?.queryItems ?? []
        XCTAssertEqual(Set(query.map(\.name)), ["routeId", "cityCode"])
        XCTAssertNil(request.httpBody)
    }

    func testCreatingASessionDeclaresAWaitingRiderAndNoVehicle() async throws {
        StubURLProtocol.respond { _ in (201, Payload.session(state: "confirmation_required")) }
        let snapshot = try await makeClient().createSession(routeID: "SYN-202-W", cityCode: "39", boardingSequence: 4, destinationSequence: 10)
        XCTAssertEqual(snapshot.sessionState, .confirmationRequired)
        let request = try XCTUnwrap(StubURLProtocol.recorded.first)
        XCTAssertEqual(request.httpMethod, "POST")
        XCTAssertEqual(request.url?.path, "/v1/sessions")
        let body = try XCTUnwrap(StubURLProtocol.bodies.first)
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: body) as? [String: Any])
        XCTAssertEqual(json["riderState"] as? String, "waiting_at_stop")
        XCTAssertEqual(json["boardingStopSequence"] as? Int, 4)
        XCTAssertEqual(json["destinationStopSequence"] as? Int, 10)
        XCTAssertNil(json["vehicleId"], "a session never starts with a chosen bus")
        XCTAssertEqual(json["language"] as? String, JourneyLanguage.current.rawValue, "the journey language travels with the session")
        XCTAssertEqual(Set(json.keys), ["routeId", "cityCode", "boardingStopSequence", "destinationStopSequence", "riderState", "language"], "nothing else about the rider is sent")
    }

    func testProtectedSessionSendsBearerOnlyInTheHeader() async throws {
        struct SyntheticCredentials: RiderCredentialStore {
            func save(_ token: String, id: String, origin: String) throws {}
            func load(id: String, origin: String) throws -> String { String(repeating: "a", count: 64) }
            func remove(id: String, origin: String) {}
        }
        let client = TapsoAPIClient(session: URLSession(configuration: StubURLProtocol.configuration()),
                                    credentials: SyntheticCredentials())
        StubURLProtocol.respond { _ in (204, Data()) }
        try await client.endSession(id: "r2_synthetic")
        let request = try XCTUnwrap(StubURLProtocol.recorded.first)
        XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer " + String(repeating: "a", count: 64))
        XCTAssertEqual(request.url?.path, "/v1/sessions/r2_synthetic")
        XCTAssertNil(request.url?.query)
    }

    func testEveryServerFailureKeepsItsMeaning() async {
        let cases: [(Int, String, TransitAPIFailure)] = [
            (503, #"{"error":"SESSIONS_UNAVAILABLE","message":"x"}"#, .sessionsUnavailable),
            (504, #"{"error":"PROVIDER_TIMEOUT","message":"x"}"#, .providerTimeout),
            (502, #"{"error":"PROVIDER_UNAVAILABLE","message":"x"}"#, .providerUnavailable),
            (503, #"{"error":"PROVIDER_RATE_LIMITED","message":"x"}"#, .providerUnavailable),
            (502, #"{"error":"PROVIDER_RESPONSE_INVALID","message":"x"}"#, .providerInvalid),
            (500, #"{"error":"INTERNAL_ERROR","message":"internal error"}"#, .server),
            (410, #"{"error":"SESSION_EXPIRED","message":"x"}"#, .sessionExpired),
            (200, "not json", .unexpectedResponse),
        ]
        for (status, body, expected) in cases {
            StubURLProtocol.respond { _ in (status, Data(body.utf8)) }
            do {
                _ = try await makeClient().session(id: "syn-session")
                XCTFail("\(status) \(body) did not throw")
            } catch {
                XCTAssertEqual(error as? TransitAPIFailure, expected, "\(status) \(body)")
            }
        }
    }

    func testNoConnectionIsOfflineNotAServerFault() async {
        StubURLProtocol.fail(with: URLError(.notConnectedToInternet))
        do {
            _ = try await makeClient().routes(number: "202")
            XCTFail("expected a failure")
        } catch {
            XCTAssertEqual(error as? TransitAPIFailure, .offline)
        }
    }

    func testEndingASessionIsADelete() async throws {
        StubURLProtocol.respond { _ in (204, Data()) }
        try await makeClient().endSession(id: "syn-session")
        XCTAssertEqual(StubURLProtocol.recorded.first?.httpMethod, "DELETE")
        XCTAssertEqual(StubURLProtocol.recorded.first?.url?.path, "/v1/sessions/syn-session")
    }

    // MARK: Live Activity push

    func testPushIsOnOnlyWhenTheServerSaysSo() async {
        StubURLProtocol.respond { _ in (200, Data(#"{"ok":true,"liveActivityPush":{"enabled":true,"environment":"development"}}"#.utf8)) }
        let enabled = await makeClient().liveActivityPushEnabled()
        XCTAssertTrue(enabled)
        XCTAssertEqual(StubURLProtocol.recorded.first?.url?.path, "/health")

        StubURLProtocol.respond { _ in (200, Data(#"{"ok":true,"liveActivityPush":{"enabled":false,"missing":["APNS_KEY_ID"]}}"#.utf8)) }
        let disabled = await makeClient().liveActivityPushEnabled()
        XCTAssertFalse(disabled)

        // A server from before push existed, a failure, and no network all read as off.
        StubURLProtocol.respond { _ in (200, Data(#"{"ok":true}"#.utf8)) }
        let older = await makeClient().liveActivityPushEnabled()
        XCTAssertFalse(older)
        StubURLProtocol.respond { _ in (500, Data(#"{"error":"INTERNAL_ERROR","message":"internal error"}"#.utf8)) }
        let failed = await makeClient().liveActivityPushEnabled()
        XCTAssertFalse(failed)
        StubURLProtocol.fail(with: URLError(.notConnectedToInternet))
        let offline = await makeClient().liveActivityPushEnabled()
        XCTAssertFalse(offline)
    }

    /// The hybrid engine's rollout switch: on only when the server says so; silence, failure and no network read as off.
    func testHybridTrackingIsOnOnlyWhenTheServerSaysSo() async {
        StubURLProtocol.respond { _ in (200, Data(#"{"ok":true,"hybridTracking":{"enabled":true}}"#.utf8)) }
        let enabled = await makeClient().hybridTrackingEnabled()
        XCTAssertTrue(enabled)
        XCTAssertEqual(StubURLProtocol.recorded.first?.url?.path, "/health")
        StubURLProtocol.respond { _ in (200, Data(#"{"ok":true,"hybridTracking":{"enabled":false}}"#.utf8)) }
        let disabled = await makeClient().hybridTrackingEnabled()
        XCTAssertFalse(disabled)
        StubURLProtocol.respond { _ in (200, Data(#"{"ok":true}"#.utf8)) }
        let older = await makeClient().hybridTrackingEnabled()
        XCTAssertFalse(older, "a server from before the switch reads as off")
        StubURLProtocol.respond { _ in (500, Data(#"{"error":"INTERNAL_ERROR","message":"internal error"}"#.utf8)) }
        let failed = await makeClient().hybridTrackingEnabled()
        XCTAssertFalse(failed)
        StubURLProtocol.fail(with: URLError(.notConnectedToInternet))
        let offline = await makeClient().hybridTrackingEnabled()
        XCTAssertFalse(offline)
    }

    func testAPushTokenIsRegisteredOnTheRidesSessionAsHex() async throws {
        // SYNTHETIC: invented token bytes.
        StubURLProtocol.respond { _ in (200, Data(#"{"sessionId":"syn-session","liveActivityPush":{"registered":true,"fingerprint":"0123456789ab","registeredAt":"2026-10-01T09:00:00.000Z"}}"#.utf8)) }
        try await makeClient().registerLiveActivityToken(sessionID: "syn-session", token: Data([0x0a, 0x1b, 0xff, 0x00] + Array(repeating: 0x2c, count: 28)))
        let request = try XCTUnwrap(StubURLProtocol.recorded.first)
        XCTAssertEqual(request.httpMethod, "PUT")
        XCTAssertEqual(request.url?.path, "/v1/sessions/syn-session/live-activity")
        let body = try XCTUnwrap(StubURLProtocol.bodies.first)
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: body) as? [String: String])
        XCTAssertEqual(json, ["pushToken": "0a1bff00" + String(repeating: "2c", count: 28)])

        StubURLProtocol.respond { _ in (503, Data(#"{"error":"LIVE_ACTIVITY_PUSH_UNAVAILABLE","message":"x"}"#.utf8)) }
        do {
            try await makeClient().registerLiveActivityToken(sessionID: "syn-session", token: Data([0x01]))
            XCTFail("a refused registration did not throw")
        } catch {
            XCTAssertNotNil(error as? TransitAPIFailure)
        }
    }

    // MARK: Live ride flow

    /// Route number → variant → stops → server session → the rider's confirmation → ride → end.
    func testALiveRideIsConfirmedByTheRiderTrackedByTheServerAndEnded() async throws {
        StubURLProtocol.respond { request in
            switch (request.httpMethod ?? "GET", request.url?.path ?? "") {
            case ("GET", "/v1/routes"): (200, Payload.routes)
            case ("GET", "/v1/stops"): (200, Payload.stops)
            case ("POST", "/v1/sessions"): (201, Payload.session(state: "confirmation_required"))
            case ("POST", "/v1/sessions/syn-session/confirm"): (200, Payload.session(state: "tracking", selected: true))
            case ("GET", "/v1/sessions/syn-session"): (200, Payload.session(state: "tracking", selected: true))
            case ("DELETE", "/v1/sessions/syn-session"): (204, Data())
            default: (404, Data(#"{"error":"NOT_FOUND","message":"no such endpoint"}"#.utf8))
            }
        }
        let model = makeModel()
        model.openLiveSearch()
        await model.searchLiveRoutes(number: "202")
        guard case let .results(_, routes) = model.liveRouteSearch, let route = routes.first else {
            return XCTFail("no routes: \(model.liveRouteSearch)")
        }
        await model.chooseLiveRoute(route)
        guard case let .loaded(stops) = model.liveStops else { return XCTFail("no stops: \(model.liveStops)") }
        XCTAssertTrue(stops.coordinatesAreSurveyed)
        let boarding = try XCTUnwrap(stops.route.routeStop(sequence: 4))
        let destination = try XCTUnwrap(stops.route.routeStop(sequence: 10))
        model.chooseLiveStops(boarding: boarding, destination: destination, on: stops)
        XCTAssertEqual(model.path.last, .vehicleCheck)
        XCTAssertTrue(model.draft?.isLive ?? false)

        try await waitUntil { model.vehicleCheck.stage == .choose }
        XCTAssertEqual(model.vehicleCheck.proposals.map(\.maskedPlate), ["••0412"])
        XCTAssertNil(model.activeRide, "nothing is selected before the rider taps")

        await model.confirmVehicle(try XCTUnwrap(model.vehicleCheck.proposals.first))
        XCTAssertTrue(model.isLiveRide)
        XCTAssertEqual(model.guidance?.moment, .riding)
        XCTAssertEqual(model.remainingStops, 5)
        XCTAssertEqual(model.currentStopName, "합성 정류장 5")
        XCTAssertEqual(model.library.recents.first?.isLive, true)
        let confirm = try XCTUnwrap(StubURLProtocol.bodies.last)
        let confirmJSON = try XCTUnwrap(JSONSerialization.jsonObject(with: confirm) as? [String: Any])
        XCTAssertEqual(confirmJSON["vehicleId"] as? String, "SYN70가0412")

        let beforeRefresh = sessionReads()
        await model.recheckRidePosition()
        XCTAssertEqual(sessionReads() - beforeRefresh, 1, "a manual refresh reads once and returns when that read has ended")
        XCTAssertFalse(model.isRecheckingPosition)
        XCTAssertEqual(model.contentState()?.remainingStops, model.remainingStops)
        await model.cancelRide()
        XCTAssertFalse(model.hasActiveRide)
        try await waitUntil { StubURLProtocol.recorded.contains { $0.httpMethod == "DELETE" } }
    }

    // MARK: Live ride reliability (`LIVE_RIDE_RELIABILITY_HOME_V3.md`)

    /// Confirms a synthetic live ride; afterwards every `GET /v1/sessions/syn-session` is answered by `read`.
    private func startTrackedRide(read: @escaping @Sendable (Int) -> (Int, Data)) async throws -> TapsoAppModel {
        let reads = ReadCounter()
        StubURLProtocol.respond { request in
            switch (request.httpMethod ?? "GET", request.url?.path ?? "") {
            case ("GET", "/v1/routes"): (200, Payload.routes)
            case ("GET", "/v1/stops"): (200, Payload.stops)
            case ("POST", "/v1/sessions"): (201, Payload.session(state: "confirmation_required"))
            case ("POST", "/v1/sessions/syn-session/confirm"): (200, Payload.session(state: "tracking", selected: true))
            case ("GET", "/v1/sessions/syn-session"): read(reads.next())
            case ("DELETE", "/v1/sessions/syn-session"): (204, Data())
            default: (404, Data(#"{"error":"NOT_FOUND","message":"no such endpoint"}"#.utf8))
            }
        }
        let model = makeModel()
        let api = TransitAPIRoute(routeId: "SYN-202-W", routeNumber: "202", startStopName: "합성 정류장 1", endStopName: "합성 정류장 12")
        await model.chooseLiveRoute(api)
        guard case let .loaded(stops) = model.liveStops else { throw XCTSkip("no stops") }
        model.chooseLiveStops(boarding: try XCTUnwrap(stops.route.routeStop(sequence: 4)),
                              destination: try XCTUnwrap(stops.route.routeStop(sequence: 10)), on: stops)
        try await waitUntil { model.vehicleCheck.stage == .choose }
        await model.confirmVehicle(try XCTUnwrap(model.vehicleCheck.proposals.first))
        XCTAssertTrue(model.isLiveRide)
        return model
    }

    private func sessionReads() -> Int {
        StubURLProtocol.recorded.filter { $0.url?.path == "/v1/sessions/syn-session" && $0.httpMethod == "GET" }.count
    }

    func testTapsDuringAReadCollapseIntoOneQueuedRefresh() async throws {
        let model = try await startTrackedRide { _ in (200, Payload.session(state: "tracking", selected: true)) }
        let before = sessionReads()
        await withTaskGroup(of: Void.self) { group in
            for _ in 0..<6 { group.addTask { await model.recheckRidePosition() } }
        }
        let extra = sessionReads() - before
        XCTAssertGreaterThanOrEqual(extra, 1, "a tap is never dropped")
        XCTAssertLessThanOrEqual(extra, 2, "six taps: at most the read in flight plus one queued read")
        XCTAssertFalse(model.isRecheckingPosition)
        await model.cancelRide()
    }

    func testCancellingBackgroundRefreshReleasesTheWaiter() async throws {
        let model = try await startTrackedRide { _ in (200, Payload.session(state: "tracking", selected: true)) }
        await model.rideSceneChanged(isActive: false)
        let refresh = Task { await model.recheckRidePosition() }
        try await waitUntil { model.isRecheckingPosition }
        refresh.cancel()
        try await waitUntil { !model.isRecheckingPosition }
        await refresh.value
        await model.cancelRide()
    }

    func testUnrelatedSessionCannotAdvanceTheRide() async throws {
        let model = try await startTrackedRide { _ in
            let data = Payload.session(state: "tracking", selected: true, at: 10, phase: "arrived")
            return (200, Data(String(decoding: data, as: UTF8.self)
                .replacingOccurrences(of: "syn-session", with: "syn-other").utf8))
        }
        await model.recheckRidePosition()
        XCTAssertEqual(model.remainingStops, 5)
        XCTAssertEqual(model.liveFailure, .unexpectedResponse)
        await model.cancelRide()
    }

    func testReturningToTheAppReadsWithoutWaitingOutTheCadence() async throws {
        let model = try await startTrackedRide { _ in (200, Payload.session(state: "tracking", selected: true)) }
        await model.rideSceneChanged(isActive: false)
        let before = sessionReads()
        await model.rideSceneChanged(isActive: true)
        // The cadence is 15 s; the return reads after at most the 2 s minimum gap.
        try await waitUntil { self.sessionReads() > before }
        await model.cancelRide()
    }

    func testASessionStoreHiccupMidRideKeepsTrackingAndRecovers() async throws {
        let model = try await startTrackedRide { count in
            count < 2
                ? (503, Data(#"{"error":"SESSION_STORE_UNAVAILABLE","message":"x"}"#.utf8))
                : (200, Payload.session(state: "tracking", selected: true, at: 6))
        }
        await model.recheckRidePosition()
        XCTAssertEqual(model.liveFailure, .server, "said as a passing problem, never as 'start again'")
        XCTAssertFalse(model.liveRideEndedByServer, "one store hiccup does not end the ride")
        XCTAssertEqual(model.remainingStops, 5, "the last confirmed progress is kept")
        await model.recheckRidePosition()
        await model.recheckRidePosition()
        XCTAssertNil(model.liveFailure)
        XCTAssertEqual(model.remainingStops, 4, "and the ride recovers by itself")
        await model.cancelRide()
    }

    func testAnExpiredSessionStillEndsTheRide() async throws {
        let model = try await startTrackedRide { _ in (410, Data(#"{"error":"SESSION_EXPIRED","message":"x"}"#.utf8)) }
        await model.recheckRidePosition()
        XCTAssertTrue(model.liveRideEndedByServer)
        await model.cancelRide()
    }

    func testAnAnswerWithOlderEvidenceNeverRollsTheCountBack() async throws {
        let model = try await startTrackedRide { count in
            count == 0
                // Received by the server 1 s before it answered: 3 stops left.
                ? (200, Payload.session(state: "tracking", selected: true, at: 7, evidenceAt: "2026-10-01T06:00:09.000Z"))
                // A later answer carrying a row 40 s old: 5 stops left.
                : (200, Payload.session(state: "tracking", selected: true, at: 5, evidenceAt: "2026-10-01T05:59:30.000Z"))
        }
        await model.recheckRidePosition()
        XCTAssertEqual(model.remainingStops, 3)
        await model.recheckRidePosition()
        XCTAssertEqual(model.remainingStops, 3, "older evidence completing later does not move the ride back")
        await model.cancelRide()
    }

    func testSessionsSwitchedOffOnTheServerAreSaidPlainlyAndNothingIsInvented() async throws {
        StubURLProtocol.respond { request in
            request.httpMethod == "POST"
                ? (503, Data(#"{"error":"SESSIONS_UNAVAILABLE","message":"journey sessions are disabled"}"#.utf8))
                : (200, Payload.stops)
        }
        let model = makeModel()
        let api = TransitAPIRoute(routeId: "SYN-202-W", routeNumber: "202", startStopName: "합성 정류장 1", endStopName: "합성 정류장 12")
        await model.chooseLiveRoute(api)
        guard case let .loaded(stops) = model.liveStops else { return XCTFail("no stops") }
        model.chooseLiveStops(
            boarding: try XCTUnwrap(stops.route.routeStop(sequence: 4)),
            destination: try XCTUnwrap(stops.route.routeStop(sequence: 10)),
            on: stops
        )
        try await waitUntil { model.liveFailure != nil }
        XCTAssertEqual(model.liveFailure, .sessionsUnavailable)
        XCTAssertTrue(model.vehicleCheck.proposals.isEmpty, "no bus is proposed without a server session")
        XCTAssertNil(model.activeRide)
    }

    func testALiveRideFromASharedPlaceSuggestsItsNearestStopAndWalksThere() async throws {
        StubURLProtocol.respond { request in
            switch (request.httpMethod ?? "GET", request.url?.path ?? "") {
            case ("GET", "/v1/routes"): (200, Payload.routes)
            case ("GET", "/v1/stops"): (200, Payload.stops)
            case ("POST", "/v1/sessions"): (201, Payload.session(state: "confirmation_required"))
            case ("POST", "/v1/sessions/syn-session/confirm"): (200, Payload.session(state: "tracking", selected: true))
            case ("GET", "/v1/sessions/syn-session"): (200, Payload.session(state: "tracking", selected: true))
            case ("DELETE", "/v1/sessions/syn-session"): (204, Data())
            default: (404, Data(#"{"error":"NOT_FOUND","message":"no such endpoint"}"#.utf8))
            }
        }
        let model = makeModel()
        model.openMapImport()
        // Synthetic share text, a few metres from synthetic stop 10.
        model.importSharedText("[네이버 지도] 합성 카페\n33.4701, 126.3201")
        let place = try XCTUnwrap(model.sharedPlace)
        model.continueWithLiveRoute()
        XCTAssertEqual(model.path, [.mapImport, .liveRoutes])
        XCTAssertEqual(model.handoffPlace, place)
        XCTAssertEqual(StubURLProtocol.recorded.count, 0, "reading the shared place made no request")

        await model.searchLiveRoutes(number: "202")
        guard case let .results(_, routes) = model.liveRouteSearch, let route = routes.first else {
            return XCTFail("no routes: \(model.liveRouteSearch)")
        }
        await model.chooseLiveRoute(route)
        guard case let .loaded(stops) = model.liveStops else { return XCTFail("no stops: \(model.liveStops)") }
        let boarding = try XCTUnwrap(stops.route.routeStop(sequence: 4))
        // What the destination step shows: the stops after boarding nearest the place.
        let match = HandoffStopSuggester.match(
            for: place,
            among: stops.route.stops.filter { $0.sequence > boarding.sequence },
            coordinatesAreSurveyed: stops.coordinatesAreSurveyed
        )
        guard case let .nearby(suggestions) = match else { return XCTFail("expected nearby stops, got \(match)") }
        XCTAssertEqual(suggestions.map(\.routeStop.sequence), [10, 11, 9])
        XCTAssertEqual(suggestions.first?.straightLineMeters, 10)
        XCTAssertFalse(
            StubURLProtocol.recorded.contains { ($0.url?.absoluteString.removingPercentEncoding ?? "").contains("합성 카페") },
            "the shared place never reaches the server"
        )

        let destination = try XCTUnwrap(suggestions.first?.routeStop)
        model.chooseLiveStops(boarding: boarding, destination: destination, on: stops)
        XCTAssertEqual(model.draft?.finalPlace, place)
        try await waitUntil { model.vehicleCheck.stage == .choose }
        await model.confirmVehicle(try XCTUnwrap(model.vehicleCheck.proposals.first))
        XCTAssertEqual(model.activeRide?.draft.finalPlace, place)

        await model.finishRide()
        let outcome = try XCTUnwrap(model.outcome)
        let naver = try XCTUnwrap(URLComponents(string: try XCTUnwrap(model.mapRequest(for: .naverMap, outcome: outcome)).urlString))
        XCTAssertEqual(naver.host, "route")
        XCTAssertEqual(naver.path, "/walk")
        XCTAssertEqual(naver.queryItems?.first { $0.name == "dname" }?.value, "합성 카페")
        XCTAssertEqual(naver.queryItems?.first { $0.name == "dlat" }?.value, "33.470100")
        XCTAssertEqual(model.appleMapsTarget(for: outcome)?.coordinate, place.coordinate)
        for body in StubURLProtocol.bodies {
            XCTAssertFalse(String(decoding: body, as: UTF8.self).contains("합성 카페"), "the shared place stays on the device")
        }
        try await waitUntil { StubURLProtocol.recorded.contains { $0.httpMethod == "DELETE" } }
    }

    func testPastTheStopALiveRideNamesTheNextStopAndMeasuresTheWalkBack() async throws {
        StubURLProtocol.respond { request in
            switch (request.httpMethod ?? "GET", request.url?.path ?? "") {
            case ("GET", "/v1/stops"): (200, Payload.stops)
            case ("POST", "/v1/sessions"): (201, Payload.session(state: "confirmation_required"))
            case ("POST", "/v1/sessions/syn-session/confirm"), ("GET", "/v1/sessions/syn-session"):
                (200, Payload.session(state: "passed_destination", selected: true, at: 11, phase: "passed_destination"))
            case ("DELETE", "/v1/sessions/syn-session"): (204, Data())
            default: (404, Data(#"{"error":"NOT_FOUND","message":"no such endpoint"}"#.utf8))
            }
        }
        let model = makeModel()
        let api = TransitAPIRoute(routeId: "SYN-202-W", routeNumber: "202", startStopName: "합성 정류장 1", endStopName: "합성 정류장 12")
        await model.chooseLiveRoute(api)
        guard case let .loaded(stops) = model.liveStops else { return XCTFail("no stops: \(model.liveStops)") }
        model.chooseLiveStops(
            boarding: try XCTUnwrap(stops.route.routeStop(sequence: 4)),
            destination: try XCTUnwrap(stops.route.routeStop(sequence: 10)),
            on: stops
        )
        try await waitUntil { model.vehicleCheck.stage == .choose }
        await model.confirmVehicle(try XCTUnwrap(model.vehicleCheck.proposals.first))
        XCTAssertEqual(model.guidance?.moment, .passedDestination)

        let advice = try XCTUnwrap(model.passedStopAdvice)
        XCTAssertEqual(advice.exitStop?.sequence, 12, "the server placed the bus at 11; the next stop is 12")
        XCTAssertEqual(advice.straightLineMeters, 580, "surveyed stops 12 and 10, in a straight line")
        XCTAssertEqual(advice.plan.exitAt, "합성 정류장 12")
        XCTAssertEqual(advice.plan.options.map(\.action), [.walkBack, .openMapApp])
        XCTAssertEqual(model.contentState()?.nextStopName, "합성 정류장 12", "the Lock Screen and island name the exit")

        let naver = try XCTUnwrap(URLComponents(string: try XCTUnwrap(model.rescueMapRequest(for: .naverMap)).urlString))
        XCTAssertEqual(naver.host, "route")
        XCTAssertEqual(naver.path, "/walk")
        XCTAssertEqual(naver.queryItems?.first { $0.name == "dname" }?.value, "합성 정류장 10")
        XCTAssertNotNil(model.rescueMapRequest(for: .kakaoMap), "surveyed coordinates reach KakaoMap")

        await model.cancelRide()
        try await waitUntil { StubURLProtocol.recorded.contains { $0.httpMethod == "DELETE" } }
    }

    func testRouteInfoReadsOneVariantsPublishedServiceDay() async throws {
        StubURLProtocol.respond { _ in (200, Payload.routeInfo(routeID: "SYN-202-W", last: "22:30")) }
        let hours = try await makeClient().routeInfo(routeID: "SYN-202-W")
        XCTAssertEqual(hours.lastDeparture, "22:30")
        XCTAssertEqual(hours.firstDeparture, "06:00")
        XCTAssertEqual(hours.headwayMinutes.weekday, 30)
        let request = try XCTUnwrap(StubURLProtocol.recorded.first)
        XCTAssertEqual(request.url?.path, "/v1/route-info")
        let query = URLComponents(url: try XCTUnwrap(request.url), resolvingAgainstBaseURL: false)?.queryItems ?? []
        XCTAssertEqual(query.first { $0.name == "routeId" }?.value, "SYN-202-W")
        XCTAssertEqual(query.first { $0.name == "cityCode" }?.value, "39")
    }

    func testAfterALiveRideTheWayBackShowsTodaysLastBusOfEachVariant() async throws {
        StubURLProtocol.respond { request in
            let routeID = URLComponents(url: request.url!, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == "routeId" }?.value ?? ""
            switch (request.url?.path ?? "", routeID) {
            case ("/v1/routes", _): return (200, Payload.routes)
            case ("/v1/route-info", "SYN-202-W"): return (200, Payload.routeInfo(routeID: "SYN-202-W", last: "22:30"))
            default: return (404, Data(#"{"error":"NOT_FOUND","message":"the provider has no route with that routeId"}"#.utf8))
            }
        }
        let model = makeModel()
        let outcome = RideOutcome(
            moment: .arrived,
            routeNumber: "202",
            destination: Stop(id: "SYN-STOP-10", name: "합성 정류장 10", coordinate: Coordinate(latitude: 33.47, longitude: 126.32)),
            cityCode: "39",
            routeID: "SYN-202-W"
        )
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = LastBus.timeZone
        let evening = calendar.date(from: DateComponents(year: 2026, month: 10, day: 1, hour: 21, minute: 30))!

        await model.loadReturnService(for: outcome, now: evening)
        guard case let .loaded(rows) = model.returnService else { return XCTFail("not loaded: \(model.returnService)") }
        XCTAssertEqual(rows.map(\.route.routeId), ["SYN-202-W", "SYN-202-E"])
        XCTAssertEqual(rows.map(\.ridden), [true, false])
        XCTAssertEqual(rows[0].advice.level, .leaveBy)
        XCTAssertEqual(rows[0].advice.beAtStopBy, "22:20")
        XCTAssertEqual(rows[1].advice.level, .unknown, "no published service day is unknown, never safe")

        // The countdown on the Lock Screen is fixed when it starts: the same instant as the card's "22:20".
        let reminder = try XCTUnwrap(TapsoAppModel.returnReminder(for: rows[0], now: evening))
        XCTAssertEqual(reminder.attributes.routeNumber, "202")
        XCTAssertEqual(reminder.attributes.routeID, "SYN-202-W")
        XCTAssertEqual(reminder.attributes.beAtStopByText, "22:20")
        XCTAssertEqual(reminder.attributes.lastDeparture, "22:30")
        XCTAssertEqual(reminder.state.startedAt, evening)
        XCTAssertEqual(reminder.state.beAtStopBy, calendar.date(from: DateComponents(year: 2026, month: 10, day: 1, hour: 22, minute: 20)))
        XCTAssertNil(TapsoAppModel.returnReminder(for: rows[1], now: evening), "an unknown last bus is never counted down")
        XCTAssertEqual(model.pinAvailability(for: rows[0], now: evening), .available)
        XCTAssertEqual(model.pinAvailability(for: rows[1], now: evening), .notOffered)
        let morning = calendar.date(from: DateComponents(year: 2026, month: 10, day: 1, hour: 9, minute: 0))!
        XCTAssertEqual(model.pinAvailability(for: rows[0], now: morning), .tooEarly, "a Live Activity lasts at most eight hours")
        let threeMinutesOut = calendar.date(from: DateComponents(year: 2026, month: 10, day: 1, hour: 22, minute: 17))!
        XCTAssertNil(TapsoAppModel.returnReminder(for: rows[0], now: threeMinutesOut), "minutes out, the card's own words are enough")

        let demo = RideOutcome(moment: .arrived, routeNumber: "365", destination: outcome.destination)
        model.dismissOutcome()
        StubURLProtocol.respond { _ in (500, Data()) }
        await model.loadReturnService(for: demo)
        XCTAssertEqual(model.returnService, .idle, "the synthetic demo has no way back to read")
        XCTAssertTrue(StubURLProtocol.recorded.isEmpty)
    }

    // MARK: Catalog and timetables

    func testTheCatalogIsAskedForConditionallyAndANotModifiedAnswerKeepsTheCopy() async throws {
        StubURLProtocol.respond { request in
            request.value(forHTTPHeaderField: "If-None-Match") == "\"0123456789abcdef\"" ? (304, Data()) : (200, Payload.catalog)
        }
        let client = makeClient()
        guard case let .updated(data, _) = try await client.catalog(ifNoneMatch: nil) else { return XCTFail("expected the catalog") }
        XCTAssertEqual(try JejuTransitCatalog.decode(data).routes.map(\.routeId), ["SYN-202-W"])
        XCTAssertEqual(StubURLProtocol.recorded.first?.url?.path, "/v1/catalog")
        guard case .notModified = try await client.catalog(ifNoneMatch: "\"0123456789abcdef\"") else { return XCTFail("expected 304") }
    }

    func testATimetableIsReadForARouteNumber() async throws {
        StubURLProtocol.respond { _ in (200, Payload.timetable) }
        let view = try await makeClient().timetable(routeNumber: "202")
        XCTAssertEqual(view.status, "not_published")
        XCTAssertEqual(TimetableSummary.make(view).kind, .unavailable)
        let request = try XCTUnwrap(StubURLProtocol.recorded.first)
        XCTAssertEqual(request.url?.path, "/v1/timetables")
        XCTAssertEqual(URLComponents(url: try XCTUnwrap(request.url), resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == "routeNo" }?.value, "202")
    }

    /// Boarding-first (DECISIONS.md, 2026-10-06): destination on the catalog, then
    /// where the rider boards, then only the buses from there, soonest first; the
    /// chosen trip is fixed at both ends on the server's own list and goes straight
    /// to the vehicle check.
    func testCatalogAvoidsRouteNumberRequestsEvenForImports() async throws {
        StubURLProtocol.respond { request in
            if request.url?.path == "/v1/catalog" { return (200, Payload.catalog) }
            if request.url?.path == "/v1/stops" { return (200, Payload.stops) }
            return (503, Data())
        }
        let model = makeModel()
        await model.refreshCatalog()
        await model.searchLiveRoutes(number: "202")
        guard case let .results(_, results) = model.liveRouteSearch else { return XCTFail("missing cached route") }
        XCTAssertEqual(results.first?.routeId, "SYN-202-W")
        let importer = LiveRouteImportCatalog(api: makeClient())
        await importer.useCatalog(model.catalogIndex?.catalog)
        let variants = try await importer.variants(forRouteNumber: "202")
        XCTAssertEqual(variants.count, 1)
        XCTAssertEqual(StubURLProtocol.recorded.filter { $0.url?.path == "/v1/routes" }.count, 0)
        XCTAssertEqual(StubURLProtocol.recorded.filter { $0.url?.path == "/v1/stops" }.count, 1)
        await model.searchLiveRoutes(number: "404")
        XCTAssertEqual(StubURLProtocol.recorded.filter { $0.url?.path == "/v1/routes" }.count, 1)
    }

    func testBoardingFirstRunsOnTheCatalogAndFixesBothEndsOnTheServersList() async throws {
        StubURLProtocol.respond { request in
            switch request.url?.path {
            case "/v1/catalog": (200, Payload.catalog)
            case "/v1/stops": (200, Payload.stops)
            case "/v1/vehicles": (200, Data(#"{"items":[{"vehicleId":"SYN-1","stopSequence":2},{"vehicleId":"SYN-2","stopSequence":9}],"meta":{}}"#.utf8))
            default: (404, Data(#"{"error":"NOT_FOUND","message":"x"}"#.utf8))
            }
        }
        let model = makeModel()
        await model.refreshCatalog()
        let index = try XCTUnwrap(model.catalogIndex)
        let place = try XCTUnwrap(index.search("합성 정류장 10").first)
        XCTAssertEqual(place.name, "합성 정류장 10")
        XCTAssertFalse(index.places.contains { $0.name == "합성 정류장 1" }, "a variant's first stop is nowhere to get off")

        model.openSearch()
        model.chooseCatalogPlace(place)
        XCTAssertEqual(model.path, [.search, .catalogBoarding(placeName: place.name)])
        let boardingPlaces = model.boardingPlaces(towardPlaceNamed: place.name)
        XCTAssertEqual(boardingPlaces.count, 9, "stops 1–9 come before stop 10; stops 11–12 do not")
        let boarding = try XCTUnwrap(boardingPlaces.first { $0.name == "합성 정류장 4" })

        model.chooseBoardingPlace(boarding, destinationName: place.name)
        XCTAssertEqual(model.path.last, .catalogTrips(placeName: place.name, boardingName: "합성 정류장 4"))
        let trip = try XCTUnwrap(model.trips(fromBoardingNamed: "합성 정류장 4", toPlaceNamed: place.name).first)
        XCTAssertEqual(trip.stopCount, 6)
        try await waitUntil { model.tripArrivals[trip.id].map { $0 != .loading } ?? false }
        XCTAssertEqual(model.tripArrivals[trip.id]?.stops, 2, "the bus at 2 is two stops before 4; the one at 9 has passed")

        await model.chooseTrip(trip, placeName: place.name)
        try await waitUntil { model.path.last == .vehicleCheck }
        XCTAssertEqual(
            model.path,
            [.search, .catalogBoarding(placeName: place.name), .catalogTrips(placeName: place.name, boardingName: "합성 정류장 4"), .liveStops(routeID: "SYN-202-W"), .vehicleCheck]
        )
        XCTAssertEqual(model.draft?.boardingSequence, 4)
        XCTAssertEqual(model.draft?.destinationSequence, 10)
        guard case let .loaded(stops) = model.liveStops else { return XCTFail("the stop list did not load") }
        XCTAssertEqual(model.fixedDestination(on: stops)?.sequence, 10)
        XCTAssertNil(model.fixedBoarding(on: stops), "consumed once the vehicle check starts")
    }

    func testV6BothEntryPathsRankNearbyOnDeviceWithoutStartingARideOrSendingALocation() async throws {
        StubURLProtocol.respond { request in
            switch request.url?.path {
            case "/v1/catalog": (200, Payload.catalog)
            case "/v1/stops": (200, Payload.stops)
            default: (404, Data())
            }
        }
        let fake = FakeLocationManager()
        let clock = ManualClock()
        let sampler = RideLocationSampler(manager: fake, sleep: clock.sleep)
        defer { sampler.stop(); clock.fire() }
        let model = makeModel(locationSampler: sampler)
        await model.refreshCatalog()
        let place = try XCTUnwrap(model.catalogPlace(named: "합성 정류장 10"))
        model.openSearch()
        model.chooseCatalogPlace(place)
        let beforeCatalog = StubURLProtocol.recorded.count
        let catalogTask = Task { await model.findNearbyBoardingIfAllowed(towardPlaceNamed: place.name) }
        try await waitUntil { fake.startCount == 1 }
        let fix = CLLocation(coordinate: CLLocationCoordinate2D(latitude: 33.458, longitude: 126.308),
                             altitude: 0, horizontalAccuracy: 10, verticalAccuracy: 5, timestamp: Date())
        sampler.receive([fix])
        await catalogTask.value
        guard case let .found(boarding) = model.nearbyBoarding else { return XCTFail("No catalog candidates") }
        XCTAssertEqual(boarding.first?.name, "합성 정류장 4")
        XCTAssertEqual(StubURLProtocol.recorded.count, beforeCatalog)
        XCTAssertEqual(fake.permissionRequests, 0)
        XCTAssertNil(model.draft)
        XCTAssertNil(model.activeRide)

        model.openLiveSearch()
        let api = TransitAPIRoute(routeId: "SYN-202-W", routeNumber: "202", startStopName: "합성 정류장 1", endStopName: "합성 정류장 12")
        await model.chooseLiveRoute(api)
        guard case let .loaded(stops) = model.liveStops else { return XCTFail("No live stops") }
        let beforeRoute = StubURLProtocol.recorded.count
        let routeTask = Task { await model.findNearbyRouteBoardingIfAllowed(on: stops) }
        try await waitUntil { fake.startCount == 2 }
        sampler.receive([fix])
        await routeTask.value
        guard case let .found(found) = model.nearbyRouteBoarding else { return XCTFail("No route candidates") }
        XCTAssertEqual(found.first?.stop.sequence, 4)
        XCTAssertFalse(found.contains { $0.stop.sequence == 12 }, "the last stop cannot be boarded")
        XCTAssertEqual(StubURLProtocol.recorded.count, beforeRoute)
        XCTAssertNil(model.draft)
        XCTAssertNil(model.activeRide)
        model.cancelSetup()
        XCTAssertEqual(model.nearbyRouteBoarding, .idle)
        XCTAssertTrue(model.nearbyWalkMeters.isEmpty)
    }

    func testV6LeavingCatalogSetupWhilePermissionIsPendingCannotPolluteNewSetup() async throws {
        StubURLProtocol.respond { _ in (200, Payload.catalog) }
        let fake = FakeLocationManager()
        fake.authorizationStatus = .notDetermined
        let clock = ManualClock()
        let sampler = RideLocationSampler(manager: fake, sleep: clock.sleep)
        defer { sampler.stop(); clock.fire() }
        let model = makeModel(locationSampler: sampler)
        await model.refreshCatalog()
        let place = try XCTUnwrap(model.catalogPlace(named: "합성 정류장 10"))
        model.openSearch()
        model.chooseCatalogPlace(place)
        await model.findNearbyBoardingIfAllowed(towardPlaceNamed: place.name)
        XCTAssertEqual(fake.permissionRequests, 0)
        XCTAssertEqual(model.nearbyBoarding, .idle)
        let request = Task { await model.findNearbyBoarding(towardPlaceNamed: place.name) }
        try await waitUntil { fake.permissionRequests == 1 }
        model.openLiveSearch()
        fake.authorizationStatus = .authorizedWhenInUse
        sampler.authorizationChanged()
        await request.value
        XCTAssertEqual(model.path, [.liveRoutes])
        XCTAssertEqual(model.nearbyBoarding, .idle)
        XCTAssertEqual(model.nearbyRouteBoarding, .idle)
        XCTAssertTrue(model.nearbyWalkMeters.isEmpty)
        XCTAssertEqual(fake.startCount, 0)
    }

    func testV6ManualCatalogAndRoutePathsRemainAvailableWithReducedOrDeniedLocation() async throws {
        for (status, accuracy) in [
            (CLAuthorizationStatus.denied, CLAccuracyAuthorization.fullAccuracy),
            (.restricted, .fullAccuracy),
            (.authorizedWhenInUse, .reducedAccuracy),
        ] {
            StubURLProtocol.respond { request in
                switch request.url?.path {
                case "/v1/catalog": (200, Payload.catalog)
                case "/v1/stops": (200, Payload.stops)
                default: (404, Data())
                }
            }
            let fake = FakeLocationManager()
            fake.authorizationStatus = status
            fake.accuracyAuthorization = accuracy
            let model = makeModel(locationSampler: RideLocationSampler(manager: fake))
            await model.refreshCatalog()
            let destination = try XCTUnwrap(model.catalogPlace(named: "합성 정류장 10"))
            model.openSearch()
            model.chooseCatalogPlace(destination)
            await model.findNearbyBoardingIfAllowed(towardPlaceNamed: destination.name)
            XCTAssertEqual(model.nearbyBoarding, accuracy == .reducedAccuracy ? .approximateOnly : .manualOnly)
            let manual = try XCTUnwrap(model.boardingPlaces(towardPlaceNamed: destination.name).first)
            XCTAssertFalse(model.trips(fromBoardingNamed: manual.name, toPlaceNamed: destination.name).isEmpty)
            XCTAssertNil(model.draft)

            model.openLiveSearch()
            await model.chooseLiveRoute(TransitAPIRoute(routeId: "SYN-202-W", routeNumber: "202", startStopName: nil, endStopName: nil))
            guard case let .loaded(stops) = model.liveStops else { return XCTFail("No route stops") }
            await model.findNearbyRouteBoardingIfAllowed(on: stops)
            XCTAssertEqual(model.nearbyRouteBoarding, accuracy == .reducedAccuracy ? .approximateOnly : .manualOnly)
            XCTAssertFalse(SetupStopSelection.eligible(stops.route.stops, boarding: nil, fixedDestination: nil).isEmpty)
            XCTAssertEqual(fake.permissionRequests, 0)
            XCTAssertEqual(fake.startCount, 0)
            model.cancelSetup()
        }
    }

    // MARK: Helpers

    private func makeClient() -> TapsoAPIClient {
        TapsoAPIClient(session: URLSession(configuration: StubURLProtocol.configuration()))
    }

    private func makeModel(locationSampler: RideLocationSampler? = nil) -> TapsoAppModel {
        TapsoAppModel(
            store: JourneyStore(defaults: UserDefaults(suiteName: "tapso.tests.\(UUID().uuidString)")!),
            liveActivity: nil,
            api: makeClient(),
            catalogFile: TransitCatalogFile(directory: FileManager.default.temporaryDirectory.appendingPathComponent("tapso-tests-\(UUID().uuidString)")),
            locationSampler: locationSampler
        )
    }

    private func waitUntil(_ condition: () -> Bool, file: StaticString = #filePath, line: UInt = #line) async throws {
        for _ in 0..<100 {
            if condition() { return }
            try await Task.sleep(for: .milliseconds(50))
        }
        XCTFail("condition not met within 5 s", file: file, line: line)
    }
}

/// SYNTHETIC payloads in the server's shapes.
private enum Payload {
    static let routes = Data(#"""
    {"items":[
      {"routeId":"SYN-202-W","routeNumber":"202","startStopName":"합성 정류장 1","endStopName":"합성 정류장 12"},
      {"routeId":"SYN-202-E","routeNumber":"202","startStopName":"합성 정류장 12","endStopName":"합성 정류장 1"}
    ],"meta":{"provider":"synthetic","cityCode":"39","routeNo":"202","count":2,"variantsPreserved":true}}
    """#.utf8)

    static let stops: Data = {
        let items = (1...12).map { index in
            #"{"stopId":"SYN-STOP-\#(index)","name":"합성 정류장 \#(index)","sequence":\#(index),"latitude":\#(33.45 + Double(index) * 0.002),"longitude":\#(126.3 + Double(index) * 0.002)}"#
        }
        return Data(#"{"items":[\#(items.joined(separator: ","))],"meta":{"topology":{"kind":"linear"}}}"#.utf8)
    }()

    static let catalog: Data = {
        let stops = (1...12).map { index in
            #"{"id":"SYN-STOP-\#(index)","name":"합성 정류장 \#(index)","lat":\#(33.45 + Double(index) * 0.002),"lng":\#(126.3 + Double(index) * 0.002)}"#
        }
        let route = #"{"routeId":"SYN-202-W","routeNo":"202","start":"합성 정류장 1","end":"합성 정류장 12","topology":"linear","stops":[0,1,2,3,4,5,6,7,8,9,10,11]}"#
        return Data(#"{"schemaVersion":"tapso-jeju-catalog-v1","label":"OFFICIAL_DERIVED","catalogVersion":"0123456789abcdef","generatedAt":"2026-10-03T00:00:00.000Z","stops":[\#(stops.joined(separator: ","))],"routes":[\#(route)],"unavailable":[]}"#.utf8)
    }()

    static let timetable = Data(#"""
    {"item":{"routeNo":"202","status":"not_published","label":"OFFICIAL_DATED","asOf":"2026-10-03","freshness":"fresh","date":"2026-10-07","serviceDay":{"date":"2026-10-07","weekday":"wed","publicHoliday":null,"calendarCovered":true},"today":[],"services":[]},"meta":{"label":"OFFICIAL_DATED"}}
    """#.utf8)

    static func routeInfo(routeID: String, last: String) -> Data {
        Data(#"""
        {"item":{"routeId":"\#(routeID)","routeNumber":"202","startStopName":"합성 정류장 1","endStopName":"합성 정류장 12","firstDeparture":"06:00","lastDeparture":"\#(last)","headwayMinutes":{"weekday":30}},"meta":{"provider":"synthetic","timeReference":"starting_stop_departure"}}
        """#.utf8)
    }

    static func session(state: String, selected: Bool = false, at sequence: Int = 5, phase: String = "active", evidenceAt: String? = nil) -> Data {
        let stop = { (sequence: Int) in
            #"{"stopId":"SYN-STOP-\#(sequence)","name":"합성 정류장 \#(sequence)","sequence":\#(sequence)}"#
        }
        let candidates = selected ? "" : #","candidates":[{"vehicleId":"SYN70가0412","score":0,"evidence":[],"rejectedReasons":[],"stopOffset":-2,"zone":"approaching"}],"vehicleChoice":{"presentation":"rider_identifies","readiness":"READY_FOR_SHADOW","vehicles":[{"vehicleId":"SYN70가0412","stopsAway":2}]}"#
        let selection = selected ? #","selectedVehicleId":"SYN70가0412","selectionMode":"explicit""# : ""
        let evidence = evidenceAt.map { #","evidenceAt":"\#($0)","evidenceAtIs":"tapso_server_receipt""# } ?? ""
        let progress = selected
            ? #","progress":{"currentStopSequence":\#(sequence),"currentStopId":"SYN-STOP-\#(sequence)","remainingStops":\#(max(0, 10 - sequence)),"phase":"\#(phase)","source":"provider_stop_sequence","observedAt":"1970-01-01T00:00:00.000Z"\#(evidence)}"#
            : ""
        return Data(#"""
        {"id":"syn-session","routeId":"SYN-202-W","cityCode":"39","boardingStop":\#(stop(4)),"destinationStop":\#(stop(10)),"riderState":"waiting_at_stop","matchConfidence":"unknown","state":"\#(state)","explanation":"synthetic","matchingMode":"shadow"\#(selection)\#(progress)\#(candidates),"createdAt":"2026-10-01T06:00:00.000Z","updatedAt":"2026-10-01T06:00:10.000Z","expiresAt":"2026-10-01T10:00:00.000Z"}
        """#.utf8)
    }
}

extension TapsoAPIClient {
    /// A client whose every request `StubURLProtocol` answers in-process. The only place besides
    /// `TapsoAPIClient` that may name the networking types (`crossLanguageAuthority.test.ts`).
    static func stubbed() -> TapsoAPIClient {
        TapsoAPIClient(session: URLSession(configuration: StubURLProtocol.configuration()))
    }
}

/// Counts reads across URLSession's loading threads.
final class ReadCounter: @unchecked Sendable {
    private let lock = NSLock()
    private var count = 0

    /// The number of reads before this one.
    func next() -> Int {
        lock.withLock {
            defer { count += 1 }
            return count
        }
    }
}

/// Answers every request in-process; nothing reaches the network.
final class StubURLProtocol: URLProtocol {
    nonisolated(unsafe) private static var handler: (@Sendable (URLRequest) -> (Int, Data))?
    nonisolated(unsafe) private static var failure: URLError?
    nonisolated(unsafe) private(set) static var recorded: [URLRequest] = []
    nonisolated(unsafe) private(set) static var bodies: [Data] = []
    /// Which test a client belongs to. A ride model keeps polling on its own task, so a model
    /// left over from an earlier test can still send a read while a later test is running; that
    /// read must not be recorded as the later test's request.
    nonisolated(unsafe) private static var generation = 0
    private static let lock = NSLock()
    private static let generationHeader = "X-Tapso-Stub-Generation"

    /// Starts a test: every client made from here on belongs to it, and requests from clients
    /// made by earlier tests fail as cancelled without being recorded.
    static func beginTest() {
        lock.withLock {
            generation += 1
            handler = nil
            failure = nil
            recorded = []
            bodies = []
        }
    }

    /// A session whose requests this stub answers, tagged with the running test.
    static func configuration() -> URLSessionConfiguration {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [StubURLProtocol.self]
        configuration.httpAdditionalHeaders = [generationHeader: String(lock.withLock { generation })]
        return configuration
    }

    /// Answers every request with `handler`, forgetting what earlier tests recorded.
    /// The handler runs on URLSession's loading thread, never the main actor, so it is
    /// `@Sendable` and cannot inherit the calling test's main-actor isolation.
    static func respond(_ handler: @escaping @Sendable (URLRequest) -> (Int, Data)) {
        lock.withLock {
            self.handler = handler
            failure = nil
            recorded = []
            bodies = []
        }
    }

    /// Fails every request with `error`, forgetting what earlier tests recorded.
    static func fail(with error: URLError) {
        lock.withLock {
            handler = nil
            failure = error
            recorded = []
            bodies = []
        }
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        let body = Self.readBody(of: request)
        let tag = request.value(forHTTPHeaderField: Self.generationHeader).flatMap(Int.init)
        let (stale, handler, failure) = Self.lock.withLock { () -> (Bool, (@Sendable (URLRequest) -> (Int, Data))?, URLError?) in
            // An untagged request is treated as the running test's, as before tagging existed.
            if let tag, tag != Self.generation { return (true, nil, nil) }
            Self.recorded.append(request)
            if let body { Self.bodies.append(body) }
            return (false, Self.handler, Self.failure)
        }
        if stale {
            client?.urlProtocol(self, didFailWithError: URLError(.cancelled))
            return
        }
        if let failure {
            client?.urlProtocol(self, didFailWithError: failure)
            return
        }
        guard let handler, let url = request.url else {
            client?.urlProtocol(self, didFailWithError: URLError(.unknown))
            return
        }
        let (status, data) = handler(request)
        let response = HTTPURLResponse(url: url, statusCode: status, httpVersion: "HTTP/1.1", headerFields: ["Content-Type": "application/json"])!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: data)
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}

    /// URLSession hands a protocol the body as a stream, not as `httpBody`.
    private static func readBody(of request: URLRequest) -> Data? {
        if let body = request.httpBody { return body }
        guard let stream = request.httpBodyStream else { return nil }
        stream.open()
        defer { stream.close() }
        var data = Data()
        var buffer = [UInt8](repeating: 0, count: 4_096)
        while stream.hasBytesAvailable {
            let count = stream.read(&buffer, maxLength: buffer.count)
            guard count > 0 else { break }
            data.append(buffer, count: count)
        }
        return data
    }
}

// MARK: - TransferFlowTests
// Here, not in a file of its own: this is the one test file allowed to stub the network
// (`services/api/test/crossLanguageAuthority.test.ts`).

/// A journey with one change, end to end on the model. Every stop and route is SYNTHETIC:
/// 202 runs 합성 정류장 1…12, and 300 runs from 합성 정류장 6 to 합성 환승도착, so nothing
/// goes from 합성 정류장 2 to 합성 환승도착 without a change at 합성 정류장 6.
@MainActor
final class TransferFlowTests: XCTestCase {
    nonisolated private static let catalog: Data = {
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

    nonisolated private static let stops: Data = {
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

// MARK: - ArrivalEstimateFlowTests
// Here for the same reason as the transfer flow above: the one file allowed to stub the network.

/// The trip list reads the provider's arrival estimates for the boarding stop beside the
/// bus positions. Every stop, route and value is SYNTHETIC.
@MainActor
final class ArrivalEstimateFlowTests: XCTestCase {
    nonisolated private static let catalog: Data = {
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
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let received = formatter.string(from: Date())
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
        XCTAssertEqual(shown[trip.id]?.minutes, 3)
        XCTAssertEqual(shown[trip.id]?.stopsAway, 1)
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

extension TapsoAPIClientTests {
    func testPushRegistrationRetriesTransportOnlyAndStopsForEndedSessions() async {
        var delays: [Int] = []
        var attempts = 0
        let accepted = await TapsoAppModel.registerActivityToken(current: { true }, sleep: { delays.append($0) }) {
            attempts += 1
            if attempts < 3 { throw TransitAPIFailure.timedOut }
        }
        XCTAssertTrue(accepted)
        XCTAssertEqual(delays, [2, 8])
        XCTAssertEqual(attempts, 3)
        for failure in [TransitAPIFailure.sessionExpired, .rateLimited, .rejected] {
            let rejected = await TapsoAppModel.registerActivityToken(current: { true }, sleep: { _ in XCTFail() }) {
                throw failure
            }
            XCTAssertFalse(rejected)
        }
        var active = true
        let late = await TapsoAppModel.registerActivityToken(current: { active }) { active = false }
        XCTAssertFalse(late)
        active = true
        attempts = 0
        let ended = await TapsoAppModel.registerActivityToken(current: { active }, sleep: { _ in active = false }) {
            attempts += 1
            throw TransitAPIFailure.offline
        }
        XCTAssertFalse(ended)
        XCTAssertEqual(attempts, 1)
    }
}
