import XCTest
@testable import TapsoTransit

/// Search by Latin letters. The romanisation examples are the ones the notice
/// (국립국어원 고시 제2000-8호) itself gives, plus Jeju names checked by hand.
final class StopNameRomanizationTests: XCTestCase {
    func testTheNoticesOwnExamples() {
        // 제2장 (letters) and 제3장 제1항 (sound changes), as printed in the notice.
        XCTAssertEqual(StopNameRomanizer.pronounced("백마"), "baengma")
        // The notice writes 신문로 as "Sinmunno": ㄴ+ㄹ is "nn" in some compounds and "ll" in
        // others (신라 "Silla"), and only a dictionary tells which. The rule here is "ll"; the
        // letter-by-letter key ("sinmunro") is indexed as well, so neither spelling is promised.
        XCTAssertEqual(StopNameRomanizer.pronounced("신문로"), "sinmullo")
        XCTAssertEqual(StopNameRomanizer.plain("신문로"), "sinmunro")
        XCTAssertEqual(StopNameRomanizer.pronounced("종로"), "jongno")
        XCTAssertEqual(StopNameRomanizer.pronounced("왕십리"), "wangsimni")
        XCTAssertEqual(StopNameRomanizer.pronounced("별내"), "byeollae")
        XCTAssertEqual(StopNameRomanizer.pronounced("신라"), "silla")
        XCTAssertEqual(StopNameRomanizer.pronounced("구미"), "gumi")
        XCTAssertEqual(StopNameRomanizer.pronounced("영동"), "yeongdong")
        XCTAssertEqual(StopNameRomanizer.pronounced("백암"), "baegam")
        XCTAssertEqual(StopNameRomanizer.pronounced("옥천"), "okcheon")
        XCTAssertEqual(StopNameRomanizer.pronounced("합덕"), "hapdeok")
        XCTAssertEqual(StopNameRomanizer.pronounced("호법"), "hobeop")
        XCTAssertEqual(StopNameRomanizer.pronounced("월곶"), "wolgot")
        XCTAssertEqual(StopNameRomanizer.pronounced("벚꽃"), "beotkkot")
        XCTAssertEqual(StopNameRomanizer.pronounced("한밭"), "hanbat")
        XCTAssertEqual(StopNameRomanizer.pronounced("울릉"), "ulleung")
        XCTAssertEqual(StopNameRomanizer.pronounced("대관령"), "daegwallyeong")
    }

    func testJejuNamesAsSignsSpellThem() {
        XCTAssertEqual(StopNameRomanizer.pronounced("제주"), "jeju")
        XCTAssertEqual(StopNameRomanizer.pronounced("서귀포"), "seogwipo")
        XCTAssertEqual(StopNameRomanizer.pronounced("한라"), "halla")
        XCTAssertEqual(StopNameRomanizer.plain("한라"), "hanra")
        XCTAssertEqual(StopNameRomanizer.pronounced("성산"), "seongsan")
        XCTAssertEqual(StopNameRomanizer.pronounced("제주시청(아라방면)"), "jejusicheongarabangmyeon", "punctuation never matters")
        XCTAssertEqual(StopNameRomanizer.pronounced("365 종점"), "365jongjeom", "digits and Latin letters pass through")
    }

    /// SYNTHETIC catalog: invented stops, real words.
    private func index() -> DestinationSearchIndex {
        let names = ["합성기점", "한라병원", "제주국제공항", "제주시청", "한라대학교", "성산포항", "합성초등학교"]
        let stops = names.enumerated().map { JejuTransitCatalog.Stop(id: "SYN-\($0.offset)", name: $0.element, lat: nil, lng: nil) }
        return DestinationSearchIndex(catalog: JejuTransitCatalog(
            catalogVersion: "0123456789abcdef", generatedAt: "2026-12-02T00:00:00.000Z", stops: stops,
            routes: [.init(routeId: "SYN1", routeNo: "1", stops: Array(names.indices))]
        ))
    }

