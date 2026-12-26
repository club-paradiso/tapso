import SwiftUI
import XCTest
import TapsoTransit
@testable import Tapso

/// A ride long enough that no state in this file is still waiting for its bus.
private let testRideLength = 30

/// Product V2: one ride model behind the app, Lock Screen and Dynamic Island.
@MainActor
final class RidePresentationTests: XCTestCase {
    // MARK: Localization

    func testEveryGuidanceAndCheckKeyIsTranslatedInKoreanAndEnglish() throws {
        let keys = RideGuidancePolicy.allCopyKeys
            + VehicleCheck.allCopyKeys
            + [RideMilestone.prepare, .nextStop, .arrived].flatMap { ["alert.\($0.rawValue).title", "alert.\($0.rawValue).body"] }
        for language in ["ko", "en"] {
            let path = try XCTUnwrap(Bundle.main.path(forResource: language, ofType: "lproj"), "\(language).lproj is bundled")
            let bundle = try XCTUnwrap(Bundle(path: path))
            for key in keys {
                let value = bundle.localizedString(forKey: key, value: "\u{0}", table: nil)
                XCTAssertNotEqual(value, "\u{0}", "\(language) is missing \(key)")
                XCTAssertFalse(value.isEmpty, "\(language) \(key) is empty")
            }
        }
    }

    func testCopyNeverShowsEngineeringLanguage() throws {
        let banned = ["READY_", "CA-", "BA-", "matcher", "directed-route", "confidence", "%)", "확신", "매칭"]
        for language in ["ko", "en", "zh-Hans", "ja"] {
            let path = try XCTUnwrap(Bundle.main.path(forResource: language, ofType: "lproj"))
            let bundle = try XCTUnwrap(Bundle(path: path))
            for key in RideGuidancePolicy.allCopyKeys + VehicleCheck.allCopyKeys {
                let value = bundle.localizedString(forKey: key, value: nil, table: nil)
                for word in banned {
                    XCTAssertFalse(value.localizedCaseInsensitiveContains(word), "\(language) \(key): \(value)")
                }
            }
        }
    }

    /// Boarding anchor + position V2 copy: no engineering terms, and the accessibility
    /// card never claims TAPSO books anything or knows the outcome (제주버스 is the source of truth).
    func testPositionV2CopyIsPlainAndClaimsNoReservationOutcome() throws {
        let keys = ["check.accessibility.title", "check.accessibility.body", "check.accessibility.context",
                    "check.accessibility.action", "check.accessibility.external", "check.accessibility.failed",
                    "boardFirst.nearby.approximate", "ride.location.approximate"]
        let banned = ["TAGO", "GPS", "nodeord", "confidence", "cache", "캐시", "BIS", "%)", "좌석", "seat",
                      "예약되었", "예약 완료", "예약됐", "reserved", "confirmed"]
        for language in ["ko", "en"] {
            let path = try XCTUnwrap(Bundle.main.path(forResource: language, ofType: "lproj"))
            let bundle = try XCTUnwrap(Bundle(path: path))
            for key in keys {
                let value = bundle.localizedString(forKey: key, value: "\u{0}", table: nil)
                XCTAssertNotEqual(value, "\u{0}", "\(language) is missing \(key)")
                for word in banned {
                    XCTAssertFalse(value.localizedCaseInsensitiveContains(word), "\(language) \(key): \(value)")
                }
            }
        }
    }

    func testNoAccessibilityHandoffWithoutAVerifiedStation() {
        // The shipped crosswalk holds only VERIFIED_EXACT rows; until the audit has classified
        // official evidence it is empty, and no pole may get a station id or a reservation link.
        let anchor = BoardingAnchor(tagoStopID: "JEB405000314", routeID: "JEB405999901", routeNumber: "999", sequence: 3,
                                    stopName: "용문사거리[동]", coordinate: Coordinate(latitude: 33.508658, longitude: 126.510227),
                                    provenance: .liveStopList, crosswalk: .shipped)
        if JejuStopCrosswalk.shipped.entries.isEmpty {
            XCTAssertNil(anchor.bisStation)
            XCTAssertNil(JejuAccessibilityBoardingHandoff(anchor: anchor))
        }
        XCTAssertTrue(JejuStopCrosswalk.shipped.entries.allSatisfy { $0.status == .verifiedExact })
    }

    // MARK: One root condition, one message

    /// A transient failure (a slow answer, a provider hiccup) ages the ride into its own calm
    /// banner; the failure notice is not stacked on top of it. Only a failure the ride cannot
    /// recover from, or one that left the guidance healthy, gets its own notice.
    func testATransientFailureIsNotSaidTwice() {
        XCTAssertFalse(RideView.showsFailureNotice(.timedOut, trust: .rechecking))
        XCTAssertFalse(RideView.showsFailureNotice(.providerTimeout, trust: .rechecking))
        XCTAssertFalse(RideView.showsFailureNotice(.server, trust: .unavailable))
        XCTAssertTrue(RideView.showsFailureNotice(.timedOut, trust: .live), "a timeout that did not age the ride is still worth one line")
        XCTAssertTrue(RideView.showsFailureNotice(.sessionExpired, trust: .rechecking), "the ride cannot recover: say so")
        XCTAssertTrue(RideView.showsFailureNotice(.sessionNotFound, trust: nil))
    }

