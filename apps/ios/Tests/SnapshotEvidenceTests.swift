import UIKit
import UserNotifications
import SwiftUI
import XCTest
import TapsoTransit
@testable import Tapso

/// Renders every Product V2 screen and ride surface to PNG for visual review
/// against Figma. Runs only when `TAPSO_SNAPSHOT_DIR` is set (CI passes it as
/// `TEST_RUNNER_TAPSO_SNAPSHOT_DIR`); the language comes from `-testLanguage`.
///
/// These are evidence images, not pixel assertions. The Dynamic Island frames
/// are the island regions drawn inside a mock of the island's outline: iOS
/// draws the real outline, and only a device shows it exactly.
@MainActor
final class SnapshotEvidenceTests: XCTestCase {
    private func outputDirectory() throws -> URL {
        guard let path = ProcessInfo.processInfo.environment["TAPSO_SNAPSHOT_DIR"], !path.isEmpty else {
            throw XCTSkip("Set TAPSO_SNAPSHOT_DIR to render snapshot evidence")
        }
        let language = Locale.preferredLanguages.first.map { String($0.prefix(2)) } ?? "xx"
        let directory = URL(fileURLWithPath: path).appendingPathComponent(language)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory
    }

    // MARK: Screens

    func testReturnDeadlinesKeepTheirFullHeightAtAX5() throws {
        for row in returnRows + unknownReturnRows {
            let view = ReturnTripRow(row: row).environment(\.dynamicTypeSize, .accessibility5)
            let renderer = ImageRenderer(content: view)
            renderer.proposedSize = ProposedViewSize(width: 290, height: nil)
            let height = try XCTUnwrap(renderer.uiImage?.size.height)
            XCTAssertGreaterThan(height, 72)
            renderer.proposedSize = ProposedViewSize(width: 290, height: 72)
            let compressed = try XCTUnwrap(renderer.uiImage?.size.height)
            XCTAssertEqual(compressed, height, accuracy: 1, "The return row must grow in its scroll view")
        }
    }

