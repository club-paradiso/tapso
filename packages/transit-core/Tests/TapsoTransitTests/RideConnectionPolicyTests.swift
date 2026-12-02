import XCTest
@testable import TapsoTransit

final class RideConnectionPolicyTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    func testOneDroppedRequestOnAUsableNetworkIsNotOffline() {
        XCTAssertFalse(RideConnectionPolicy.showsOffline(consecutiveOfflineFailures: 0, pathUnsatisfied: true), "no failed read, nothing to say")
        XCTAssertFalse(RideConnectionPolicy.showsOffline(consecutiveOfflineFailures: 1, pathUnsatisfied: false))
        XCTAssertTrue(RideConnectionPolicy.showsOffline(consecutiveOfflineFailures: 2, pathUnsatisfied: false))
        XCTAssertTrue(RideConnectionPolicy.showsOffline(consecutiveOfflineFailures: 1, pathUnsatisfied: true), "the phone itself reports no network")
    }

    func testOneMissedReadKeepsTheCountCurrentAndTwoDoNot() {
        let policy = RideConnectionPolicy.freshness
        // Evidence, then a read 15 s later that times out after 20 s: 35 s old.
        XCTAssertEqual(policy.classify(observedAt: now.addingTimeInterval(-35), relativeTo: now), .fresh)
        XCTAssertEqual(policy.classify(observedAt: now.addingTimeInterval(-45), relativeTo: now), .fresh)
        XCTAssertEqual(policy.classify(observedAt: now.addingTimeInterval(-46), relativeTo: now), .aging)
        // Silence is never hidden for long: the stale bound is the general one.
        XCTAssertEqual(policy.agingThrough, FreshnessPolicy.conservativeDefault.agingThrough)
        XCTAssertEqual(policy.classify(observedAt: now.addingTimeInterval(-121), relativeTo: now), .stale)
        XCTAssertEqual(policy.classify(observedAt: nil, relativeTo: now), .unknown)
    }

    func testTheVehicleListSurvivesAPassingFailureButNeverAnOldOne() {
        let recent = now.addingTimeInterval(-20)
        XCTAssertTrue(RideConnectionPolicy.keepsVehicleList(lastReadAt: recent, now: now, failureIsTransient: true))
        XCTAssertFalse(RideConnectionPolicy.keepsVehicleList(lastReadAt: recent, now: now, failureIsTransient: false), "a failure that will not pass withdraws the list")
        XCTAssertFalse(RideConnectionPolicy.keepsVehicleList(lastReadAt: now.addingTimeInterval(-31), now: now, failureIsTransient: true))
        XCTAssertFalse(RideConnectionPolicy.keepsVehicleList(lastReadAt: nil, now: now, failureIsTransient: true))
        XCTAssertFalse(RideConnectionPolicy.keepsVehicleList(lastReadAt: now.addingTimeInterval(5), now: now, failureIsTransient: true), "a clock that went backwards proves nothing")
    }
}