    /// Every moment carries exactly one trust word, and healthy moments carry no warning.
    func testEveryMomentHasOneTrustWord() {
        for moment in RideMoment.allCases {
            let guidance = RideGuidancePolicy.guidance(for: signal(for: moment))
            switch guidance.trust {
            case .live, .estimated:
                XCTAssertFalse([.delayed, .checking, .vehicleLost, .offline].contains(moment), "\(moment)")
            case .rechecking:
                XCTAssertTrue([.delayed, .checking].contains(moment), "\(moment)")
                XCTAssertNil(guidance.milestone, "\(moment) never alerts")
            case .unavailable:
                XCTAssertTrue([.vehicleLost, .offline].contains(moment), "\(moment)")
                XCTAssertNil(guidance.milestone, "\(moment) never alerts")
            }
        }
        XCTAssertEqual(RideGuidancePolicy.guidance(for: RideSignal(phase: .active, remainingStops: 5, freshness: .fresh, isEstimated: true)).trust, .estimated)
    }

    /// The timeout copy describes the phone's wait, never a server fault it cannot see:
    /// the 3001 / 3913 ride showed "탑서 서버가 늦게 답하고 있어요" over HTTP 200 answers.
    func testTimeoutCopyBlamesNoServer() throws {
        for language in ["ko", "en"] {
            let path = try XCTUnwrap(Bundle.main.path(forResource: language, ofType: "lproj"))
            let bundle = try XCTUnwrap(Bundle(path: path))
            for key in ["live.error.timedOut.title", "live.error.timedOut.body"] {
                let value = bundle.localizedString(forKey: key, value: nil, table: nil)
                for word in ["서버", "server", "Server"] {
                    XCTAssertFalse(value.contains(word), "\(language) \(key): \(value)")
                }
            }
        }
    }

    private func signal(for moment: RideMoment) -> RideSignal {
        switch moment {
        case .riding: RideSignal(phase: .active, remainingStops: 5, freshness: .fresh)
        case .prepare: RideSignal(phase: .approachingDestination, remainingStops: 2, freshness: .fresh)
        case .nextStop: RideSignal(phase: .nextStopIsDestination, remainingStops: 1, freshness: .fresh)
        case .arrived: RideSignal(phase: .arrived, remainingStops: 0, freshness: .fresh)
        case .passedDestination: RideSignal(phase: .arrived, remainingStops: 0, freshness: .fresh, destinationPassed: true)
        case .delayed: RideSignal(phase: .active, remainingStops: 4, freshness: .aging)
        case .vehicleLost: RideSignal(phase: .vehicleTemporarilyLost, remainingStops: 4, freshness: .stale)
        case .offline: RideSignal(phase: .active, remainingStops: 4, freshness: .fresh, isOffline: true)
        case .checking: RideSignal(phase: .vehicleRecovery, remainingStops: -1, freshness: .unknown)
        case .ended: RideSignal(phase: .completed, remainingStops: 0, freshness: .fresh)
        }
    }

    // MARK: Dynamic Island Coexistence V3

    /// The compact island moves 돌이 only where there is a ride count to place it by.
    func testCompactIslandWalksDolOnlyWithARideCount() throws {
        func position(_ state: TapsoActivityAttributes.ContentState, total: Int = testRideLength) -> Double? {
            IslandCompactLeading.ridePosition(state.guidance(rideLength: total), remaining: state.remainingStops, total: total)
        }
        // Aboard: one position per count, never backwards as the count falls.
        for (remaining, expected) in [(18, 12.0 / 30), (12, 18.0 / 30), (8, 22.0 / 30), (3, 27.0 / 30)] {
            XCTAssertEqual(try XCTUnwrap(position(makeState(.active, remaining))), expected, accuracy: 1e-9)
        }
        XCTAssertEqual(position(makeState(.approachingDestination, 2)), 28.0 / 30)
        XCTAssertEqual(position(makeState(.nextStopIsDestination, 1)), 29.0 / 30)
        XCTAssertEqual(position(makeState(.arrived, 0)), 1, "arrival is at the destination")
        // The bus has not reached the boarding stop: 돌이 is not on the rider's road yet.
        XCTAssertNil(position(makeState(.active, 14), total: 10), "waiting keeps 돌이 beside the route number")
        // Nothing to place 돌이 by.
        XCTAssertNil(position(makeState(.active, 8, offline: true)))
        XCTAssertNil(position(makeState(.active, -1, freshness: .stale)))
        XCTAssertNil(position(makeState(.matchingVehicle, 8)))
    }

    func testTheIslandRoadKeepsDolInsideItsWidth() {
        XCTAssertEqual(DolIslandRide.offset(progress: 0, width: 48, dol: 18), 0)
        XCTAssertEqual(DolIslandRide.offset(progress: 1, width: 48, dol: 18), 48 - 18 - DolIslandRide.destination / 2)
        XCTAssertEqual(DolIslandRide.offset(progress: 7, width: 48, dol: 18), DolIslandRide.offset(progress: 1, width: 48, dol: 18), "clamped")
        XCTAssertEqual(DolIslandRide.offset(progress: -1, width: 48, dol: 18), 0, "clamped")
        // One stop of a 30-stop ride is a visible step: at least a pixel on a 3x screen.
        let step = DolIslandRide.offset(progress: 1.0 / 30, width: 48, dol: 18)
        XCTAssertGreaterThanOrEqual(step, 1.0 / 3)
    }