    func testRenderScreens() throws {
        let directory = try outputDirectory()
        let library = sampleLibrary()
        let screens: [(String, AnyView)] = [
            ("01-home-first-run", AnyView(HomeContent(library: JourneyLibrary(), onSearch: {}, onDestination: { _ in }, onRideAgain: { _ in }, onToggleFavorite: { _ in }, onMapImport: {}, onSample: {}))),
            ("02-home-recent-favorites", AnyView(HomeContent(library: library, onSearch: {}, onDestination: { _ in }, onRideAgain: { _ in }, onToggleFavorite: { _ in }, onMapImport: {}, onSample: {}))),
            ("03-destination-search", AnyView(DestinationSearchContent(query: "", recentNames: library.recentDestinationNames, onChoose: { _ in }))),
            ("04-destination-results", AnyView(DestinationSearchContent(query: "제주", recentNames: [], onChoose: { _ in }))),
            ("04b-destination-place-lookup", AnyView(DestinationSearchContent(query: "동문시장", recentNames: [], onChoose: { _ in }))),
            ("05-route-select", AnyView(RouteSelectContent(destinationName: "관덕정", options: DemoCatalog.routeOptions(toDestinationNamed: "관덕정"), onChoose: { _ in }))),
            ("06-boarding-stop", AnyView(BoardingStopContent(route: DemoCatalog.outbound, destination: DemoCatalog.outbound.stops[8], onChoose: { _ in }))),
            ("07-map-import", AnyView(MapImportContent(place: nil, paste: AnyView(pastePlaceholder), onChooseDemo: { _ in }, onSearch: {}))),
            ("08-map-import-found", AnyView(MapImportContent(place: sharedPlace, demoMatches: ["제주시청(아라방면)"], paste: AnyView(pastePlaceholder), onChooseDemo: { _ in }, onSearch: {}))),
            ("08b-auto-start-guide", AnyView(AutoStartGuideContent(
                nudgeRows: [
                    StopNudgeRow(id: "a", routeNumber: "365", boardingStopName: "제주버스터미널", destinationStopName: "제주시청(아라방면)", isOn: true, isLive: true),
                    StopNudgeRow(id: "b", routeNumber: "202", boardingStopName: "합성 정류장", destinationStopName: "합성 도착", isOn: false, isLive: false),
                ],
                nudgeNeedsAlways: true,
                onOpenShortcuts: {}
            ))),
            ("09-check-searching", check(.evaluate(proposals: [], hasSearched: false))),
            ("10-check-proposed", check(.evaluate(proposals: DemoCatalog.proposals(for: .smooth, route: DemoCatalog.outbound), hasSearched: true))),
            ("11-check-similar-buses", check(.evaluate(proposals: DemoCatalog.proposals(for: .similarBuses, route: DemoCatalog.outbound), hasSearched: true))),
            // The rider picks from where the buses are (issue #80): position leads, and the plate is
            // drawn large only where two buses share a position. Plates are SYNTHETIC.
            ("11b-check-choose", check(.evaluate(proposals: [
                VehicleProposal(vehicleID: VehicleIdentifier(rawValue: "합성70자1111"), plate: "합성70자1111", stopsAway: nil, stopsPast: 1),
                VehicleProposal(vehicleID: VehicleIdentifier(rawValue: "합성70자2222"), plate: "합성70자2222", stopsAway: 2),
                VehicleProposal(vehicleID: VehicleIdentifier(rawValue: "합성70자3333"), plate: "합성70자3333", stopsAway: 2),
                VehicleProposal(vehicleID: VehicleIdentifier(rawValue: "합성70자4444"), plate: "합성70자4444", stopsAway: 5),
            ], hasSearched: true, suggestionsAllowed: false))),
            ("12-check-not-found", check(.evaluate(proposals: [], hasSearched: true))),
            // A route number never seen with a bus (route 900 on 2026-11-10): the bus may not show up here.
            ("12b-check-not-found-live-unobserved", check(.evaluate(proposals: [], hasSearched: true), liveNeverObserved: true)),
            ("13-ride-riding", ride(.active, 6)),
            ("13b-ride-live-keep-alive-off", ride(.active, 6, background: .liveForegroundOnly)),
            ("13c-ride-live-keep-alive-on", ride(.active, 6, background: .liveKeepAlive)),
            ("13d-ride-live-keep-alive-denied", ride(.active, 6, background: .liveForegroundOnly, keepAliveDenied: true)),
            ("14-ride-prepare", ride(.approachingDestination, 2)),
            ("15-ride-next-stop", ride(.nextStopIsDestination, 1)),
            ("16-ride-arrived", ride(.arrived, 0)),
            ("17-ride-passed", ride(.arrived, 0, passed: true, rescue: PassedStopRescue.advice(
                route: DemoCatalog.outbound, destinationSequence: 8, busSequence: 9, coordinatesAreSurveyed: false
            ))),
            ("18-ride-delayed", ride(.active, 4, freshness: .stale)),
            ("19-ride-vehicle-lost", ride(.vehicleTemporarilyLost, 4)),
            ("20-ride-offline", ride(.active, 4, offline: true)),
            ("21-ride-checking", ride(.nextStopIsDestination, 2)),
            ("22-ride-resumed", ride(.active, 5, resumed: true)),
            ("23-ride-live-activity-off", ride(.active, 6, liveActivityOff: true)),
            ("24-end-arrived", end(.arrived)),
            ("25-end-passed", end(.passedDestination)),
            ("26-map-import-outside-jeju", AnyView(MapImportContent(
                place: SharedPlace(source: .appleMaps, name: "합성 장소", coordinate: Coordinate(latitude: 37.5665, longitude: 126.9780)),
                paste: AnyView(pastePlaceholder), onChooseDemo: { _ in }, onSearch: {}
            ))),
            ("27-map-import-link-only", AnyView(MapImportContent(
                place: SharedPlace(source: .kakaoMap, unresolvedLink: "kakaomap://place?id=SynThetic"),
                paste: AnyView(pastePlaceholder), onChooseDemo: { _ in }, onSearch: {}
            ))),
            ("28-end-walk-to-place", AnyView(RideEndContent(
                outcome: RideOutcome(moment: .arrived, routeNumber: "202", destination: DemoCatalog.outbound.stops[8].stop, place: sharedPlace),
                naverAvailable: true,
                kakaoAvailable: true,
                handoffFailed: nil,
                onMap: { _ in },
                onDone: {},
                appleMapsAvailable: true
            ))),
            ("29-end-return-trip", AnyView(RideEndContent(
                outcome: RideOutcome(moment: .arrived, routeNumber: "202", destination: DemoCatalog.outbound.stops[8].stop),
                naverAvailable: true,
                kakaoAvailable: true,
                handoffFailed: nil,
                onMap: { _ in },
                onDone: {},
                returnService: .loaded(returnRows)
            ))),
            ("30-ride-passed-walk-back", ride(.arrived, 0, passed: true, rescue: walkBackAdvice, kakaoAvailable: true)),
            ("32-map-import-screenshot", screenshotImport(.idle)),
            ("33-screenshot-reading", screenshotImport(.reading)),
            ("34-screenshot-confirm", screenshotImport(.confirm(screenshotProposal(boarding: 2)))),
            ("35-screenshot-confirm-destination-only", screenshotImport(.confirm(screenshotProposal(boarding: nil)))),
            ("36-screenshot-choose", screenshotImport(.choose([screenshotProposal(boarding: 2), screenshotProposal(boarding: nil)]))),
            ("37-screenshot-failed", screenshotImport(.failed(.noStopMatch))),
            ("31-end-return-countdown", AnyView(RideEndContent(
                outcome: RideOutcome(moment: .arrived, routeNumber: "202", destination: DemoCatalog.outbound.stops[8].stop),
                naverAvailable: true,
                kakaoAvailable: true,
                handoffFailed: nil,
                onMap: { _ in },
                onDone: {},
                returnService: .loaded(returnRows),
                returnPin: { $0.route.routeId == "SYN-202-W" ? .pinned : .available }
            ))),
            ("38-catalog-search", AnyView(CatalogDestinationSearchContent(query: "", index: catalogIndex, recentNames: ["합성시청[동]"], generatedAt: "2026-10-03T00:00:00.000Z", onChoose: { _ in }))),
            ("39-catalog-results", AnyView(CatalogDestinationSearchContent(query: "합성", index: catalogIndex, recentNames: [], generatedAt: "2026-10-03T00:00:00.000Z", onChoose: { _ in }))),
            ("40-catalog-boarding", AnyView(CatalogBoardingContent(
                placeName: "합성대학교",
                places: catalogIndex.boardingPlaces(toward: catalogIndex.places.first { $0.name == "합성대학교" }!),
                query: "",
                recentNames: ["합성터미널"],
                onChoose: { _ in }
            ))),
            ("40a-catalog-boarding-nearby", AnyView(CatalogBoardingContent(
                placeName: "합성대학교",
                places: catalogIndex.boardingPlaces(toward: catalogIndex.places.first { $0.name == "합성대학교" }!),
                query: "",
                nearby: .found(Array(catalogIndex.boardingPlaces(toward: catalogIndex.places.first { $0.name == "합성대학교" }!).prefix(2))),
                walkMeters: Dictionary(uniqueKeysWithValues: zip(catalogIndex.boardingPlaces(toward: catalogIndex.places.first { $0.name == "합성대학교" }!).prefix(2).map(\.name), [180, 460])),
                onChoose: { _ in }
            ))),
            ("40b-catalog-trips", catalogTrips()),
            ("40c-transfer-trips", transferTrips()),
            // Home: the entry row before and after registering, and the last-bus card in each state. SYNTHETIC.
            ("47-home-entry", AnyView(VStack(spacing: 16) {
                HomeEntryRow(home: nil, onGo: {}, onSetup: {})
                HomeEntryRow(home: SavedHome(placeName: "합성집", savedAt: Self.homeNow), onGo: {}, onSetup: {})
            }.padding())),
            ("48-home-last-bus", AnyView(VStack(spacing: 16) {
                homeLastBus(.scheduled(Self.homeDeparture(70)), countdown: true)
                homeLastBus(.scheduled(Self.homeDeparture(70)), ambiguous: true, warning: HomeWarning(routeNo: "999", table: "23:40", fireAt: Self.homeNow.addingTimeInterval(40 * 60), leadMinutes: 30))
                homeLastBus(.departureTimePassed(Self.homeDeparture(-30)))
                homeLastBus(.tableOnly)
            }.padding())),
            ("41-stop-picker-fixed-destination", stopPickerWithFixedDestination()),
            ("42-timetable-today", AnyView(TimetableCard(routeNumber: "202", load: .loaded(timetable(Self.timetableToday)), onLoad: {}, onShowAll: { _ in }).padding())),
            ("43-timetable-unavailable", AnyView(TimetableCard(routeNumber: "999", load: .loaded(timetable(Self.timetableNone)), onLoad: {}, onShowAll: { _ in }).padding())),
            ("44-timetable-sheet", AnyView(TimetableSheetContent(view: timetable(Self.timetableToday)))),
            // NightGuard while the timetable download failed: it no longer waits for the table.
            ("45-timetable-failed-night-guard", AnyView(TimetableCard(routeNumber: "999", load: .failed(.providerUnavailable), nightGuard: nightGuard, onLoad: {}, onShowAll: { _ in }).padding())),
            // After a live ride: tonight's schedule above the last-bus rows TAGO cannot fill.
            ("46-end-return-tonight", AnyView(RideEndContent(
                outcome: RideOutcome(moment: .arrived, routeNumber: "999", destination: DemoCatalog.outbound.stops[8].stop),
                naverAvailable: true,
                kakaoAvailable: true,
                handoffFailed: nil,
                onMap: { _ in },
                onDone: {},
                returnService: .loaded(unknownReturnRows),
                tonight: AnyView(NightGuardSection(view: nightGuard, surface: TapsoColor.backgroundSecondary)),
                timetable: AnyView(TimetableCard(routeNumber: "999", load: .failed(.providerUnavailable), onLoad: {}, onShowAll: { _ in }))
            )))
        ]
        for (name, view) in screens {
            for scheme in [ColorScheme.light, .dark] {
                try render(in: directory, view, name: "\(name)-\(scheme == .light ? "light" : "dark")", width: 402, scheme: scheme)
            }
        }
        // High-risk fallbacks at the largest accessibility size. In particular
        // NightGuard must remain readable even if the full timetable failed.
        let recovery = [
            "04b-destination-place-lookup", "40a-catalog-boarding-nearby", "41-stop-picker-fixed-destination",
            "13b-ride-live-keep-alive-off", "13c-ride-live-keep-alive-on", "13d-ride-live-keep-alive-denied",
            "18-ride-delayed", "19-ride-vehicle-lost", "20-ride-offline", "22-ride-resumed",
            "25-end-passed", "28-end-walk-to-place", "29-end-return-trip", "46-end-return-tonight",
            "48-home-last-bus"
        ]
        let fallbacks = screens.filter { recovery.contains($0.0) }
        XCTAssertEqual(Set(fallbacks.map { $0.0 }), Set(recovery))
        for (name, view) in fallbacks {
            try render(in: directory, view, name: "\(name)-390-light-ax5", width: 390, scheme: .light, typeSize: .accessibility5)
            try render(in: directory, view, name: "\(name)-393-dark-ax5", width: 393, scheme: .dark, typeSize: .accessibility5)
        }
        // Device widths and large text for the screens that carry the most.
        let critical = [
            "02-home-recent-favorites", "13-ride-riding", "15-ride-next-stop",
            "10-check-proposed", "11b-check-choose", "40b-catalog-trips", "40c-transfer-trips"
        ]
        let focused = screens.filter { critical.contains($0.0) }
        XCTAssertEqual(Set(focused.map { $0.0 }), Set(critical), "A field-test screen is missing from the width matrix")
        for (name, view) in focused {
            try render(in: directory, view, name: "\(name)-375-se", width: 375, scheme: .light)
            try render(in: directory, view, name: "\(name)-440-promax", width: 440, scheme: .light)
            try render(in: directory, view, name: "\(name)-ax3", width: 402, scheme: .light, typeSize: .accessibility3)
            if name.hasPrefix("10-") || name.hasPrefix("11b-") {
                try render(in: directory, view, name: "\(name)-320-ax5", width: 320, scheme: .light, typeSize: .accessibility5)
            }
            try render(in: directory, view, name: "\(name)-ax5-dark", width: 390, scheme: .dark, typeSize: .accessibility5)
            // Portrait content widths for the field phones. Keep the original 390 pt
            // AX5 dark frame above. These are intrinsic heights, without system chrome.
            for width: CGFloat in [390, 393] {
                for scheme in [ColorScheme.light, .dark] {
                    let frame = "\(name)-\(Int(width))-\(scheme == .light ? "light" : "dark")"
                    try render(in: directory, view, name: frame, width: width, scheme: scheme)
                    if width != 390 || scheme != .dark {
                        try render(in: directory, view, name: "\(frame)-ax5", width: width, scheme: scheme, typeSize: .accessibility5)
                    }
                }
            }
        }
    }

