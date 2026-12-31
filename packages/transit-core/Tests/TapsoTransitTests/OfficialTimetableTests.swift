import XCTest
@testable import TapsoTransit

/// Decodes the server's own timetable views (`fixtures/journey/timetable-views-v1.json`,
/// generated from the committed official bundle by `scripts/journey/timetable-views.ts`)
/// and checks what the rider reads from each.
final class OfficialTimetableTests: XCTestCase {
    private struct Fixture: Decodable {
        struct Entry: Decodable {
            let name: String
            let item: TransitAPITimetable
            let night: TransitAPINightGuard?
        }

        let views: [Entry]
    }

    private func record(_ name: String) throws -> Fixture.Entry {
        let url = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("fixtures/journey/timetable-views-v1.json")
        let fixture = try JSONDecoder().decode(Fixture.self, from: Data(contentsOf: url))
        return try XCTUnwrap(fixture.views.first { $0.name == name })
    }

    private func view(_ name: String) throws -> TransitAPITimetable { try record(name).item }

    func testUnstatedAirportShowsNoAlarmButKeepsTheReachableTime() throws {
        let night = try XCTUnwrap(record("audit-121").night)
        let now = try XCTUnwrap(NightGuardInstant.parse(night.evaluatedAt))
        let version = try XCTUnwrap(night.entries.first?.last?.catalogVersion)
        let row = HomeReturn.lastBus(routeNo: "121", paths: [.init(routeID:"JEB405412102", board:0, home:11)], version: version, view:night, now:now)
        XCTAssertEqual(row.advice, .tableOnly)
        XCTAssertEqual(row.published?.table, "19:15")
        XCTAssertNil(HomeReturn.warningDate(for: row, now: now))
        XCTAssertNil(HomeReturn.lastChance([row]))
    }

    func testAirportExtraStopsOnEachCorridor() throws {
        for (number, routeID, board, end, expected) in [
            ("101","JEB405410151",0,19,"22:40"), ("102","JEB405410231",1,11,"22:40"), ("121","JEB405412151",0,11,"22:45")
        ] {
            let night = try XCTUnwrap(record("audit-" + number).night)
            let now = try XCTUnwrap(NightGuardInstant.parse(night.evaluatedAt))
            let version = try XCTUnwrap(night.entries.last?.last?.catalogVersion)
            let row = HomeReturn.lastBus(routeNo: number, paths: [.init(routeID:routeID, board:board, home:end)], version: version, view:night, now:now)
            guard case let .scheduled(trip) = row.advice else { return XCTFail(number) }
            XCTAssertEqual(trip.table, expected)
        }
    }

    func testNoBareNumberFallbackForKnownShortTurns() throws {
        let night = try XCTUnwrap(record("audit-360").night)
        let now = try XCTUnwrap(NightGuardInstant.parse(night.evaluatedAt))
        let noPath = HomeReturn.lastBus(routeNo: "360", terminus: "제주대", view: night, now: now)
        XCTAssertEqual(noPath.advice, .unknown)
    }

    func testHomeCoverageAndAlarm() throws {
        for (name, route, end, expected) in [("audit-360","JEB405136001",39,"21:47"), ("audit-360","JEB405136001",24,"22:02"),
                ("holiday-360","JEB405136001",39,"21:52"), ("audit-320","JEB405132002",65,"20:23"), ("holiday-320","JEB405132002",65,"20:15")] {
            let night = try XCTUnwrap(record(name).night)
            let now = try XCTUnwrap(NightGuardInstant.parse(night.evaluatedAt))
            let path = HomeReturn.Path(routeID: route, board: 0, home: end)
            let version = try XCTUnwrap(night.entries.first?.last?.catalogVersion)
            let row = HomeReturn.lastBus(routeNo: night.routeNo, paths: [path], version: version, view: night, now: now)
            guard case let .scheduled(departure) = row.advice else { return XCTFail(name) }
            XCTAssertEqual(departure.table, expected)
            if expected == "21:47" {
                XCTAssertEqual(HomeReturn.warningDate(for: row, now: now), NightGuardInstant.parse("2027-01-04T12:17:00Z"))
            }
            XCTAssertEqual(HomeReturn.lastBus(routeNo: night.routeNo, paths: [path], version: "old", view: night, now: now).advice, .unknown)
        }
    }

