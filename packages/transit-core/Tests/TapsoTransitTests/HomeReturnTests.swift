import XCTest
@testable import TapsoTransit

/// The last bus home. Every route, place and time is SYNTHETIC; the payload has
/// the shape of `GET /v1/night-guard`, evaluated Friday 22:30 KST (13:30 UTC).
final class HomeReturnTests: XCTestCase {
    private let now = ISO8601DateFormatter().date(from: "2026-11-13T13:30:00Z")!

    private func entry(_ direction: String, status: String, last minutes: Int?, table: String = "23:40", evidence: String = "OFFICIAL_DATED") -> String {
        let last = minutes.map { #"{"table":"\#(table)","clock":"\#(table)","date":"2026-11-13","at":"합성기점","minutesFromNow":\#($0)}"# } ?? "null"
        return #"{"direction":"\#(direction)","serviceDate":"2026-11-13","dayType":"weekday","dayLabel":"평일","status":"\#(status)","evidence":"\#(evidence)","next":null,"last":\#(last),"reasons":[],"claimsOperating":false}"#
    }

    private func view(_ entries: [String], label: String = "OFFICIAL_DATED", validUntil: String = "2026-11-13T14:01:00.000Z") throws -> TransitAPINightGuard {
        let json = #"{"routeNo":"999","label":"\#(label)","evaluatedAt":"2026-11-13T13:30:00.000Z","localDate":"2026-11-13","localTime":"22:30","asOf":"2026-11-01","freshness":"fresh","validUntil":"\#(validUntil)","entries":[\#(entries.joined(separator: ","))]}"#
        return try JSONDecoder().decode(TransitAPINightGuard.self, from: Data(json.utf8))
    }

    func testTheDirectionThatEndsAtTheTerminusIsTheOneRead() throws {
        let view = try view([
            entry("합성집→합성시내", status: "scheduled_departures_remain", last: 20, table: "22:50"),
            entry("합성시내→합성집", status: "scheduled_departures_remain", last: 70, table: "23:40"),
        ])
        let row = HomeReturn.lastBus(routeNo: "999", terminus: "합성집", view: view, now: now)
        guard case let .scheduled(departure) = row.advice else { return XCTFail("expected a scheduled departure") }
        XCTAssertEqual(departure.direction, "합성시내→합성집")
        XCTAssertEqual(departure.table, "23:40")
        XCTAssertEqual(departure.at, "합성기점", "measured at the route's start, never at the rider's stop")
        XCTAssertEqual(departure.date, now.addingTimeInterval(70 * 60))
        XCTAssertFalse(row.directionAmbiguous)
        XCTAssertEqual(row.asOf, "2026-11-01")
    }

    func testWhenNoDirectionCanBeToldApartTheEarliestLastDepartureIsTakenAndSaidSo() throws {
        let view = try view([
            entry("합성A→합성B", status: "scheduled_departures_remain", last: 70),
            entry("합성B→합성A", status: "scheduled_departures_remain", last: 20, table: "22:50"),
        ])
        let row = HomeReturn.lastBus(routeNo: "999", terminus: "합성집", view: view, now: now)
        guard case let .scheduled(departure) = row.advice else { return XCTFail("expected a scheduled departure") }
        XCTAssertEqual(departure.table, "22:50", "wrong only in the early direction")
        XCTAssertTrue(row.directionAmbiguous)
        // Both directions end at the terminus (a loop): still ambiguous.
        let loop = try self.view([
            entry("합성집↔합성시내↔합성집", status: "scheduled_departures_remain", last: 70),
            entry("합성시내→합성집", status: "scheduled_departures_remain", last: 20),
        ])
        XCTAssertTrue(HomeReturn.lastBus(routeNo: "999", terminus: "합성집", view: loop, now: now).directionAmbiguous)
    }

    func testAPassedDepartureTimeIsNotNoMoreBuses() throws {
        let view = try view([entry("합성시내→합성집", status: "last_scheduled_departed", last: -30, table: "22:00")])
        let row = HomeReturn.lastBus(routeNo: "999", terminus: "합성집", view: view, now: now)
        guard case let .departureTimePassed(departure) = row.advice else { return XCTFail("expected departureTimePassed") }
        XCTAssertEqual(departure.table, "22:00")
        XCTAssertNil(HomeReturn.warningDate(for: row, now: now))
    }

    func testATableThatDoesNotClaimTodayWarnsNothing() throws {
        for status in ["unknown", "uncertain"] {
            let view = try view([entry("합성시내→합성집", status: status, last: 70)])
            let row = HomeReturn.lastBus(routeNo: "999", terminus: "합성집", view: view, now: now)
            XCTAssertEqual(row.advice, .tableOnly, status)
            XCTAssertNil(HomeReturn.warningDate(for: row, now: now), status)
        }
        // One candidate direction that cannot answer makes the reading unanswerable.
        let mixed = try view([
            entry("합성A→합성B", status: "scheduled_departures_remain", last: 70),
            entry("합성B→합성A", status: "unknown", last: 20),
        ])
        XCTAssertEqual(HomeReturn.lastBus(routeNo: "999", terminus: nil, view: mixed, now: now).advice, .tableOnly)
    }

    func testNoTableAConflictingTableOrAnExpiredAnswerIsUnknown() throws {
        XCTAssertEqual(HomeReturn.lastBus(routeNo: "999", terminus: "합성집", view: nil, now: now).advice, .unknown)
        let conflicted = try view([entry("합성시내→합성집", status: "unknown", last: nil, evidence: "CONFLICTED")])
        XCTAssertEqual(HomeReturn.lastBus(routeNo: "999", terminus: "합성집", view: conflicted, now: now).advice, .unknown)
        let undated = try view([entry("합성시내→합성집", status: "scheduled_departures_remain", last: 70)], label: "UNKNOWN")
        XCTAssertEqual(HomeReturn.lastBus(routeNo: "999", terminus: "합성집", view: undated, now: now).advice, .unknown)
        let expired = try view([entry("합성시내→합성집", status: "scheduled_departures_remain", last: 70)], validUntil: "2026-11-13T13:29:00.000Z")
        XCTAssertEqual(HomeReturn.lastBus(routeNo: "999", terminus: "합성집", view: expired, now: now).advice, .unknown, "an answer past its validUntil is not read")
    }

    func testTheWarningIsLeadMinutesBeforeTheDepartureAndNeverInThePast() throws {
        let view = try view([entry("합성시내→합성집", status: "scheduled_departures_remain", last: 70)])
        let row = HomeReturn.lastBus(routeNo: "999", terminus: "합성집", view: view, now: now)
        XCTAssertEqual(HomeReturn.warningDate(for: row, now: now), now.addingTimeInterval(40 * 60))
        XCTAssertEqual(HomeReturn.warningDate(for: row, leadMinutes: 60, now: now), now.addingTimeInterval(10 * 60))
        XCTAssertNil(HomeReturn.warningDate(for: row, leadMinutes: 70, now: now), "the moment to warn is now or gone")
        XCTAssertNil(HomeReturn.warningDate(for: row, leadMinutes: 0, now: now))
    }

    func testAfterMidnightPreferPreviousServiceDay() throws {
        func row(_ number: String, _ time: String, _ date: String) -> HomeLastBus {
            .init(routeNo: number, advice: .scheduled(.init(direction: "합성", table: time, at: "합성", date: ISO8601DateFormatter().date(from: date)!)), directionAmbiguous: false, asOf: nil)
        }
        let soon = row("1", "24:30", "2027-01-04T00:30:00+09:00")
        let late = row("2", "22:00", "2027-01-04T22:00:00+09:00")
        XCTAssertEqual(HomeReturn.lastChance([soon,late]), soon)
    }

    func testTheLastChanceIsTheLatestDepartureStillAhead() throws {
        func row(_ routeNo: String, _ status: String, _ minutes: Int) throws -> HomeLastBus {
            HomeReturn.lastBus(routeNo: routeNo, terminus: "합성집", view: try view([entry("합성시내→합성집", status: status, last: minutes)]), now: now)
        }
        let rows = [
            try row("201", "scheduled_departures_remain", 20),
            try row("202", "scheduled_departures_remain", 70),
            try row("203", "last_scheduled_departed", -10),
            try row("204", "unknown", 200),
        ]
        XCTAssertEqual(HomeReturn.lastChance(rows)?.routeNo, "202")
        XCTAssertEqual(HomeReturn.lastChance(rows.reversed())?.routeNo, "202", "independent of input order")
        XCTAssertNil(HomeReturn.lastChance([rows[2], rows[3]]))
    }

    func testDirectionNamesAreComparedAsStopNames() {
        XCTAssertTrue(HomeReturn.directionEnds("삼화지구→연북로→수산(하귀)", at: "수산"))
        XCTAssertTrue(HomeReturn.directionEnds("부영아파트(노형)→버스터미널→제주대", at: "제주대학교"))
        XCTAssertFalse(HomeReturn.directionEnds("제주대→버스터미널→부영아파트(노형)", at: "제주대"))
        XCTAssertFalse(HomeReturn.directionEnds("", at: "제주대"))
        XCTAssertFalse(HomeReturn.directionEnds("가→나", at: "나"), "one character is not a name match")
    }
}