    /// Minimal says "bus ride + count" at every count the gate names, and 2 / 1 / arrival are
    /// three different objects (symbol and shape), never one colour change.
    func testMinimalIslandCarriesIdentityAndCountAndDistinctDecisions() {
        // Riding needs three or more stops; 2 and 1 are the prepare and next-stop decisions below.
        for count in [3, 8, 12, 18] {
            let riding = IslandMinimalStyle.style(for: makeState(.active, count).guidance(rideLength: testRideLength), remainingStops: count)
            XCTAssertEqual(riding.symbol, "bus.fill", "count \(count)")
            XCTAssertEqual(riding.count, String(count))
            XCTAssertEqual(riding.shape, .plain)
        }
        let prepare = IslandMinimalStyle.style(for: makeState(.approachingDestination, 2).guidance(rideLength: testRideLength), remainingStops: 2)
        let next = IslandMinimalStyle.style(for: makeState(.nextStopIsDestination, 1).guidance(rideLength: testRideLength), remainingStops: 1)
        let arrival = IslandMinimalStyle.style(for: makeState(.arrived, 0).guidance(rideLength: testRideLength), remainingStops: 0)
        XCTAssertEqual(prepare.shape, .ring); XCTAssertEqual(prepare.count, "2"); XCTAssertEqual(prepare.symbol, "figure.stand")
        XCTAssertEqual(next.shape, .filled); XCTAssertEqual(next.count, "1"); XCTAssertEqual(next.symbol, "bell.fill")
        XCTAssertEqual(arrival.shape, .filled); XCTAssertNil(arrival.count, "arrival shows no number"); XCTAssertEqual(arrival.symbol, "figure.walk")
        XCTAssertEqual(Set([prepare.symbol, next.symbol, arrival.symbol]).count, 3, "three decisions, three symbols")
        XCTAssertNotEqual(prepare.shape, next.shape)

        let estimated = IslandMinimalStyle.style(for: makeState(.active, 8, estimated: true).guidance(rideLength: testRideLength), remainingStops: 8)
        XCTAssertEqual(estimated.count, "~8", "an estimate is marked, not disguised")
        let rechecking = IslandMinimalStyle.style(for: makeState(.active, 8, freshness: .aging).guidance(rideLength: testRideLength), remainingStops: 8)
        XCTAssertEqual(rechecking.count, "8"); XCTAssertTrue(rechecking.dimmed); XCTAssertEqual(rechecking.symbol, "arrow.clockwise")
        let lost = IslandMinimalStyle.style(for: makeState(.vehicleTemporarilyLost, 8).guidance(rideLength: testRideLength), remainingStops: 8)
        XCTAssertNil(lost.count, "a lost bus shows no count to act on")
    }

    /// VoiceOver on the minimal island reads the bus and the count from real data, never the glyphs.
    func testMinimalIslandVoiceOverNamesTheBusAndTheCount() {
        let attributes = TapsoActivityAttributes(routeNumber: "3001", routeID: "JEB405900101", boardingStopName: "제주국제공항", destinationName: "제주시청", totalStops: 20, vehiclePlate: "••3913")
        let riding = makeState(.active, 8)
        let label = minimalAccessibilityLabel(attributes, riding, riding.guidance(rideLength: testRideLength))
        XCTAssertEqual(label, String(format: RideText.string("a11y.minimal.count"), "3001", 8))
        XCTAssertTrue(label.contains("3001") && label.contains("8"))
        for word in ["bus.fill", "figure", "bell"] { XCTAssertFalse(label.contains(word)) }
        let next = makeState(.nextStopIsDestination, 1)
        XCTAssertEqual(minimalAccessibilityLabel(attributes, next, next.guidance(rideLength: testRideLength)), String(format: RideText.string("a11y.minimal.state"), "3001", RideText.string("ride.nextStop.headline")))
        let estimated = makeState(.active, 8, estimated: true)
        XCTAssertEqual(minimalAccessibilityLabel(attributes, estimated, estimated.guidance(rideLength: testRideLength)), String(format: RideText.string("a11y.minimal.estimated"), "3001", 8))
    }

    // MARK: One truth for every surface

    /// The Lock Screen's strings follow the ride's language, not the extension process's.
    func testLiveActivityStringsFollowTheJourneyLanguage() {
        XCTAssertEqual(RideText.string("count.unit.one", language: "en"), "stop")
        XCTAssertEqual(RideText.string("count.unit", language: "ko"), "정거장")
        XCTAssertEqual(RideText.string("count.unit", language: "ja"), "停留所")
        XCTAssertEqual(RideText.string("count.unit", language: "xx"), RideText.string("count.unit"), "an unknown language follows the process")

        let state = makeState(.active, 6)
        let guidance = RideGuidancePolicy.guidance(for: state.signal, rideLength: 4)
        let english = TapsoActivityAttributes(routeNumber: "360", routeID: "JEB405360101", boardingStopName: "제주시청", destinationName: "한라병원", totalStops: 4, language: .en)
        XCTAssertEqual(minimalAccessibilityLabel(english, state, guidance), String(format: RideText.string("a11y.minimal.waiting", language: "en"), "360", 2))
    }

    func testContentStateCarriesTheSameGuidanceAsTheApp() {
        let state = makeState(.arrived, 0, passed: true)
        XCTAssertEqual(state.guidance(rideLength: testRideLength).moment, .passedDestination)
        XCTAssertEqual(TapsoLiveActivityPolicy.displayPhase(for: state, rideLength: testRideLength), .passedDestination)
        XCTAssertNil(TapsoLiveActivityPolicy.milestone(for: state, rideLength: testRideLength), "passing the stop is not an arrival alert")
    }

