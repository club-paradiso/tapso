import XCTest
import TapsoTransit
@testable import Tapso

/// Home and the last-bus warning in the app. Places, routes and times are SYNTHETIC.
@MainActor
final class HomeReturnFlowTests: XCTestCase {
    private final class FakeScheduler: HomeWarningScheduling {
        var allowed = true
        var whileScheduling: (() -> Void)?
        var scheduled: [(date: Date, title: String, body: String)] = []
        var cancelled = 0

        func schedule(at date: Date, title: String, body: String) async -> Bool {
            guard allowed else { return false }
            whileScheduling?()
            scheduled.append((date, title, body))
            return true
        }

        func cancel() async { cancelled += 1; scheduled.removeAll() }
    }

    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    private func defaults() -> UserDefaults { UserDefaults(suiteName: "tapso.tests.\(UUID().uuidString)")! }

    private func row(minutes: Int) -> HomeLastBus {
        HomeLastBus(
            routeNo: "999",
            advice: .scheduled(.init(direction: "합성시내→합성집", table: "23:40", at: "합성기점", date: now.addingTimeInterval(TimeInterval(minutes) * 60))),
            directionAmbiguous: false, asOf: "2026-11-01"
        )
    }

    func testHomeIsAShortcutBelowTheSearchAndTheLastRide() throws {
        let first = HomeLayout.sections(for: JourneyLibrary(), showsDemo: false)
        XCTAssertEqual(first.first, .intro)
        XCTAssertLessThan(try XCTUnwrap(first.firstIndex(of: .home)), try XCTUnwrap(first.firstIndex(of: .otherWays)))
        XCTAssertEqual(first.filter { $0 == .home }.count, 1)
    }

    func testHomeIsKeptOnThePhoneAcrossLaunchesAndCanBeRemoved() async {
        let defaults = defaults()
        let scheduler = FakeScheduler()
        let model = TapsoAppModel(store: JourneyStore(defaults: defaults), liveActivity: nil, returnReminders: nil, homeWarnings: scheduler)
        XCTAssertNil(model.home)
        model.openHomeSetup()
        XCTAssertEqual(model.path, [.homeSetup])
        model.saveHome(DestinationPlace(name: "합성집", stopIndexes: [0], routeCount: 1))
        XCTAssertEqual(model.path, [], "saving returns to where the rider was")
        XCTAssertTrue(model.isHome("합성집"))
        XCTAssertFalse(model.isHome("합성시내"))

        let relaunched = TapsoAppModel(store: JourneyStore(defaults: defaults), liveActivity: nil, returnReminders: nil, homeWarnings: scheduler)
        XCTAssertEqual(relaunched.home?.placeName, "합성집")
        relaunched.goHome()
        XCTAssertEqual(relaunched.path, [.catalogBoarding(placeName: "합성집")], "home is the destination; next, where the rider boards")

        await relaunched.removeHome()
        XCTAssertNil(JourneyStore(defaults: defaults).loadHome())
        XCTAssertEqual(scheduler.cancelled, 1, "removing home removes its warning")
    }

    func testWithoutAHomeGoingHomeAsksForOne() {
        let model = TapsoAppModel(store: JourneyStore(defaults: defaults()), liveActivity: nil, returnReminders: nil, homeWarnings: FakeScheduler())
        model.goHome()
        XCTAssertEqual(model.path, [.homeSetup])
    }

    func testAWarningIsScheduledLeadMinutesBeforeTheTablesLastDepartureAndRemembered() async throws {
        let defaults = defaults()
        let scheduler = FakeScheduler()
        let model = TapsoAppModel(store: JourneyStore(defaults: defaults), liveActivity: nil, returnReminders: nil, homeWarnings: scheduler)
        await model.scheduleHomeWarning(row(minutes: 70), now: now)
        let request = try XCTUnwrap(scheduler.scheduled.first)
        XCTAssertEqual(request.date, now.addingTimeInterval(40 * 60))
        XCTAssertTrue(request.body.contains("999"))
        XCTAssertTrue(request.body.contains("23:40"))
        XCTAssertEqual(model.homeWarning, HomeWarning(routeNo: "999", table: "23:40", fireAt: now.addingTimeInterval(40 * 60), leadMinutes: 30))
        XCTAssertEqual(JourneyStore(defaults: defaults).loadHomeWarning(), model.homeWarning)
        XCTAssertFalse(model.homeWarningDenied)

        await model.cancelHomeWarning()
        XCTAssertNil(model.homeWarning)
        XCTAssertNil(JourneyStore(defaults: defaults).loadHomeWarning())
    }

