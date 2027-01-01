import XCTest
@testable import Tapso

/// The live return screen has one official block and a separate full table.
final class ReturnScreenLayoutTests: XCTestCase {
    func testOneOfficialReturnBlock() {
        XCTAssertEqual(ReturnScreenLayout.sections(timetableOffered: true), [.handoff, .tonight, .timetable, .done])
    }

    func testNoDuplicateTAGORows() {
        XCTAssertFalse(ReturnScreenLayout.sections(timetableOffered: true).contains(.returnTrips))
    }

    func testWithoutAnOfficialTimetableThereIsNoTonightBlock() {
        // No city code (the sample ride): no official table to read tonight from.
        XCTAssertEqual(ReturnScreenLayout.sections(timetableOffered: false), [.handoff, .returnTrips, .done])
    }
}

extension ReturnScreenLayoutTests {
    func testChooserOffersOnlyProvidersWithAValidTarget() {
        for naver in [true, false] {
            for kakao in [true, false] {
                for apple in [true, false] {
                    let options = WalkMapChoice.options(naver: naver, kakao: kakao, apple: apple)
                    XCTAssertEqual(options.contains(.naver), naver)
                    XCTAssertEqual(options.contains(.kakao), kakao)
                    XCTAssertEqual(options.contains(.apple), apple)
                    XCTAssertEqual(Set(options).count, options.count)
                }
            }
        }
    }
}