    /// A bus still on its way to the boarding stop is one decision on every surface: the
    /// app, Lock Screen, compact and minimal island, VoiceOver and the alert gate all read
    /// "coming", show how far the bus is from the rider, and raise nothing. SYNTHETIC states.
    func testWaitingIsOneDecisionOnEverySurface() {
        // 4-stop ride, bus 2 stops before the boarding stop (6 from the destination).
        let state = makeState(.active, 6)
        let app = RideGuidancePolicy.guidance(for: state.signal, rideLength: 4)
        XCTAssertTrue(app.isWaiting)
        XCTAssertEqual(state.guidance(rideLength: 4), app)
        XCTAssertEqual(guidanceAccountingForStaleness(state, isStale: false, rideLength: 4), app)
        XCTAssertNil(TapsoLiveActivityPolicy.milestone(for: state, rideLength: 4))
        XCTAssertEqual(TapsoLiveActivityPolicy.relevanceScore(for: state, rideLength: 4), app.relevanceScore)
        XCTAssertEqual(RemainingOrSymbol.unitKey(app, 2), "count.beforeBoarding")

        let minimal = IslandMinimalStyle.style(for: app, remainingStops: 6)
        XCTAssertEqual(minimal.count, "2", "the island shows how far the bus is, not 6")
        XCTAssertEqual(minimal.symbol, "bus")

        let attributes = TapsoActivityAttributes(routeNumber: "360", routeID: "JEB405360101", boardingStopName: "제주시청", destinationName: "한라병원", totalStops: 4)
        XCTAssertEqual(minimalAccessibilityLabel(attributes, state, app), String(format: RideText.string("a11y.minimal.waiting"), "360", 2))
        let summary = RideText.accessibilitySummary(guidance: app, routeNumber: "202", destination: "한라병원", remainingStops: 6)
        XCTAssertFalse(summary.contains("6"), "VoiceOver never reads the bus-to-destination count as the ride")

        // A 1-stop ride whose bus is 1 stop out: no prepare ring, no alert, on any surface.
        let short = makeState(.approachingDestination, 2)
        let shortGuidance = guidanceAccountingForStaleness(short, isStale: false, rideLength: 1)
        XCTAssertNotEqual(IslandMinimalStyle.style(for: shortGuidance, remainingStops: 2).shape, .ring)
        XCTAssertNil(TapsoLiveActivityPolicy.milestone(for: short, rideLength: 1))
        XCTAssertEqual(TapsoLiveActivityPolicy.displayPhase(for: short, rideLength: 1), .riding)

        // An aged count while waiting keeps the waiting unit and says it is not live.
        let aged = guidanceAccountingForStaleness(state, isStale: true, rideLength: 4)
        XCTAssertTrue(aged.isWaiting)
        XCTAssertEqual(aged.count, .lastKnown)
        XCTAssertEqual(RemainingOrSymbol.unitKey(aged, 2), "count.beforeBoarding.lastKnown")

        // At the boarding stop the same state is a ride, identical to the unguarded policy.
        let aboard = makeState(.active, 4)
        XCTAssertFalse(aboard.guidance(rideLength: 4).isWaiting)
        XCTAssertEqual(aboard.guidance(rideLength: 4), RideGuidancePolicy.guidance(for: aboard.signal))
    }

    func testPastTheStopEverySurfaceNamesTheExitWhenTheRideKnowsIt() {
        let passed = makeState(.arrived, 0, passed: true, next: "국립제주박물관")
        XCTAssertEqual(
            RideText.detail(passed.guidance(rideLength: testRideLength), exitStopName: passed.nextStopName),
            String(format: RideText.string("rescue.exitAt"), "국립제주박물관")
        )
        let unknown = makeState(.arrived, 0, passed: true, next: nil)
        XCTAssertEqual(RideText.detail(unknown.guidance(rideLength: testRideLength), exitStopName: unknown.nextStopName), RideText.string("ride.passedDestination.detail"))
        let riding = makeState(.active, 4)
        XCTAssertEqual(
            RideText.detail(riding.guidance(rideLength: testRideLength), exitStopName: riding.nextStopName),
            RideText.string(riding.guidance(rideLength: testRideLength).copy.detail),
            "before the stop, the next stop never replaces the moment's detail"
        )
        let stale = guidanceAccountingForStaleness(passed, isStale: true, rideLength: testRideLength)
        XCTAssertEqual(RideText.detail(stale, exitStopName: passed.nextStopName), RideText.string(stale.copy.detail), "aged data names no exit")
    }

    func testOfflineAndLostAreDistinctQuietStatesOnTheIsland() {
        let offline = makeState(.active, 4, offline: true)
        let lost = makeState(.vehicleTemporarilyLost, 4)
        XCTAssertEqual(TapsoLiveActivityPolicy.displayPhase(for: offline, rideLength: testRideLength), .offline)
        XCTAssertEqual(TapsoLiveActivityPolicy.displayPhase(for: lost, rideLength: testRideLength), .vehicleLost)
        XCTAssertNil(TapsoLiveActivityPolicy.milestone(for: offline, rideLength: testRideLength))
        XCTAssertNil(TapsoLiveActivityPolicy.milestone(for: lost, rideLength: testRideLength))
        XCTAssertNotNil(TapsoLiveActivityPolicy.staleDate(for: lost, rideLength: testRideLength))
    }

    func testAStaleActivityNeverShowsAFreshMilestone() {
        let next = makeState(.nextStopIsDestination, 1)
        XCTAssertEqual(guidanceAccountingForStaleness(next, isStale: false, rideLength: testRideLength).moment, .nextStop)
        XCTAssertEqual(guidanceAccountingForStaleness(next, isStale: true, rideLength: testRideLength).moment, .delayed)
        XCTAssertNil(guidanceAccountingForStaleness(next, isStale: true, rideLength: testRideLength).milestone)
    }