    func testNothingIsScheduledWhenTheMomentHasPassedOrNotificationsAreOff() async {
        let scheduler = FakeScheduler()
        let model = TapsoAppModel(store: JourneyStore(defaults: defaults()), liveActivity: nil, returnReminders: nil, homeWarnings: scheduler)
        await model.scheduleHomeWarning(row(minutes: 20), now: now)
        XCTAssertTrue(scheduler.scheduled.isEmpty, "30 minutes before a bus 20 minutes away is already gone")
        XCTAssertNil(model.homeWarning)

        scheduler.allowed = false
        await model.scheduleHomeWarning(row(minutes: 70), now: now)
        XCTAssertNil(model.homeWarning)
        XCTAssertTrue(model.homeWarningDenied, "the rider is told why nothing was scheduled")
    }

    func testTheCountdownIsOfferedOnlyInsideTheWindowAndCountsToTheMarginBeforeDeparture() throws {
        let model = TapsoAppModel(store: JourneyStore(defaults: defaults()), liveActivity: nil, returnReminders: nil, homeWarnings: FakeScheduler())
        XCTAssertNil(model.homeCountdown(for: row(minutes: 70), boardingName: "합성시내", now: now), "no home, no countdown")
        model.saveHome(DestinationPlace(name: "합성집", stopIndexes: [0], routeCount: 1))
        let countdown = try XCTUnwrap(model.homeCountdown(for: row(minutes: 70), boardingName: "합성시내", now: now))
        XCTAssertEqual(countdown.state.beAtStopBy, now.addingTimeInterval(60 * 60), "ten minutes before the table's departure")
        XCTAssertEqual(countdown.attributes.lastDeparture, "23:40")
        XCTAssertEqual(countdown.attributes.endStopName, "합성집")
        XCTAssertNil(model.homeCountdown(for: row(minutes: 12), boardingName: "합성시내", now: now), "under five minutes: the card's line is enough")
        XCTAssertNil(model.homeCountdown(for: row(minutes: 9 * 60), boardingName: "합성시내", now: now), "a Live Activity ends after eight hours")
    }

    func testHomeChangeExpiryAndRearming() async throws {
        let store = JourneyStore(defaults: defaults())
        let scheduler = FakeScheduler()
        let model = TapsoAppModel(store: store, liveActivity: nil, returnReminders: nil, homeWarnings: scheduler)
        let a = DestinationPlace(name: "집A", stopIndexes: [1], routeCount: 1)
        let b = DestinationPlace(name: "집B", stopIndexes: [2], routeCount: 1)
        model.saveHome(a)
        await model.scheduleHomeWarning(row(minutes: 70), now: now)
        model.saveHome(a)
        let saved = try XCTUnwrap(store.loadHomeWarning())
        XCTAssertTrue(saved.matches(row(minutes: 70), now: now))
        XCTAssertFalse(saved.matches(row(minutes: 75), now: now))
        let tomorrow = now.addingTimeInterval(86400)
        XCTAssertFalse(saved.matches(row(minutes: 1510), now: tomorrow))
        model.expireHomeWarning(now: tomorrow)
        XCTAssertNil(store.loadHomeWarning())
        await model.scheduleHomeWarning(row(minutes: 1510), now: tomorrow)
        XCTAssertEqual(model.homeWarning?.fireAt, tomorrow.addingTimeInterval(2400))
        model.saveHome(b)
        await model.waitForHomeCleanup()
        XCTAssertNil(store.loadHomeWarning())
        XCTAssertTrue(scheduler.scheduled.isEmpty)
        scheduler.whileScheduling = { [weak model] in model?.saveHome(a) }
        await model.scheduleHomeWarning(row(minutes: 1510), now: tomorrow)
        await model.waitForHomeCleanup()
        XCTAssertNil(model.homeWarning)
        XCTAssertTrue(scheduler.scheduled.isEmpty)
    }
}
