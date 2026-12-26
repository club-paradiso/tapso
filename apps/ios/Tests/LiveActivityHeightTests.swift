import SwiftUI
import TapsoTransit
import XCTest
@testable import Tapso

/// The Lock Screen presentation at every text size.
///
/// Apple, "Displaying live data with Live Activities" (read 2026-12-02): "The system may
/// truncate a Live Activity if its height exceeds 160 points." Text styles scale with the
/// rider's text size, so the surface is measured at every size, in every moment and language.
@MainActor
final class LiveActivityHeightTests: XCTestCase {
    static let systemLimit: CGFloat = 160

    private func attributes(_ language: JourneyLanguage) -> TapsoActivityAttributes {
        // SYNTHETIC ride with long names: the worst case for wrapping.
        TapsoActivityAttributes(
            routeNumber: "202-1", routeID: "SYN-202-1", boardingStopName: "합성버스터미널",
            destinationName: "합성여자상업고등학교(아라방면)", totalStops: 8, language: language
        )
    }

    private func state(_ phase: JourneyState, _ remaining: Int, freshness: DataFreshness = .fresh, passed: Bool = false, offline: Bool = false, estimated: Bool = false) -> TapsoActivityAttributes.ContentState {
        TapsoActivityAttributes.ContentState(
            phase: phase, currentStopName: "합성로터리", nextStopName: "합성국립박물관입구", remainingStops: remaining,
            freshness: freshness, updatedAt: Date(timeIntervalSince1970: 1_800_000_000), destinationPassed: passed, isOffline: offline, isEstimated: estimated
        )
    }

    private var states: [(String, TapsoActivityAttributes.ContentState)] {
        [
            ("waiting", state(.active, 11)), ("riding", state(.active, 6)), ("prepare", state(.approachingDestination, 2)),
            ("nextStop", state(.nextStopIsDestination, 1)), ("arrived", state(.arrived, 0)), ("passed", state(.arrived, 0, passed: true)),
            ("delayed", state(.active, 4, freshness: .aging)), ("lost", state(.vehicleTemporarilyLost, 4)),
            ("offline", state(.active, 4, offline: true)),
        ]
    }

    func testNarrowHeadlineKeepsActionsAndUsesTheCorrectStatus() {
        for (name, state) in states {
            let guidance = guidanceAccountingForStaleness(state, isStale: false, rideLength: 8)
            let urgent = ["prepare", "nextStop", "arrived"].contains(name)
            XCTAssertEqual(LockScreenRideView.headlineKey(guidance, density: .headlineOnly),
                           urgent ? guidance.copy.headline : guidance.copy.eyebrow, name)
            XCTAssertEqual(LockScreenRideView.headlineKey(guidance, density: .full), guidance.copy.headline)
        }
    }

    func testLockScreenActionAndEstimateFitTheShortCopyBudget() {
        let estimated = guidanceAccountingForStaleness(state(.active, 11, estimated: true), isStale: false, rideLength: 8)
        XCTAssertEqual(LockScreenRideView.headlineKey(estimated, density: .headlineOnly), "live.lock.estimate")
        let stale = guidanceAccountingForStaleness(state(.active, 11, estimated: true), isStale: true, rideLength: 8)
        XCTAssertNotEqual(LockScreenRideView.headlineKey(stale, density: .headlineOnly), "live.lock.estimate")
        for language in ["ko", "en", "ja", "zh-Hans"] {
            for (phase, remaining, key) in [
                (JourneyState.nextStopIsDestination, 1, "live.lock.bell"),
                (JourneyState.approachingDestination, 2, "live.lock.prepare")
            ] {
                let guidance = guidanceAccountingForStaleness(state(phase, remaining), isStale: false, rideLength: 8)
                let action = LockScreenRideView.detail(guidance, exitStopName: nil, language: language)
                XCTAssertEqual(action, RideText.string(key, language: language))
                XCTAssertFalse(action.isEmpty)
                XCTAssertNotEqual(action, key)
                XCTAssertLessThanOrEqual(action.count, 14)
            }
        }
    }

    private func height(_ content: some View, _ size: DynamicTypeSize, width: CGFloat = 370) -> CGFloat {
        let renderer = ImageRenderer(content: content.frame(width: width).environment(\.dynamicTypeSize, size))
        renderer.proposedSize = ProposedViewSize(width: width, height: nil)
        return renderer.uiImage?.size.height ?? .infinity
    }

    /// The barest layout is what the surface falls back to. If it does not fit, nothing does,
    /// and the clamp on the surface would only hide the overflow.
    func testTheBarestLayoutFitsTheSystemsHeightAtEveryTextSize() {
        for language in [JourneyLanguage.ko, .en, .zhHans, .ja] {
            let attributes = attributes(language)
            for (name, state) in states {
                for size in DynamicTypeSize.allCases {
                    let view = LockScreenRideView(attributes: attributes, state: state, drawsBackground: true)
                    let measured = height(
                        view.layout(.headlineOnly).journeyLocale(attributes).dynamicTypeSize(...LockScreenRideView.largestTextSize), size
                    )
                    XCTAssertLessThanOrEqual(measured, LockScreenRideView.maximumHeight, "\(language.rawValue) \(name) at \(size)")
                }
            }
        }
    }

    /// The whole surface never asks for more than the limit, whatever it had to drop.
    func testTheLockScreenStaysInsideTheSystemsHeightAtEveryTextSize() {
        XCTAssertEqual(LockScreenRideView.maximumHeight, Self.systemLimit)
        for language in [JourneyLanguage.ko, .en, .zhHans, .ja] {
            let attributes = attributes(language)
            for (name, state) in states {
                for size in DynamicTypeSize.allCases {
                    let view = LockScreenRideView(attributes: attributes, state: state, drawsBackground: true).journeyLocale(attributes)
                    XCTAssertLessThanOrEqual(height(view, size), Self.systemLimit, "\(language.rawValue) \(name) at \(size)")
                }
            }
        }
    }

    func testNarrowLockScreenAtAX5IncludingSuspendedUpdates() {
        for language in [JourneyLanguage.ko, .en, .zhHans, .ja] {
            let attributes = attributes(language)
            for (name, state) in states {
                for stale in [false, true] {
                    let view = LockScreenRideView(attributes: attributes, state: state, isStale: stale, drawsBackground: true)
                        .journeyLocale(attributes)
                    XCTAssertLessThanOrEqual(height(view, .accessibility5, width: 320), Self.systemLimit,
                                             "\(language.rawValue) \(name) stale=\(stale)")
                }
            }
        }
    }

    /// At the default text size an ordinary ride keeps everything: nothing is dropped that used to show.
    func testAnOrdinaryRideAtTheDefaultSizeKeepsItsRailAndDetail() {
        let attributes = TapsoActivityAttributes(
            routeNumber: "365", routeID: "SYN-365", boardingStopName: "합성터미널", destinationName: "합성시청", totalStops: 8, language: .ko
        )
        let view = LockScreenRideView(attributes: attributes, state: state(.active, 6), drawsBackground: true)
        XCTAssertLessThanOrEqual(height(view.layout(.full).journeyLocale(attributes), .large), Self.systemLimit)
    }
}
