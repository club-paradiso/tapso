import SwiftUI
import TapsoTransit
import UIKit
import XCTest
@testable import Tapso

/// The design system's measurable promises (`TAPSO_V6_CLARITY.md`, bundle 2): three corners,
/// tap targets for a moving bus, and text that reads (WCAG AA, 4.5:1) on every surface it is
/// drawn on, in light and dark appearance.
@MainActor
final class DesignSystemTests: XCTestCase {
    func testThreeCornerRadiiOneForEachTier() {
        XCTAssertEqual(TapsoRadius.all, [12, 18, 24])
    }

    func testTapTargetsAreSizedForAMovingBus() {
        XCTAssertGreaterThanOrEqual(TapsoSize.primaryButtonHeight, 56)
        XCTAssertGreaterThanOrEqual(TapsoSize.secondaryButtonHeight, 48)
        XCTAssertGreaterThanOrEqual(TapsoSize.minimumTouch, 44)
        XCTAssertGreaterThanOrEqual(renderedHeight(Button("common.ok") {}.buttonStyle(PrimaryButtonStyle())), 56)
        XCTAssertGreaterThanOrEqual(renderedHeight(Button("common.ok") {}.buttonStyle(SecondaryButtonStyle())), 48)
        XCTAssertGreaterThanOrEqual(renderedHeight(InfoButton(title: "common.moreInfo", topics: [])), 44)
    }

    /// Every text colour on every surface it is drawn on. The ratios are logged as a table.
    func testTextPairsMeetAAInBothAppearances() {
        let texts: [(String, Color, Double)] = [
            ("textPrimary", TapsoColor.textPrimary, 4.5),
            ("textSecondary", TapsoColor.textSecondary, 4.5),
            ("textTertiary", TapsoColor.textTertiary, 4.5),
            ("mintDeep", TapsoColor.mintDeep, 4.5),
        ]
        let surfaces: [(String, Color)] = [
            ("backgroundPrimary", TapsoColor.backgroundPrimary),
            ("backgroundSecondary", TapsoColor.backgroundSecondary),
            ("backgroundElevated", TapsoColor.backgroundElevated),
        ]
        var table = ["| text | surface | light | dark |", "|---|---|---|---|"]
        for (textName, text, minimum) in texts {
            for (surfaceName, surface) in surfaces {
                let light = ratio(text, on: surface, style: .light)
                let dark = ratio(text, on: surface, style: .dark)
                table.append("| \(textName) | \(surfaceName) | \(format(light)) | \(format(dark)) |")
                XCTAssertGreaterThanOrEqual(light, minimum, "\(textName) on \(surfaceName), light")
                XCTAssertGreaterThanOrEqual(dark, minimum, "\(textName) on \(surfaceName), dark")
            }
        }
        let roles: [RideColorRole] = [.journeyActive, .journeyPrepare, .journeyNext, .journeyArrival, .journeyChecking, .neutral]
        for role in roles {
            let light = ratio(TapsoColor.onJourney(role), on: TapsoColor.journey(role), style: .light)
            let dark = ratio(TapsoColor.onJourney(role), on: TapsoColor.journey(role), style: .dark)
            table.append("| onJourney | \(role) | \(format(light)) | \(format(dark)) |")
            XCTAssertGreaterThanOrEqual(light, 4.5, "text on \(role), light")
            XCTAssertGreaterThanOrEqual(dark, 4.5, "text on \(role), dark")
        }
        print(table.joined(separator: "\n"))
    }

    func testRouteNumberAloneDoesNotClaimLiveData() {
        XCTAssertEqual(RouteBadge(number: "SYN-365").role, .neutral)
        XCTAssertEqual(RouteBadge(number: "SYN-365", role: .journeyActive).role, .journeyActive)
    }

    func testActionContrastInBothAppearances() {
        for style in [UIUserInterfaceStyle.light, .dark] {
            XCTAssertGreaterThanOrEqual(ratio(TapsoColor.onAction, on: TapsoColor.action, style: style), 4.5)
            XCTAssertGreaterThanOrEqual(ratio(.white, on: TapsoColor.systemControl, style: style), 4.5)
            XCTAssertGreaterThanOrEqual(ratio(TapsoColor.action, on: TapsoColor.backgroundSecondary, style: style), 4.5)
        }
    }

    // MARK: Helpers

    private func renderedHeight<V: View>(_ view: V) -> CGFloat {
        let controller = UIHostingController(rootView: view.frame(width: 320))
        return controller.sizeThatFits(in: CGSize(width: 320, height: 1_000)).height
    }

    private func ratio(_ text: Color, on surface: Color, style: UIUserInterfaceStyle) -> Double {
        let traits = UITraitCollection(userInterfaceStyle: style)
        func luminance(_ color: Color) -> Double {
            var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
            UIColor(color).resolvedColor(with: traits).getRed(&r, green: &g, blue: &b, alpha: &a)
            let linear = [r, g, b].map { c -> Double in
                let v = Double(c)
                return v <= 0.04045 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4)
            }
            return 0.2126 * linear[0] + 0.7152 * linear[1] + 0.0722 * linear[2]
        }
        let (x, y) = (luminance(text), luminance(surface))
        return (max(x, y) + 0.05) / (min(x, y) + 0.05)
    }

    private func format(_ value: Double) -> String { String(format: "%.1f:1", value) }
}

/// Copy that names a number the guidance decides (`TAPSO_V6_CLARITY.md`, G9).
final class CopyNumberTests: XCTestCase {
    func testPrepareHeadlineNamesThePolicyStopCountInEveryLanguage() throws {
        let number = String(RideGuidancePolicy.prepareStops)
        for language in ["ko", "en", "ja", "zh-Hans"] {
            let path = try XCTUnwrap(Bundle(for: Self.self).path(forResource: language, ofType: "lproj")
                ?? Bundle.main.path(forResource: language, ofType: "lproj"))
            let bundle = try XCTUnwrap(Bundle(path: path))
            for key in ["ride.prepare.headline", "alert.prepare.title"] {
                let value = bundle.localizedString(forKey: key, value: nil, table: nil)
                XCTAssertNotEqual(value, key, "\(key) missing in \(language)")
                XCTAssertEqual(value.filter(\.isNumber), number, "\(key) in \(language): \(value)")
            }
        }
    }
}