    func testPayloadWithVehicleAndNewFieldsStaysUnderActivityKitLimit() throws {
        struct Payload: Encodable {
            let attributes: TapsoActivityAttributes
            let state: TapsoActivityAttributes.ContentState
        }
        let payload = Payload(
            attributes: TapsoActivityAttributes(
                routeNumber: "365",
                routeID: "demo-route-365-outbound",
                boardingStopName: "제주버스터미널",
                destinationName: "제주시청(아라방면)",
                totalStops: 8,
                vehiclePlate: "••0001"
            ),
            state: makeState(.nextStopIsDestination, 1, passed: false, offline: false)
        )
        XCTAssertLessThan(try JSONEncoder().encode(payload).count, 4_096)
    }

    func testOlderPayloadWithoutV2FieldsStillDecodes() throws {
        let legacy = #"{"phase":"active","currentStopName":"관덕정","nextStopName":"중앙로","remainingStops":4,"freshness":"fresh","updatedAt":0}"#
        let state = try JSONDecoder().decode(TapsoActivityAttributes.ContentState.self, from: Data(legacy.utf8))
        XCTAssertNil(state.destinationPassed)
        XCTAssertEqual(state.guidance(rideLength: testRideLength).moment, .riding)
    }

    // MARK: Model flow

    func testSampleRideProposesAndWaitsForTheRidersConfirmation() {
        let model = makeModel()
        model.startDemo()
        XCTAssertEqual(model.path, [.vehicleCheck])
        XCTAssertEqual(model.vehicleCheck.stage, .proposed)
        XCTAssertFalse(model.hasActiveRide, "no bus is selected without the rider")
    }

    func testDestinationFirstSkipsTheRouteStepWhenOnlyOneDirectionReachesIt() {
        let model = makeModel()
        model.openSearch()
        model.chooseDestination(named: "제주버스터미널")
        guard case .boarding = model.path.last else {
            return XCTFail("one route direction: straight to the boarding stop, got \(model.path)")
        }
    }

    func testDestinationFirstAsksForTheRouteWhenTwoDirectionsReachIt() {
        let model = makeModel()
        model.openSearch()
        model.chooseDestination(named: "관덕정")
        XCTAssertEqual(model.path.last, .routes(destinationName: "관덕정"))
    }

    func testConfirmedRideWalksToArrivalAndIsRememberedForOneTapRepeat() async throws {
        let model = makeModel()
        model.startDemo()
        let proposal = try XCTUnwrap(model.vehicleCheck.proposals.first)
        await model.confirmVehicle(proposal)
        XCTAssertEqual(model.guidance?.moment, .riding)
        XCTAssertEqual(model.guidance?.vehicle, .confirmed)
        XCTAssertEqual(model.library.recents.count, 1)

        var moments: [RideMoment] = []
        while model.canAdvanceDemo {
            await model.advanceDemo()
            moments.append(model.guidance!.moment)
        }
        XCTAssertEqual(Array(moments.suffix(3)), [.prepare, .nextStop, .arrived])
        XCTAssertEqual(model.activeRide?.alertedMilestones, [.prepare, .nextStop, .arrived])

        await model.finishRide()
        XCTAssertFalse(model.hasActiveRide)
        XCTAssertEqual(model.outcome?.moment, .arrived)

        model.dismissOutcome()
        model.rideAgain(model.library.recents[0])
        XCTAssertEqual(model.path, [.vehicleCheck], "a repeat ride goes straight to the bus check")
    }

    func testRelaunchResumesTheRideInProgress() async {
        let defaults = UserDefaults(suiteName: "tapso.tests.\(UUID().uuidString)")!
        let first = makeModel(defaults: defaults)
        first.startDemo()
        await first.confirmVehicle(first.vehicleCheck.proposals[0])
        await first.advanceDemo()
        let remaining = first.remainingStops

        let relaunched = makeModel(defaults: defaults)
        XCTAssertTrue(relaunched.hasActiveRide)
        XCTAssertTrue(relaunched.resumedAfterRelaunch)
        XCTAssertEqual(relaunched.remainingStops, remaining)
    }

    func testARestoredRideIsReagedAgainstTheWallClockAndKeepsItsSignalledMilestones() async throws {
        let defaults = UserDefaults(suiteName: "tapso.tests.\(UUID().uuidString)")!
        let first = makeModel(defaults: defaults)
        first.startDemo()
        await first.confirmVehicle(first.vehicleCheck.proposals[0])
        while first.guidance?.moment != .nextStop, first.canAdvanceDemo {
            await first.advanceDemo()
        }
        XCTAssertEqual(first.guidance?.moment, .nextStop)

        // Reopened ten minutes after the last observation reached the phone.
        let store = JourneyStore(defaults: defaults)
        var saved = try XCTUnwrap(store.loadActiveRide())
        saved.lastObservedAt = Date().addingTimeInterval(-600)
        store.saveActiveRide(saved)

        let relaunched = makeModel(defaults: defaults)
        XCTAssertEqual(relaunched.guidance?.moment, .delayed, "old data is never a fresh next-stop")
        XCTAssertNil(relaunched.guidance?.milestone)
        XCTAssertEqual(relaunched.activeRide?.alertedMilestones, [.prepare, .nextStop])
    }

