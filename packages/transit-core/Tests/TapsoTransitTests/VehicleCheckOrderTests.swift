import XCTest
@testable import TapsoTransit

/// The vehicle check's cards: position first, and a card never moves from under a finger.
final class VehicleCheckOrderTests: XCTestCase {
    private func bus(_ id: String, away: Int? = nil, past: Int? = nil) -> VehicleProposal {
        VehicleProposal(vehicleID: VehicleIdentifier(rawValue: id), plate: id, stopsAway: away, stopsPast: past)
    }

    private func choose(_ buses: [VehicleProposal]) -> VehicleCheck {
        VehicleCheck.evaluate(proposals: buses, hasSearched: true, suggestionsAllowed: false)
    }

    func testABusKeepsItsPlaceWhenAnotherOvertakesItOnTheList() {
        let first = choose([bus("제주70자1111", away: 1), bus("제주70자2222", away: 3)])
        // The server now lists 2222 first (it is nearer); the rider's cards do not swap.
        let second = choose([bus("제주70자2222", away: 0), bus("제주70자1111", away: 1)]).keepingOrder(of: first)
        XCTAssertEqual(second.proposals.map(\.maskedPlate), ["••1111", "••2222"])
        XCTAssertEqual(second.proposals.map(\.position), [.away(1), .atStop], "positions update in place")
    }

    func testANewBusGoesToTheEndAndAGoneOneLeaves() {
        let first = choose([bus("제주70자1111", away: 1), bus("제주70자2222", away: 3)])
        let second = choose([bus("제주70자3333", away: 0), bus("제주70자2222", away: 2)]).keepingOrder(of: first)
        XCTAssertEqual(second.proposals.map(\.maskedPlate), ["••2222", "••3333"])
    }

    func testTheFirstReadAndAConfirmedBusAreLeftAsTheyAre() {
        let searching = VehicleCheck.evaluate(proposals: [], hasSearched: false)
        let first = choose([bus("제주70자2222", away: 3), bus("제주70자1111", away: 1)])
        XCTAssertEqual(first.keepingOrder(of: searching), first)
        let confirmed = VehicleCheck.evaluate(proposals: [bus("제주70자1111", away: 1)], hasSearched: true, confirmed: VehicleIdentifier(rawValue: "제주70자1111"))
        XCTAssertEqual(confirmed.keepingOrder(of: first), confirmed)
    }

    func testPositionIsWhatTheRiderWouldSay() {
        XCTAssertEqual(bus("A1234", away: 2).position, .away(2))
        XCTAssertEqual(bus("A1234", away: 0).position, .atStop)
        XCTAssertEqual(bus("A1234", past: 1).position, .justPassed, "one stop past the boarding stop: it may still be standing there")
        XCTAssertEqual(bus("A1234").position, .unknown)
        XCTAssertEqual(bus("A1234", away: 2, past: 1).position, .away(2), "a bus still coming is never also past")
    }

    func testThePlateMattersOnlyWhenTwoBusesShareAPosition() {
        let apart = choose([bus("제주70자1111", away: 1), bus("제주70자2222", away: 3)])
        XCTAssertFalse(apart.plateDistinguishes(apart.proposals[0]))
        let together = choose([bus("제주70자1111", away: 2), bus("제주70자2222", away: 2), bus("제주70자3333", away: 5)])
        XCTAssertTrue(together.plateDistinguishes(together.proposals[0]))
        XCTAssertTrue(together.plateDistinguishes(together.proposals[1]))
        XCTAssertFalse(together.plateDistinguishes(together.proposals[2]))
        let alone = choose([bus("제주70자1111", away: 2)])
        XCTAssertFalse(alone.plateDistinguishes(alone.proposals[0]))
    }

    func testASavedProposalFromBeforeStopsPastStillDecodes() throws {
        let old = #"{"vehicleID":{"rawValue":"제주70자1111"},"maskedPlate":"••1111","stopsAway":2}"#
        let decoded = try? JSONDecoder().decode(VehicleProposal.self, from: Data(old.utf8))
        let fallback = #"{"vehicleID":"제주70자1111","maskedPlate":"••1111","stopsAway":2}"#
        let proposal = try decoded ?? JSONDecoder().decode(VehicleProposal.self, from: Data(fallback.utf8))
        XCTAssertEqual(proposal.position, .away(2))
        XCTAssertNil(proposal.stopsPast)
    }
}
