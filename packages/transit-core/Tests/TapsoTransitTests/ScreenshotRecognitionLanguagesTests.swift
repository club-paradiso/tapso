import XCTest
@testable import TapsoTransit

final class ScreenshotRecognitionLanguagesTests: XCTestCase {
    func testKoreanAlwaysLeadsAndTheRidersLanguageIsAddedOnlyWhenItIsChineseOrJapanese() {
        XCTAssertEqual(JourneyLanguage.ko.screenshotRecognitionLanguages, ["ko-KR", "en-US"])
        XCTAssertEqual(JourneyLanguage.en.screenshotRecognitionLanguages, ["ko-KR", "en-US"])
        XCTAssertEqual(JourneyLanguage.zhHans.screenshotRecognitionLanguages, ["ko-KR", "zh-Hans", "en-US"])
        XCTAssertEqual(JourneyLanguage.ja.screenshotRecognitionLanguages, ["ko-KR", "ja-JP", "en-US"])
        for language in [JourneyLanguage.ko, .en, .zhHans, .ja] {
            XCTAssertEqual(language.screenshotRecognitionLanguages.first, "ko-KR", "stop names are Korean on every map app")
        }
    }
}