    func testHybridRestoreDoesNotMakeAnOldOfficialMilestoneFresh() async throws {
        let defaults = UserDefaults(suiteName: "tapso.tests.\(UUID().uuidString)")!
        let first = makeModel(defaults: defaults)
        first.startDemo()
        await first.confirmVehicle(first.vehicleCheck.proposals[0])
        let store = JourneyStore(defaults: defaults)
        var saved = try XCTUnwrap(store.loadActiveRide())
        let route = try XCTUnwrap(saved.draft.route)
        let destination = try XCTUnwrap(saved.draft.destinationRouteStop?.sequence)
        let signal = RideSignal(phase: .nextStopIsDestination, remainingStops: 1, freshness: .fresh)
        let now = Date()
        var engine = HybridPositionEngine(vehicleID: "synthetic-bus", route: route,
                                          destinationSequence: destination, surveyed: false)
        saved.live = LiveRideState(sessionID: "synthetic-session", vehicleID: "synthetic-bus", signal: signal,
                                   currentStopSequence: destination - 1, endedByServer: false)
        saved.hybridPosition = engine.evaluate(official: signal, sequence: destination - 1,
                                              evidenceAt: now, selectedVehicleID: "synthetic-bus", device: nil, now: now)
        saved.lastObservedAt = now
        store.saveActiveRide(saved)
        let restored = makeModel(defaults: defaults)
        XCTAssertEqual(restored.guidance?.moment, .checking)
        XCTAssertNil(restored.guidance?.milestone, "process restart cannot recreate GPS continuity or renew official evidence")
        XCTAssertNil(restored.activeRide?.hybridPosition)
    }

    func testConfirmingTwiceStartsOneRide() async {
        let model = makeModel()
        model.startDemo()
        let proposal = model.vehicleCheck.proposals[0]
        await model.confirmVehicle(proposal)
        let session = model.activeRide?.session.id
        await model.confirmVehicle(proposal)
        XCTAssertEqual(model.activeRide?.session.id, session)
    }

    func testTheSampleRideKeepsTheScenarioChosenInDemoSettings() {
        let model = makeModel()
        model.scenario = .delayedData
        model.startDemo()
        XCTAssertEqual(model.scenario, .delayedData)
    }

    func testEnglishCountsUseTheSingularForOne() {
        XCTAssertEqual(RideText.countKey("count.unit", 1), "count.unit.one")
        XCTAssertEqual(RideText.countKey("count.unit", 2), "count.unit")
    }

    func testRejectingTheOnlyBusKeepsWatchingInsteadOfSwitching() {
        let model = makeModel()
        model.startDemo()
        let proposal = model.vehicleCheck.proposals[0]
        model.rejectProposal(proposal)
        XCTAssertEqual(model.vehicleCheck.stage, .notFoundYet)
        XCTAssertFalse(model.hasActiveRide)
    }

    func testSharedMapTextFindsAStopWithoutANetworkRequest() {
        let model = makeModel()
        XCTAssertEqual(model.stopNames(inSharedText: "[네이버 지도]\n관덕정\nnaver.me/abc").first, "관덕정")
        XCTAssertTrue(model.stopNames(inSharedText: "kko.to/xyz").isEmpty)
    }

    func testSyntheticStopsOfferOnlyADocumentedNameSearch() {
        let model = makeModel()
        let stop = DemoCatalog.outbound.stops[8].stop
        XCTAssertEqual(model.mapRequest(for: .naverMap, to: stop)?.urlString.hasPrefix("nmap://search?"), true)
        XCTAssertNil(model.mapRequest(for: .kakaoMap, to: stop))
    }

    // MARK: Contrast

    /// WCAG 2.x contrast of the Lock Screen's text on its surface, for every moment in light and dark
    /// appearance, from the tokens as drawn: a dimmed colour is composited over the surface in sRGB.
    /// Text needs 4.5:1; the 40 pt count numeral, large text, needs 3:1.
    func testLockScreenTextReadsOnEverySurface() throws {
        for style in [UIUserInterfaceStyle.light, .dark] {
            let traits = UITraitCollection(userInterfaceStyle: style)
            for moment in RideMoment.allCases {
                let name = "\(moment) in \(style == .dark ? "dark" : "light") appearance"
                let surface = try srgb(RideSurfacePalette.background(for: moment), traits)
                let text = try srgb(RideSurfacePalette.primaryText(for: moment), traits)
                XCTAssertGreaterThanOrEqual(contrast(text, on: surface), 4.5, "\(name): headline")
                let secondary = composite(text, opacity: RideSurfacePalette.secondaryOpacity(for: moment), over: surface)
                XCTAssertGreaterThanOrEqual(contrast(secondary, on: surface), 4.5, "\(name): destination and detail")

                let count = RideGuidancePolicy.countPresentation(for: moment)
                guard count != .hidden else { continue }
                let accent = try srgb(RideSurfacePalette.accent(for: moment), traits)
                let numeral = composite(accent, opacity: count == .lastKnown ? RemainingOrSymbol.lastKnownOpacity : 1, over: surface)
                XCTAssertGreaterThanOrEqual(contrast(numeral, on: surface), 3, "\(name): count")
                let label = composite(accent, opacity: RideSurfacePalette.countLabelOpacity, over: surface)
                XCTAssertGreaterThanOrEqual(contrast(label, on: surface), 4.5, "\(name): count label")
            }
        }
    }

    /// The ride card's dimmed last-known count still reads as large text (3:1) on the card, in both appearances.
    func testRideCardLastKnownCountReads() throws {
        for style in [UIUserInterfaceStyle.light, .dark] {
            let traits = UITraitCollection(userInterfaceStyle: style)
            let card = try srgb(TapsoColor.backgroundSecondary, traits)
            let numeral = composite(try srgb(TapsoColor.textPrimary, traits), opacity: RideHeroCard.lastKnownOpacity, over: card)
            XCTAssertGreaterThanOrEqual(contrast(numeral, on: card), 3, "\(style == .dark ? "dark" : "light")")
        }
    }