    // MARK: Brand

    /// The visual wordmark on Home: the release build's Home, the Debug/demo Home with its chip,
    /// at the compact width and at a large accessibility size. Evidence that the macron on Ō is
    /// drawn, nothing clips, and the mark never breaks across lines (release gate "Brand integrity").
    func testRenderBrandWordmark() throws {
        let directory = try outputDirectory()
        let release = AnyView(HomeContent(library: JourneyLibrary(), onSearch: {}, onDestination: { _ in }, onRideAgain: { _ in }, onToggleFavorite: { _ in }, onMapImport: {}, onSample: {}, showsDemo: false))
        let demo = AnyView(HomeContent(library: JourneyLibrary(), onSearch: {}, onDestination: { _ in }, onRideAgain: { _ in }, onToggleFavorite: { _ in }, onMapImport: {}, onSample: {}, showsDemo: true))
        try render(in: directory, release, name: "00-brand-home-release-402", width: 402, scheme: .light)
        try render(in: directory, demo, name: "00-brand-home-demo-402", width: 402, scheme: .light)
        try render(in: directory, demo, name: "00-brand-home-demo-320", width: 320, scheme: .light)
        try render(in: directory, demo, name: "00-brand-home-demo-ax5", width: 402, scheme: .light, typeSize: .accessibility5)
        try render(in: directory, AnyView(BrandWordmark().padding()), name: "00-brand-wordmark", width: 240, scheme: .dark)
    }

    // MARK: Live Activity and Dynamic Island