    func testADatedRouteOnAWeekdayGivesTodaysFirstAndLastWithTheAsOfDate() throws {
        let dated = try view("dated-weekday")
        let summary = TimetableSummary.make(dated)
        XCTAssertEqual(summary.kind, .today)
        // The bundle's own download date: it moves with every weekly import.
        XCTAssertEqual(summary.asOf, dated.asOf)
        XCTAssertNotNil(summary.asOf.range(of: #"^\d{4}-\d{2}-\d{2}$"#, options: .regularExpression))
        XCTAssertFalse(summary.isStale)
        XCTAssertEqual(summary.lines.map(\.dayLabel), ["평일", "평일"])
        XCTAssertEqual(summary.lines.first?.first, .init(time: "06:00", from: "한라대", to: "제주대"))
    }

    func testMixedRowsAndTerminalTimes() throws {
        for number in ["101", "102", "121"] {
            let summary = TimetableSummary.make(try view("audit-" + number))
            XCTAssertEqual(summary.lines.count, 1)
            XCTAssertFalse(summary.additionalUndated.isEmpty)
            if number == "121" {
                XCTAssertEqual(summary.additionalUndated.compactMap { $0.first?.time }, ["05:05","06:05"])
                XCTAssertEqual(summary.additionalUndated.last?.last?.through?.time, "19:15")
            }
        }
        for (name, expected) in [("audit-320","20:23"), ("holiday-320","20:15"), ("audit-360","21:47"), ("holiday-360","21:52")] {
            XCTAssertEqual(try view(name).today.first?.last?.through?.time, expected)
        }
    }

    func testASubstituteHolidayUsesTheHolidayTable() throws {
        let summary = TimetableSummary.make(try view("dated-substitute-holiday"))
        XCTAssertEqual(summary.kind, .today)
        XCTAssertEqual(summary.holidayName, "개천절 대체 휴일")
        XCTAssertEqual(summary.lines.map(\.dayLabel), ["토,공휴일", "토,공휴일"])
    }

    func testATableWithNoDayTypeIsNeverCalledToday() throws {
        let summary = TimetableSummary.make(try view("undated"))
        XCTAssertEqual(summary.kind, .undated)
        XCTAssertFalse(summary.lines.isEmpty)
        XCTAssertTrue(summary.lines.allSatisfy { $0.dayLabel == nil })
    }

    func testAConflictingDirectionIsWithheldAndTheOtherStillShown() throws {
        let view = try view("partly-withheld")
        let withheld = view.services.filter { $0.status == "source_conflict" }
        XCTAssertFalse(withheld.isEmpty)
        XCTAssertTrue(withheld.allSatisfy { $0.trips.isEmpty && $0.first == nil })
        let summary = TimetableSummary.make(view)
        XCTAssertEqual(Set(summary.lines.map(\.direction)), Set(view.services.filter { $0.status == "ok" }.map(\.direction)))
    }

    func testConflictsAndMissingTablesClaimNothing() throws {
        XCTAssertEqual(TimetableSummary.make(try view("withheld")).kind, .withheld)
        XCTAssertEqual(TimetableSummary.make(try view("withheld")).lines, [])
        XCTAssertEqual(TimetableSummary.make(try view("no-timetable")).kind, .unavailable)
    }

    func testAStaleBundleIsADatedRecordNotToday() throws {
        let stale = try view("stale")
        let downloaded = try view("dated-weekday").asOf
        let summary = TimetableSummary.make(stale)
        XCTAssertTrue(summary.isStale)
        XCTAssertNotEqual(summary.kind, .today)
        XCTAssertEqual(summary.asOf, downloaded, "the same bundle, read 120 days later")
    }

    func testTimesAfterMidnightReadAsTheNextDay() {
        XCTAssertEqual(TimetableClock.display("24:05").text, "00:05")
        XCTAssertTrue(TimetableClock.display("24:05").nextDay)
        XCTAssertEqual(TimetableClock.display("06:30").text, "06:30")
        XCTAssertFalse(TimetableClock.display("06:30").nextDay)
    }
}