    /// While the position is being checked or the data is old, nothing on the ride card looks alive.
    func testRideCardDolIsStillWhenNotFollowingTheBus() {
        for moment in [RideMoment.checking, .delayed, .vehicleLost, .offline] {
            for time in stride(from: 0.0, through: 7.0, by: 0.25) {
                let drawn = RideHeroCard.animatesDol(moment) ? DolMotion(expression: .ride(moment), time: time) : .still
                XCTAssertEqual(drawn, .still, "\(moment) at \(time)")
            }
        }
        XCTAssertTrue(RideHeroCard.animatesDol(.riding), "a confirmed ride keeps its breathing 돌이")
    }

    // MARK: Helpers

    /// A token's sRGB components in an appearance. Tokens are opaque; dimming is applied by `composite`.
    private func srgb(_ color: Color, _ traits: UITraitCollection) throws -> [Double] {
        var red: CGFloat = 0, green: CGFloat = 0, blue: CGFloat = 0, alpha: CGFloat = 0
        let resolved = UIColor(color).resolvedColor(with: traits)
        XCTAssertTrue(resolved.getRed(&red, green: &green, blue: &blue, alpha: &alpha), "\(resolved) has RGB components")
        XCTAssertEqual(Double(alpha), 1, accuracy: 0.001, "\(resolved) is opaque")
        return [red, green, blue].map { Double($0) }
    }

    private func composite(_ color: [Double], opacity: Double, over surface: [Double]) -> [Double] {
        zip(color, surface).map { opacity * $0 + (1 - opacity) * $1 }
    }

    private func contrast(_ first: [Double], on second: [Double]) -> Double {
        func luminance(_ components: [Double]) -> Double {
            let linear = components.map { $0 <= 0.04045 ? $0 / 12.92 : pow(($0 + 0.055) / 1.055, 2.4) }
            return 0.2126 * linear[0] + 0.7152 * linear[1] + 0.0722 * linear[2]
        }
        let (a, b) = (luminance(first), luminance(second))
        return (max(a, b) + 0.05) / (min(a, b) + 0.05)
    }

    private func makeModel(defaults: UserDefaults? = nil) -> TapsoAppModel {
        let model = TapsoAppModel(
            store: JourneyStore(defaults: defaults ?? UserDefaults(suiteName: "tapso.tests.\(UUID().uuidString)")!),
            liveActivity: nil
        )
        model.speed = .manual
        return model
    }

    private func makeState(
        _ phase: JourneyState,
        _ remaining: Int,
        passed: Bool = false,
        offline: Bool = false,
        next: String? = "제주여자상업고등학교",
        freshness: DataFreshness = .fresh,
        estimated: Bool = false
    ) -> TapsoActivityAttributes.ContentState {
        TapsoActivityAttributes.ContentState(
            phase: phase,
            currentStopName: "동문로터리",
            nextStopName: next,
            remainingStops: remaining,
            freshness: freshness,
            updatedAt: Date(timeIntervalSince1970: 1_800_000_000),
            destinationPassed: passed,
            isOffline: offline,
            isEstimated: estimated
        )
    }
}

/// 돌이's motion is a pure function of time; these pin the timings the
/// design names so a refactor cannot quietly freeze or speed it up.
final class DolMotionTests: XCTestCase {
    func testStillIsOpenAndUnmoved() {
        XCTAssertEqual(DolMotion.still, DolMotion())
        XCTAssertEqual(DolMotion.still.openness, 1)
    }

    func testAwakeBlinksOncePerPeriodAndDoublesEveryThird() {
        let period = DolMotion.blinkPeriod
        XCTAssertLessThan(DolMotion.blink(at: DolMotion.blinkDuration / 2), 0.1)
        XCTAssertEqual(DolMotion.blink(at: period / 2), 1)
        // Third cycle: a second blink 0.28 s after the first.
        XCTAssertLessThan(DolMotion.blink(at: period * 2 + 0.28 + DolMotion.blinkDuration / 2), 0.1)
        XCTAssertEqual(DolMotion.blink(at: 0.28 + DolMotion.blinkDuration / 2), 1)
    }

    func testRidingRestsThenPeeks() {
        XCTAssertFalse(DolMotion(expression: .ride(.riding), time: 1).peeking)
        XCTAssertTrue(DolMotion(expression: .ride(.riding), time: DolMotion.peekStart + 0.5).peeking)
    }

    func testCheckingGlancesBothWays() {
        XCTAssertGreaterThan(DolMotion(expression: .ride(.checking), time: 0.45).glance, 2)
        XCTAssertLessThan(DolMotion(expression: .ride(.checking), time: 1.35).glance, -2)
    }

    func testArrivalHopsAndUncertainStaysStill() {
        XCTAssertLessThan(DolMotion(expression: .ride(.arrived), time: DolMotion.hopDuration / 2).hop, -4)
        for moment in [RideMoment.vehicleLost, .delayed, .offline, .ended] {
            for time in stride(from: 0.0, through: 7.0, by: 0.25) {
                XCTAssertEqual(DolMotion(expression: .ride(moment), time: time), .still, "\(moment) at \(time): stale data is never drawn alive")
            }
        }
    }

    func testRidingBreathIsVisibleAtRideCardSize() {
        // Peak-to-peak breath in points on the 34 pt ride card.
        let samples = stride(from: 0.0, through: DolMotion.breathPeriod, by: 0.05).map { DolMotion(expression: .ride(.riding), time: $0).breath }
        let travel = (samples.max()! - samples.min()!) * 34
        XCTAssertGreaterThan(travel, 1.2, "under a point of motion reads as a still picture")
        XCTAssertLessThan(travel, 2.5, "calm, not bouncy")
    }
}