    func testRenderRideSurfaces() throws {
        let directory = try outputDirectory()
        let states: [(String, TapsoActivityAttributes.ContentState, Bool)] = [
            ("riding", state(.active, 6), false),
            ("prepare", state(.approachingDestination, 2), false),
            ("next-stop", state(.nextStopIsDestination, 1), false),
            ("arrived", state(.arrived, 0), false),
            ("passed", state(.arrived, 0, passed: true), false),
            ("delayed", state(.active, 4, freshness: .aging), false),
            ("vehicle-lost", state(.vehicleTemporarilyLost, 4), false),
            ("offline", state(.active, 4, offline: true), false),
            ("checking", state(.nextStopIsDestination, 2), false),
            // Fresh next-stop content past its stale date (app suspended): every surface shows delayed.
            ("next-stop-stale", state(.nextStopIsDestination, 1), true),
            ("pre-boarding", state(.active, 11), false),
            ("pre-boarding-stale", state(.active, 11), true),
            ("estimated-boarding", state(.active, 11, estimated: true), false)
        ]
        for (name, state, isStale) in states {
            try render(in: directory,
                AnyView(LockScreenRideView(attributes: attributes, state: state, isStale: isStale, drawsBackground: true)
                    .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))),
                name: "la-lockscreen-\(name)", width: 370, scheme: .dark, background: .black
            )
            try render(in: directory, AnyView(IslandCompactMock(attributes: attributes, state: state, isStale: isStale)), name: "di-compact-\(name)", width: 300, scheme: .dark, background: .white)
            try render(in: directory, AnyView(IslandMinimalMock(attributes: attributes, state: state, isStale: isStale)), name: "di-minimal-\(name)", width: 60, scheme: .dark, background: .white)
            try render(in: directory, AnyView(IslandExpandedMock(attributes: attributes, state: state, isStale: isStale)), name: "di-expanded-\(name)", width: 380, scheme: .dark, background: .white)
        }
        // Large text and the states the board lacked (V5 D2): the Lock Screen at AX5 drops what does
        // not fit inside the system's 160 points instead of being cut; waiting and an estimate are
        // drawn on the Lock Screen too. The surface draws its own basalt, so light and dark match.
        let extra: [(String, TapsoActivityAttributes.ContentState)] = [
            ("waiting", state(.active, 11)),
            ("estimated", state(.active, 6, estimated: true)),
        ]
        for (name, state) in extra {
            try render(in: directory,
                AnyView(LockScreenRideView(attributes: attributes, state: state, drawsBackground: true)
                    .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))),
                name: "la-lockscreen-\(name)", width: 370, scheme: .dark, background: .black
            )
        }
        for (name, state, isStale) in states + extra.map({ ($0.0, $0.1, false) }) {
            for scheme in [ColorScheme.dark, .light] {
                try render(in: directory,
                    AnyView(LockScreenRideView(attributes: attributes, state: state, isStale: isStale, drawsBackground: true)
                        .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))),
                    name: "la-lockscreen-\(name)-ax5-\(scheme == .light ? "light" : "dark")", width: 370, scheme: scheme, typeSize: .accessibility5, background: .black
                )
            }
        }
        // V3 coexistence evidence: the minimal circle at every count the gate names, and beside a
        // Now Playing mock (music owns the compact pair; TAPSO is the circle on its right).
        for (name, state) in [
            ("v3-18", self.state(.active, 18)), ("v3-12", self.state(.active, 12)), ("v3-8", self.state(.active, 8)),
            ("v3-2", self.state(.approachingDestination, 2)), ("v3-1", self.state(.nextStopIsDestination, 1)),
            ("v3-arrival", self.state(.arrived, 0)), ("v3-estimated", self.state(.active, 8, estimated: true)),
            ("v3-rechecking", self.state(.active, 8, freshness: .aging)), ("v3-lost", self.state(.vehicleTemporarilyLost, 8)),
        ] {
            try render(in: directory, AnyView(IslandMinimalMock(attributes: attributes, state: state, isStale: false)), name: "di-minimal-\(name)", width: 60, scheme: .dark, background: .white)
            try render(in: directory, AnyView(MusicCoexistenceMock(attributes: attributes, state: state)), name: "di-music-\(name)", width: 360, scheme: .dark, background: .white)
        }
        // "돌아갈 시간": counting down, then past the time to be at the stop. The timer runs from now.
        let countdown = TapsoReturnAttributes.ContentState(startedAt: Date(), beAtStopBy: Date().addingTimeInterval(83 * 60))
        for (name, isStale) in [("return-countdown", false), ("return-late", true)] {
            try render(in: directory,
                AnyView(ReturnLockScreenView(attributes: returnAttributes, state: countdown, isStale: isStale, drawsBackground: true)
                    .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))),
                name: "la-lockscreen-\(name)", width: 370, scheme: .dark, background: .black
            )
            try render(in: directory, AnyView(ReturnIslandCompactMock(attributes: returnAttributes, state: countdown, isStale: isStale)), name: "di-compact-\(name)", width: 300, scheme: .dark, background: .white)
            try render(in: directory, AnyView(ReturnIslandMinimal(isStale: isStale).frame(width: 37, height: 37).background(Color.black, in: Circle()).padding(10)), name: "di-minimal-\(name)", width: 60, scheme: .dark, background: .white)
            try render(in: directory, AnyView(ReturnIslandExpandedMock(attributes: returnAttributes, state: countdown, isStale: isStale)), name: "di-expanded-\(name)", width: 380, scheme: .dark, background: .white)
        }
    }

    /// SYNTHETIC: the way back as the end screen would pin it.
    private let returnAttributes = TapsoReturnAttributes(
        routeID: "SYN-202-E",
        routeNumber: "202",
        startStopName: "협재",
        endStopName: "제주버스터미널",
        beAtStopByText: "21:40",
        lastDeparture: "21:50"
    )

    // MARK: Builders

    private let attributes = TapsoActivityAttributes(
        routeNumber: "365",
        routeID: "demo-route-365-outbound",
        boardingStopName: "제주버스터미널",
        destinationName: "제주시청(아라방면)",
        totalStops: 8,
        // The plate of the bus the sample check proposes, so check, ride and surfaces agree.
        vehiclePlate: DemoCatalog.proposals(for: .smooth, route: DemoCatalog.outbound)[0].maskedPlate
    )

    /// SYNTHETIC: a small catalog in the real shape (two directions of 202, two branches of 202-1).
    private var catalogIndex: DestinationSearchIndex {
        let names = ["합성터미널", "합성시청[동]", "합성시청[서]", "합성대학교", "합성공항", "합성마을"]
        let stops = names.enumerated().map { index, name in
            JejuTransitCatalog.Stop(id: "SYN-\(index)", name: name, lat: 33.45 + Double(index) / 500, lng: 126.5 + Double(index) / 500)
        }
        return DestinationSearchIndex(catalog: JejuTransitCatalog(
            catalogVersion: "0123456789abcdef",
            generatedAt: "2026-10-03T00:00:00.000Z",
            stops: stops,
            routes: [
                .init(routeId: "SYN202A", routeNo: "202", start: "합성터미널", end: "합성대학교", stops: [0, 1, 3]),
                .init(routeId: "SYN202B", routeNo: "202", start: "합성대학교", end: "합성터미널", stops: [3, 2, 0]),
                .init(routeId: "SYN2021", routeNo: "202-1", start: "합성터미널", end: "합성대학교", stops: [0, 4, 3]),
                .init(routeId: "SYN2021X", routeNo: "202-1", start: "합성터미널", end: "합성대학교", stops: [0, 5, 3]),
                // One stop list under two route IDs, as the provider lists some routes.
                .init(routeId: "SYN510A", routeNo: "510", start: "합성공항", end: "합성대학교", stops: [4, 3]),
                .init(routeId: "SYN510B", routeNo: "510", start: "합성공항", end: "합성대학교", stops: [4, 3]),
            ]
        ))
    }

    private static let homeNow = Date(timeIntervalSince1970: 1_800_000_000)

    private static func homeDeparture(_ minutes: Int) -> HomeLastBus.Departure {
        .init(direction: "합성시내→합성집", table: minutes > 0 ? "23:40" : "22:00", at: "합성기점", date: homeNow.addingTimeInterval(TimeInterval(minutes) * 60))
    }

    private func homeLastBus(_ advice: HomeLastBus.Advice, ambiguous: Bool = false, warning: HomeWarning? = nil, countdown: Bool = false) -> some View {
        HomeLastBusCard(
            rows: [HomeLastBus(routeNo: "999", advice: advice, directionAmbiguous: ambiguous, asOf: "2026-11-01")],
            loading: false, warning: warning, countdownAvailable: countdown, now: Self.homeNow,
            onWarn: { _ in }, onCancelWarning: {}, onCountdown: { _ in }
        )
    }

    /// Boarding-first trips with live arrivals of every kind.
    private func catalogTrips() -> AnyView {
        let index = catalogIndex
        let destination = index.places.first { $0.name == "합성대학교" }!
        let boarding = index.boardingPlaces(toward: destination).first { $0.name == "합성터미널" }!
        let trips = index.trips(from: boarding, to: destination)
        var arrivals: [String: TripArrival] = [:]
        for (offset, trip) in trips.enumerated() {
            arrivals[trip.id] = [TripArrival.approaching(TripApproach(stopsAway: 3, metersAway: 1_400)), .noneNearby, .notChecked, .approaching(TripApproach(stopsAway: 0, metersAway: 0))][offset % 4]
        }
        return AnyView(CatalogTripsContent(
            boardingName: boarding.name, placeName: destination.name,
            trips: trips, arrivals: arrivals, readAt: Date(),
            // As after "내 근처": the road each trip rides, and the walk to the stop.
            rideMeters: Dictionary(uniqueKeysWithValues: trips.compactMap { trip in index.rideMeters(of: trip).map { (trip.id, $0) } }),
            walkMeters: 240,
            // The provider's estimate for the first two variants: beside the position, in its own grey line.
            estimateRows: trips.prefix(2).enumerated().map { offset, trip in
                TransitAPIArrival(routeId: trip.route.routeId, routeNo: trip.route.routeNo, stopsAway: 3 + offset * 9, providerEstimateSeconds: offset == 0 ? 250 : 1_480)
            },
            estimatesReceivedAt: Date(),
            onChoose: { _ in }
        ))
    }

    /// 합성마을 → 합성시청: no single bus, one change at 합성대학교 (202-1 then 202).
    private func transferTrips() -> AnyView {
        let index = catalogIndex
        let destination = index.places.first { $0.name == "합성시청" }!
        let origin = index.originPlaces().first { $0.name == "합성마을" }!
        return AnyView(TransferTripsContent(
            boardingName: origin.name, placeName: destination.name,
            search: .found(index.transferTrips(from: origin, to: destination)), onChoose: { _ in }
        ))
    }

    private func stopPickerWithFixedDestination() -> AnyView {
        let index = catalogIndex
        let route = index.catalog.routes[0]
        let transitRoute = index.transitRoute(route)
        let stops = LiveRouteStops(apiRoute: index.catalog.apiRoute(route), route: transitRoute, coordinatesAreSurveyed: true, topology: "linear")
        return AnyView(LiveStopPickerContent(
            stops: stops,
            onChoose: { _, _ in },
            fixedDestination: transitRoute.routeStop(sequence: 3),
            timetable: AnyView(TimetableCard(routeNumber: "202", load: .loaded(timetable(Self.timetableToday)), onLoad: {}, onShowAll: { _ in }))
        ))
    }

    /// SYNTHETIC NightGuard answer (the transit-core test payload, invented places and
    /// times) without a validUntil, so it is current whenever the snapshot is rendered.
    private var nightGuard: TransitAPINightGuard {
        let json = Self.nightGuardPayload.replacingOccurrences(of: #""validUntil":"2026-11-13T14:01:00.000Z""#, with: #""validUntil":null"#)
        return try! JSONDecoder().decode(TransitAPINightGuardResponse.self, from: Data(json.utf8)).item
    }

    private static let nightGuardPayload = #"""
{"item":{"schemaVersion":"tapso-night-guard-v1","routeNo":"999","label":"OFFICIAL_DATED","evaluatedAt":"2026-11-13T13:30:00.000Z","localDate":"2026-11-13","localTime":"22:30","asOf":"2026-11-01","freshness":"fresh","validUntil":"2026-11-13T14:01:00.000Z","entries":[{"direction":"합성A→합성B","scheduleId":"SYN","serviceDate":"2026-11-13","dayType":"weekday","dayLabel":"평일","applicability":"applies","measuredAt":{"kind":"trip_start"},"claimsOperating":false,"status":"before_first_departure","evidence":"OFFICIAL_DATED","next":{"table":"23:00","clock":"23:00","date":"2026-11-13","at":"합성A","minutesFromNow":30},"last":{"table":"24:10","clock":"00:10","date":"2026-11-14","at":"합성A","minutesFromNow":100},"laterConditional":[],"reasons":["measured_from_trip_start","scheduled_not_observed"]},{"direction":"합성B→합성A","scheduleId":"SYN","serviceDate":"2026-11-13","dayType":"weekday","dayLabel":"평일","applicability":"applies","measuredAt":{"kind":"trip_start"},"claimsOperating":false,"status":"last_scheduled_departed","evidence":"OFFICIAL_DATED","next":null,"last":{"table":"22:00","clock":"22:00","date":"2026-11-13","at":"합성A","minutesFromNow":-30},"laterConditional":[],"reasons":["measured_from_trip_start","bus_may_run_late"]}],"reasons":[]}}
"""#

    private func timetable(_ json: String) -> TransitAPITimetable {
        try! JSONDecoder().decode(TransitAPITimetable.self, from: Data(json.utf8))
    }

    /// SYNTHETIC timetable views in the server's shape (`fixtures/journey/timetable-views-v1.json` has the real ones).
    private static let timetableToday = #"""
    {"routeNo":"202","status":"available","label":"OFFICIAL_DATED","asOf":"2026-10-03","freshness":"fresh","date":"2026-10-07",
     "serviceDay":{"date":"2026-10-07","weekday":"wed","publicHoliday":null,"calendarCovered":true},
     "today":[{"direction":"합성터미널→합성대학교","first":{"time":"05:50","from":"합성터미널"},"last":{"time":"22:40","from":"합성터미널"},"dayLabel":"평일","applicability":"applies"},
              {"direction":"합성대학교→합성터미널","first":{"time":"06:05","from":"합성대학교"},"last":{"time":"24:10","from":"합성대학교"},"dayLabel":"평일","applicability":"applies"}],
     "services":[{"direction":"합성터미널→합성대학교","dayType":"weekday","dayLabel":"평일","applicability":"applies","effectiveFrom":"2026-06-24","inEffect":true,"status":"ok",
       "timepoints":["합성터미널","합성시청","합성대학교"],
       "trips":[{"routeNumber":"202","times":["05:50","06:02","06:20"],"firstTime":"05:50"},{"routeNumber":"202","times":["06:30","06:42","07:00"],"firstTime":"06:30"},
                {"routeNumber":"202","times":["22:40","22:52","23:10"],"firstTime":"22:40"},{"routeNumber":"202","times":["23:20","23:32","23:50"],"firstTime":"23:20","conditions":["11,12,1,2월 막차"]}],
       "first":{"time":"05:50","from":"합성터미널"},"last":{"time":"22:40","from":"합성터미널"},
       "laterConditional":[{"time":"23:20","from":"합성터미널","conditions":["11,12,1,2월 막차"]}],"hasConditionalTrips":true}]}
    """#

    private static let timetableNone = #"""
    {"routeNo":"999","status":"not_published","label":"OFFICIAL_DATED","asOf":"2026-10-03","freshness":"fresh","date":"2026-10-07",
     "serviceDay":{"date":"2026-10-07","weekday":"wed","publicHoliday":null,"calendarCovered":true},"today":[],"services":[]}
    """#

    /// SYNTHETIC: a demo route's stops standing in for a verified screenshot result.
    private func screenshotProposal(boarding: Int?) -> RouteImportProposal {
        let route = DemoCatalog.outbound
        return RouteImportProposal(
            route: route,
            boarding: boarding.map { route.stops[$0] },
            destination: route.stops[8],
            evidence: boarding == nil ? .destinationOnly : .orderedStops(count: 3),
            score: 90,
            numberWasCorrected: false,
            weakestStopSimilarity: 1
        )
    }

    private func screenshotImport(_ state: ScreenshotImportState) -> AnyView {
        let hasResult: Bool = switch state {
        case .confirm, .choose: true
        case .idle, .reading, .failed: false
        }
        return AnyView(MapImportContent(
            place: nil,
            screenshot: AnyView(ScreenshotImportContent(state: state, picker: AnyView(pickerPlaceholder(prominent: true)), anotherPicker: AnyView(pickerPlaceholder(prominent: false)))),
            showsOtherWays: !hasResult,
            paste: AnyView(pastePlaceholder),
            onChooseDemo: { _ in },
            onSearch: {}
        ))
    }

    /// The system PasteButton cannot render here; this mirrors its mint tint in the app.
    private var pastePlaceholder: some View {
        Label("Paste", systemImage: "doc.on.clipboard")
            .buttonStyleLike()
    }

    /// The PhotosPicker labels as the app draws them (`ScreenshotImportSection.pickerButton`).
    private func pickerPlaceholder(prominent: Bool) -> some View {
        Label(prominent ? "mapImport.shot.action" : "mapImport.shot.another", systemImage: "photo.on.rectangle")
            .font(.headline)
            .foregroundStyle(prominent ? TapsoColor.onAction : TapsoColor.textPrimary)
            .frame(maxWidth: .infinity, minHeight: TapsoSize.primaryButtonHeight - (prominent ? 0 : 8))
            .background(prominent ? TapsoColor.action : TapsoColor.backgroundSecondary, in: RoundedRectangle(cornerRadius: TapsoRadius.md, style: .continuous))
    }

    private func sampleLibrary() -> JourneyLibrary {
        var library = JourneyLibrary()
        let route = DemoCatalog.outbound
        let date = DemoFixtures.referenceDate
        let favorite = SavedJourney(route: route, boarding: route.stops[0].stop, destination: route.stops[4].stop, at: date)
        library.recordRide(favorite, at: date)
        library.toggleFavorite(id: favorite.id)
        library.recordRide(SavedJourney(route: route, boarding: route.stops[0].stop, destination: route.stops[8].stop, at: date), at: date.addingTimeInterval(60))
        return library
    }

    private func check(_ check: VehicleCheck, liveNeverObserved: Bool = false) -> AnyView {
        AnyView(VehicleCheckContent(
            check: check,
            routeNumber: "365",
            boardingName: "제주버스터미널",
            destinationName: "제주시청(아라방면)",
            isLive: liveNeverObserved,
            liveNeverObserved: liveNeverObserved,
            onConfirm: { _ in },
            onReject: { _ in }
        ))
    }

    private func ride(
        _ phase: JourneyState,
        _ remaining: Int,
        freshness: DataFreshness = .fresh,
        passed: Bool = false,
        offline: Bool = false,
        resumed: Bool = false,
        liveActivityOff: Bool = false,
        rescue: PassedStopAdvice? = nil,
        kakaoAvailable: Bool = false,
        background: RideSnapshot.BackgroundUpdates = .demo,
        keepAliveDenied: Bool = false
    ) -> AnyView {
        let guidance = RideGuidancePolicy.guidance(for: RideSignal(
            phase: phase, remainingStops: remaining, freshness: freshness, destinationPassed: passed, isOffline: offline
        ))
        let names = DemoCatalog.outbound.stops.map(\.stop.name)
        let current = max(0, 8 - remaining)
        return AnyView(RideContent(
            snapshot: RideSnapshot(
                guidance: guidance,
                routeNumber: "365",
                destinationName: names[8],
                remainingStops: remaining,
                totalStops: 8,
                currentStopName: names[min(current, 8)],
                upcomingStops: current < 8 ? Array(names[(current + 1)...8]) : [],
                plate: attributes.vehiclePlate,
                liveActivityUnavailable: liveActivityOff,
                resumed: resumed,
                rescue: rescue,
                kakaoAvailable: kakaoAvailable,
                backgroundUpdates: background,
                keepAliveDenied: keepAliveDenied
            ),
            onFinish: {},
            onMapSearch: { _ in },
            onDismissResume: {}
        ))
    }

    /// SYNTHETIC: a place as KakaoMap's share text would describe it (`MAP_HANDOFF_V3.md`).
    private var sharedPlace: SharedPlace {
        SharedPlace(
            source: .kakaoMap,
            name: "협재해수욕장",
            address: "제주특별자치도 제주시 한림읍 협재리 2497-1",
            coordinate: Coordinate(latitude: 33.3940, longitude: 126.2397)
        )
    }

    /// SYNTHETIC: a passed stop whose next stop is 440 m from the destination in a straight
    /// line, as surveyed coordinates would measure it. The demo's own coordinates are never measured.
    private var walkBackAdvice: PassedStopAdvice {
        let exit = DemoCatalog.outbound.stops[9]
        return PassedStopAdvice(
            exitStop: exit,
            straightLineMeters: 440,
            plan: Rescue.plan(RescueInput(kind: .passedDestination, nextStopName: exit.stop.name, walkBackMeters: 440))
        )
    }

    /// SYNTHETIC: two variants of a route number at 21:30 on a weekday in Jeju.
    private var returnRows: [ReturnServiceRow] {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = LastBus.timeZone
        let evening = calendar.date(from: DateComponents(year: 2026, month: 10, day: 1, hour: 21, minute: 30))!
        let way = TransitAPIRoute(routeId: "SYN-202-W", routeNumber: "202", startStopName: "제주버스터미널", endStopName: "협재")
        let back = TransitAPIRoute(routeId: "SYN-202-E", routeNumber: "202", startStopName: "협재", endStopName: "제주버스터미널")
        return [
            ReturnServiceRow(
                route: way,
                advice: LastBus.advice(for: TransitAPIRouteServiceHours(routeId: way.routeId, firstDeparture: "06:00", lastDeparture: "22:30", headwayMinutes: .init(weekday: 30)), now: evening),
                ridden: true
            ),
            ReturnServiceRow(
                route: back,
                advice: LastBus.advice(for: TransitAPIRouteServiceHours(routeId: back.routeId, firstDeparture: "06:10", lastDeparture: "21:50", headwayMinutes: .init(weekday: 30)), now: evening),
                ridden: false
            ),
        ]
    }

    /// SYNTHETIC: the common Jeju case, route info without a last bus (system audit F-03).
    private var unknownReturnRows: [ReturnServiceRow] {
        let way = TransitAPIRoute(routeId: "SYN-999-W", routeNumber: "999", startStopName: "합성A", endStopName: "합성B")
        let back = TransitAPIRoute(routeId: "SYN-999-E", routeNumber: "999", startStopName: "합성B", endStopName: "합성A")
        let evening = Date(timeIntervalSince1970: 1_794_576_600) // 2026-11-13 22:30 KST
        return [
            ReturnServiceRow(route: way, advice: LastBus.advice(for: nil, now: evening), ridden: true),
            ReturnServiceRow(route: back, advice: LastBus.advice(for: nil, now: evening), ridden: false),
        ]
    }

    private func end(_ moment: RideMoment) -> AnyView {
        AnyView(RideEndContent(
            outcome: RideOutcome(moment: moment, routeNumber: "365", destination: DemoCatalog.outbound.stops[8].stop),
            naverAvailable: true,
            kakaoAvailable: false,
            handoffFailed: nil,
            onMap: { _ in },
            onDone: {}
        ))
    }

    private func state(
        _ phase: JourneyState,
        _ remaining: Int,
        freshness: DataFreshness = .fresh,
        passed: Bool = false,
        offline: Bool = false,
        estimated: Bool = false
    ) -> TapsoActivityAttributes.ContentState {
        TapsoActivityAttributes.ContentState(
            phase: phase,
            currentStopName: "동문로터리",
            // Past the stop, the ride names where to get off (`PassedStopRescue`).
            nextStopName: passed ? "국립제주박물관" : "제주여자상업고등학교",
            remainingStops: remaining,
            freshness: freshness,
            updatedAt: DemoFixtures.referenceDate,
            destinationPassed: passed,
            isOffline: offline,
            isEstimated: estimated
        )
    }

    private func render(
        in directory: URL,
        _ view: AnyView,
        name: String,
        width: CGFloat,
        scheme: ColorScheme,
        typeSize: DynamicTypeSize = .large,
        background: Color? = nil
    ) throws {
        let content = view
            .frame(width: width)
            .background(background ?? TapsoColor.backgroundPrimary)
            .environment(\.colorScheme, scheme)
            .environment(\.dynamicTypeSize, typeSize)
        // ImageRenderer substitutes a yellow prohibited sign for UIKit views.
        // These scenarios contain a Menu, Toggle, progress spinner or Picker.
        let hosted = ["08b", "13b", "13c", "13d", "28", "29", "31", "33", "44", "46"]
        if hosted.contains(where: { name.hasPrefix($0 + "-") }) {
            let png = try renderSystemControls(content, name: name, width: width, scheme: scheme)
            try png.write(to: directory.appendingPathComponent("\(name).png"))
            return
        }
        let renderer = ImageRenderer(content: content)
        renderer.scale = 2
        renderer.proposedSize = ProposedViewSize(width: width, height: nil)
        let data = try XCTUnwrap(renderer.uiImage?.pngData(), "\(name) rendered")
        try data.write(to: directory.appendingPathComponent("\(name).png"))
    }

    private func renderSystemControls(_ content: some View, name: String, width: CGFloat, scheme: ColorScheme) throws -> Data {
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let controller = UIHostingController(rootView: content)
        controller.safeAreaRegions = []
        controller.overrideUserInterfaceStyle = scheme == .dark ? .dark : .light
        let size = controller.sizeThatFits(in: CGSize(width: width, height: 10_000))
        XCTAssertGreaterThan(size.height, 0)
        XCTAssertLessThan(size.height, 10_000)
        var bounds = CGRect(x: 0, y: 0, width: width, height: ceil(size.height))
        // A 3,532 pt AX5 view on a 3× display can exceed the backing surface
        // supported by drawHierarchy. Keep the same full layout, but scroll
        // it through a bounded viewport and draw every slice at the same scale.
        let viewport = CGRect(x: 0, y: 0, width: width, height: min(800, bounds.height))
        let window = UIWindow(windowScene: scene)
        let host = UIViewController()
        host.overrideUserInterfaceStyle = controller.overrideUserInterfaceStyle
        window.frame = viewport
        window.rootViewController = host
        host.addChild(controller)
        controller.view.frame = bounds
        host.view.addSubview(controller.view)
        controller.didMove(toParent: host)
        host.view.clipsToBounds = true
        window.isHidden = false
        defer {
            window.isHidden = true
            window.rootViewController = nil
        }
        window.layoutIfNeeded()
        // The attached scene can change font metrics and menu layout. Capture
        // the final intrinsic height, including the last button in long views.
        let attached = controller.sizeThatFits(in: CGSize(width: width, height: 10_000))
        XCTAssertGreaterThan(attached.height, 0)
        XCTAssertLessThan(attached.height, 10_000)
        bounds.size.height = ceil(attached.height)
        controller.view.frame = bounds
        controller.view.layoutIfNeeded()
        let format = UIGraphicsImageRendererFormat()
        format.scale = 2
        let image = UIGraphicsImageRenderer(bounds: bounds, format: format).image { _ in
            var y: CGFloat = 0
            while y < bounds.height {
                autoreleasepool {
                    controller.view.frame.origin.y = -y
                    host.view.layoutIfNeeded()
                    let tile = UIGraphicsImageRenderer(bounds: viewport, format: format).image { _ in
                        let complete = host.view.drawHierarchy(in: viewport, afterScreenUpdates: true)
                        XCTAssertTrue(complete, "Incomplete system control snapshot \(name) at \(y)")
                    }
                    tile.draw(at: CGPoint(x: 0, y: y))
                }
                y += viewport.height
            }
        }
        return try XCTUnwrap(image.pngData())
    }
}

private extension View {
    /// The app's PasteButton: `.tint(TapsoColor.systemControl)`, large, rounded (`MapImportView`).
    func buttonStyleLike() -> some View {
        font(.headline)
            .foregroundStyle(.white)
            .frame(maxWidth: .infinity, minHeight: 50)
            .background(TapsoColor.systemControl, in: RoundedRectangle(cornerRadius: TapsoRadius.md, style: .continuous))
    }
}

/// The compact island: leading and trailing either side of the camera cut-out.
private struct ReturnIslandCompactMock: View {
    let attributes: TapsoReturnAttributes
    let state: TapsoReturnAttributes.ContentState
    let isStale: Bool

    var body: some View {
        HStack(spacing: 0) {
            ReturnIslandCompactLeading(attributes: attributes, isStale: isStale)
                .padding(.leading, 10)
            Spacer(minLength: 126)
            ReturnIslandCompactTrailing(state: state, isStale: isStale)
                .padding(.trailing, 10)
        }
        .frame(height: 37)
        .background(Color.black, in: Capsule())
        .padding(12)
    }
}

private struct ReturnIslandExpandedMock: View {
    let attributes: TapsoReturnAttributes
    let state: TapsoReturnAttributes.ContentState
    let isStale: Bool

    var body: some View {
        VStack(spacing: 8) {
            HStack(alignment: .top) {
                ReturnIslandExpandedLeading(attributes: attributes, isStale: isStale)
                Spacer()
                ReturnIslandExpandedTrailing(state: state, isStale: isStale)
            }
            ReturnIslandExpandedBottom(attributes: attributes, isStale: isStale)
        }
        .padding(16)
        .background(Color.black, in: RoundedRectangle(cornerRadius: 44, style: .continuous))
        .padding(12)
    }
}

private struct IslandCompactMock: View {
    let attributes: TapsoActivityAttributes
    let state: TapsoActivityAttributes.ContentState
    let isStale: Bool

    var body: some View {
        HStack(spacing: 0) {
            IslandCompactLeading(attributes: attributes, state: state, isStale: isStale)
                .padding(.leading, 10)
            Spacer(minLength: 126)
            IslandCompactTrailing(state: state, isStale: isStale, rideLength: attributes.totalStops, language: attributes.language)
                .padding(.trailing, 10)
        }
        .frame(height: 37)
        .background(Color.black, in: Capsule())
        .padding(12)
    }
}

private struct IslandMinimalMock: View {
    let attributes: TapsoActivityAttributes
    let state: TapsoActivityAttributes.ContentState
    let isStale: Bool

    var body: some View {
        // The circle is about 37 pt, but iOS lays the content out in about 26 pt
        // (05B evidence). A 37 pt content frame hid the "🚌 …" truncation seen on a device.
        IslandMinimal(attributes: attributes, state: state, isStale: isStale)
            .frame(width: 26, height: 26)
            .frame(width: 37, height: 37)
            .background(Color.black, in: Circle())
            .padding(10)
    }
}

/// Music owns the compact pair; TAPSO is the minimal circle beside it (system layout mocked).
private struct MusicCoexistenceMock: View {
    let attributes: TapsoActivityAttributes
    let state: TapsoActivityAttributes.ContentState

    var body: some View {
        HStack(spacing: 6) {
            HStack {
                RoundedRectangle(cornerRadius: 5, style: .continuous).fill(Color(hex: 0xBF5AF2)).frame(width: 22, height: 22)
                Spacer(minLength: 60)
                HStack(spacing: 3) {
                    ForEach([8, 16, 11, 18, 9, 14], id: \.self) { height in
                        Capsule().fill(Color(hex: 0xFF9F0A)).frame(width: 3, height: CGFloat(height))
                    }
                }
            }
            .padding(.horizontal, 10)
            .frame(width: 230, height: 37)
            .background(Color.black, in: Capsule())
            IslandMinimal(attributes: attributes, state: state)
                .frame(width: 26, height: 26)
                .frame(width: 37, height: 37)
                .background(Color.black, in: Circle())
        }
        .padding(10)
    }
}

/// The expanded island: leading, centre and trailing on top, bottom beneath.
private struct IslandExpandedMock: View {
    let attributes: TapsoActivityAttributes
    let state: TapsoActivityAttributes.ContentState
    let isStale: Bool

    var body: some View {
        VStack(spacing: 8) {
            HStack(alignment: .top) {
                IslandExpandedLeading(attributes: attributes, state: state, isStale: isStale)
                Spacer()
                IslandExpandedCenter(state: state, isStale: isStale, rideLength: attributes.totalStops)
                Spacer()
                IslandExpandedTrailing(state: state, isStale: isStale, rideLength: attributes.totalStops)
            }
            IslandExpandedBottom(attributes: attributes, state: state, isStale: isStale)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 14)
        .background(Color.black, in: RoundedRectangle(cornerRadius: 44, style: .continuous))
        .padding(8)
    }
}

extension SnapshotEvidenceTests {
    func testBoardingReadinessCombinations() {
        for status in Self.authorizationStates {
            for activity in [true, false] {
                for power in [true, false] {
                    let value = BoardingReadiness(notifications: status, activities: activity, lowPower: power)
                    XCTAssertEqual(value.notes.contains("settings.boarding.lock"), !activity)
                    XCTAssertEqual(value.notes.contains("settings.boarding.power"), power)
                    XCTAssertEqual(value.notificationNote == nil, status == .authorized)
                    XCTAssertEqual(value.notes.isEmpty, status == .authorized && activity && !power)
                }
            }
        }
    }

    private static var authorizationStates: [UNAuthorizationStatus] {
        [.notDetermined, .denied, .authorized, .provisional, .ephemeral]
    }

    func testRenderBoardingReadiness() throws {
        let directory = try outputDirectory()
        for status in Self.authorizationStates {
            for activity in [true, false] {
                for power in [true, false] {
                    let value = BoardingReadiness(notifications: status, activities: activity, lowPower: power)
                    let view = AnyView(VStack {
                        BoardingContextCard(routeNumber: "202", boardingName: "합성 출발", destinationName: "합성 도착", direction: "합성 종점")
                        BoardingReadinessView(value: value)
                    }.padding())
                    try render(in: directory, view, name: "ready-\(status.rawValue)-\(activity)-\(power)",
                               width: 375, scheme: power ? .dark : .light, typeSize: .accessibility5)
                }
            }
        }
    }
}