    func testARomanisedNameFindsItsStopInEitherSpelling() {
        let index = index()
        XCTAssertEqual(index.latinSearch("halla").map(\.name), ["한라대학교", "한라병원"])
        XCTAssertEqual(index.latinSearch("Hanra byeongwon").map(\.name), ["한라병원"], "letter-by-letter spelling, spaces ignored")
        XCTAssertEqual(index.latinSearch("jeju-sicheong").map(\.name), ["제주시청"])
        XCTAssertEqual(index.latinSearch("jeju").map(\.name), ["제주국제공항", "제주시청"])
        XCTAssertEqual(index.latinSearch("sicheong").map(\.name), ["제주시청"], "anywhere in the name")
    }

    func testAFacilityWordFindsTheKoreanTermAndNarrowsByTheRest() {
        let index = index()
        XCTAssertEqual(index.latinSearch("airport").map(\.name), ["제주국제공항"])
        XCTAssertEqual(index.latinSearch("Halla hospital").map(\.name), ["한라병원"])
        XCTAssertEqual(index.latinSearch("hospital jeju").map(\.name), [], "no hospital here has jeju in its name")
        XCTAssertEqual(index.latinSearch("elementary school").map(\.name), ["합성초등학교"], "the longer phrase wins over school")
        XCTAssertEqual(index.latinSearch("university").map(\.name), ["한라대학교"])
    }

    func testBoardingPlacesAnswerToLatinLettersToo() {
        let places = ["한라병원", "제주시청"].map { BoardingPlace(name: $0, stopIndexes: [0], routeCount: 1, latitude: nil, longitude: nil) }
        XCTAssertEqual(DestinationSearchIndex.filter(places, query: "halla").map(\.name), ["한라병원"])
        XCTAssertEqual(DestinationSearchIndex.filter(places, query: "ha").map(\.name), [], "two letters are not enough")
        XCTAssertEqual(DestinationSearchIndex.filter(places, query: "제주").map(\.name), ["제주시청"])
    }

    func testOnlyLatinQueriesOfThreeLettersOrMoreAreAnswered() {
        let index = index()
        XCTAssertEqual(index.latinSearch("je"), [])
        XCTAssertEqual(index.latinSearch("제주"), [], "Korean stays with the Korean search")
        XCTAssertEqual(index.latinSearch("济州"), [])
        XCTAssertEqual(index.latinSearch("   "), [])
        XCTAssertEqual(index.latinSearch("zzzz"), [])
    }

    // MARK: The committed catalog

    private func realIndex() throws -> DestinationSearchIndex {
        var url = URL(fileURLWithPath: #filePath)
        for _ in 0..<5 { url.deleteLastPathComponent() }
        let data = try Data(contentsOf: url.appendingPathComponent("services/api/data/jeju-transit-catalog.json"))
        return DestinationSearchIndex(catalog: try JSONDecoder().decode(JejuTransitCatalog.self, from: data))
    }

    func testEveryGlossaryTermOccursInTheCatalogAndEveryPlaceIsReachableByItsRomanisedName() throws {
        let index = try realIndex()
        for term in StopFacilityGlossary.terms {
            XCTAssertTrue(index.places.contains { $0.name.contains(term.korean) }, "\(term.korean) names no stop")
        }
        // The measure in the plan: every place with a Hangul name answers to its own romanised
        // name. The key is checked for every place; the search itself for every seventh
        // (a full pass is nine million string searches).
        var unreachable: [String] = []
        for (offset, place) in index.places.enumerated() {
            let key = StopNameRomanizer.pronounced(place.name)
            guard key.count >= 3, key.unicodeScalars.allSatisfy(\.isASCII) else { continue }
            if !index.latinKeys[offset].contains(key) { unreachable.append(place.name) }
            if offset % 7 == 0, !index.latinSearch(key, limit: .max).contains(place) { unreachable.append(place.name) }
        }
        XCTAssertEqual(unreachable, [])
        XCTAssertFalse(index.latinSearch("airport").isEmpty)
        XCTAssertTrue(index.latinSearch("jeju airport").allSatisfy { $0.name.contains("공항") })
    }
}