/// The "다시 타기" control (`AUTO_START.md`, M1) hands its press to the app.
@MainActor
final class RideAgainControlTests: XCTestCase {
    func testOpenIntentTargetsTheLastRideAndPostsToTheInbox() async throws {
        let intent = RideAgainOpenIntent()
        XCTAssertEqual(intent.target, .lastRide)
        let before = ShortcutInbox.shared.rideAgainRequests
        _ = try await intent.perform()
        XCTAssertEqual(ShortcutInbox.shared.rideAgainRequests, before + 1)
    }
}

/// Shortcuts automations name a saved journey (`AUTO_START.md`, M2).
@MainActor
final class SavedJourneyEntityTests: XCTestCase {
    private var defaults: UserDefaults!

    override func setUp() async throws {
        defaults = UserDefaults(suiteName: "SavedJourneyEntityTests")
        defaults.removePersistentDomain(forName: "SavedJourneyEntityTests")
    }

    override func tearDown() async throws {
        defaults.removePersistentDomain(forName: "SavedJourneyEntityTests")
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

    func testQueryResolvesSavedJourneysAndSuggestsFavouritesFirstOnce() async throws {
        let a = journey("365", "합성 도착 A")
        let b = journey("202", "합성 도착 B")
        var library = JourneyLibrary()
        library.recordRide(a, at: Date(timeIntervalSince1970: 200))
        library.recordRide(b, at: Date(timeIntervalSince1970: 100))
        _ = library.toggleFavorite(id: b.id)
        JourneyStore(defaults: defaults).saveLibrary(library)
        let query = SavedJourneyQuery(suiteName: "SavedJourneyEntityTests")

        let resolved = try await query.entities(for: [a.id, "missing"])
        XCTAssertEqual(resolved.map(\.id), [a.id])
        XCTAssertEqual(resolved.first?.label, "365 · 합성 정류장 → 합성 도착 A")

        let suggested = try await query.suggestedEntities()
        XCTAssertEqual(suggested.first?.id, b.id)
        XCTAssertEqual(Set(suggested.map(\.id)), [a.id, b.id])
        XCTAssertEqual(suggested.count, 2)
    }

    func testRideAgainIntentPassesTheChosenJourney() async throws {
        var intent = RideAgainIntent()
        intent.journey = SavedJourneyEntity(journey("365", "합성 도착 A"))
        _ = try await intent.perform()
        XCTAssertEqual(ShortcutInbox.shared.requestedJourneyID, journey("365", "합성 도착 A").id)
        ShortcutInbox.shared.requestedJourneyID = nil
    }
}

/// The saved-stop nudge's words and list (`AUTO_START.md`, M3).
@MainActor
final class StopNudgePresentationTests: XCTestCase {
    func testBodyNamesTheRouteAndTheCount() {
        let approaching = StopNudgeText.body(.approaching(routeNumber: "365", stopsAway: 2))
        XCTAssertTrue(approaching.contains("365") && approaching.contains("2"), approaching)
        XCTAssertTrue(StopNudgeText.body(.atStop(routeNumber: "365")).contains("365"))
        XCTAssertTrue(StopNudgeText.body(.unknown(routeNumber: "365")).contains("365"))
    }

    func testRowsListFavouritesFirstAndOnlyLiveRidesCanBeSwitchedOn() {
        let demo = SavedJourney(
            routeID: "SYN-A", routeNumber: "365", headsign: "합성", boardingStopID: "SYN-B", boardingStopName: "합성 정류장",
            destinationStopID: "SYN-D1", destinationStopName: "합성 도착 1", lastRiddenAt: Date(timeIntervalSince1970: 0)
        )
        let live = SavedJourney(
            routeID: "SYN-L", routeNumber: "202", headsign: "합성", boardingStopID: "SYN-B", boardingStopName: "합성 정류장",
            destinationStopID: "SYN-D2", destinationStopName: "합성 도착 2", lastRiddenAt: Date(timeIntervalSince1970: 0),
            cityCode: "39", boardingSequence: 3, destinationSequence: 9
        )
        var library = JourneyLibrary()
        library.recordRide(demo, at: Date(timeIntervalSince1970: 200))
        library.recordRide(live, at: Date(timeIntervalSince1970: 100))
        _ = library.toggleFavorite(id: live.id)
        var settings = StopNudgeSettings()
        settings.enable(.init(journeyID: live.id, latitude: 33.5, longitude: 126.5))

        let rows = StopNudgeRow.rows(library: library, settings: settings)
        XCTAssertEqual(rows.map(\.id), [live.id, demo.id])
        XCTAssertEqual(rows.map(\.isOn), [true, false])
        XCTAssertEqual(rows.map(\.isLive), [true, false])
    }
}

extension RidePresentationTests {
    func testEndAndRecoveryNoticePriorityAcrossEveryMoment() {
        for moment in RideMoment.allCases {
            let guidance = RideGuidancePolicy.guidance(for: signal(for: moment))
            XCTAssertEqual(RideView.primaryNotice(ended: true, failure: .timedOut, guidance: guidance, resumed: true), .ended)
            XCTAssertEqual(RideView.primaryNotice(ended: false, failure: .sessionExpired, guidance: guidance, resumed: true), .failure)
            let notice = RideView.primaryNotice(ended: false, failure: nil, guidance: guidance, resumed: true)
            switch moment {
            case .offline, .checking, .vehicleLost, .delayed:
                XCTAssertEqual(notice, .status)
                XCTAssertEqual(RideView.primaryNotice(ended: false, failure: .providerTimeout, guidance: guidance, resumed: true), .status)
            case .riding: XCTAssertEqual(notice, .resumed)
            default: XCTAssertEqual(notice, .none)
            }
        }
    }
}
