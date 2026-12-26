import SwiftUI
import TapsoTransit

// The Lock Screen and Dynamic Island surfaces as plain views over the activity's
// attributes and state, so the widget extension and the app's snapshot tests
// render the same code. Figma: `05 Live Activity · Dynamic Island` (`160:1208`); components on `02F iOS Ride V2`.

/// Lock Screen and banner background for a moment. Escalates with the ride:
/// basalt while riding, coral at the next stop, tangerine on arrival.
enum RideSurfacePalette {
    static func background(for moment: RideMoment) -> Color {
        switch moment {
        case .nextStop, .passedDestination: TapsoColor.journeyNext
        case .arrived: TapsoColor.journeyArrival
        default: TapsoColor.basalt
        }
    }

    static func primaryText(for moment: RideMoment) -> Color {
        switch moment {
        case .arrived: TapsoColor.textOnAccent
        case .nextStop, .passedDestination: TapsoColor.textOnUrgent
        default: TapsoColor.textOnDarkSurface
        }
    }

    static func secondaryText(for moment: RideMoment) -> Color {
        primaryText(for: moment).opacity(secondaryOpacity(for: moment))
    }

    /// Dimmed only where the dimmed text still reads at 4.5:1 or more (basalt 9.3:1, tangerine 4.8:1).
    /// On coral, 70 % white reads 3.2:1 on the light coral and 70 % ink 4.3:1 on the dark one, so the
    /// secondary line is drawn at full strength there (5.0:1 and 7.0:1, `docs/archive/product/DESIGN_SYSTEM_V2.md`).
    static func secondaryOpacity(for moment: RideMoment) -> Double {
        switch moment {
        case .nextStop, .passedDestination: 1
        case .arrived: 0.72
        default: 0.7
        }
    }

    /// The unit label under the Lock Screen's count. At 80 % it reads under 4.5:1 on coral (white, 3.7:1)
    /// and, in light appearance, on basalt (slate, 4.4:1), so it is drawn at full strength.
    static let countLabelOpacity: Double = 1

    /// The accent on a basalt surface; on an escalated surface the text colour takes over.
    static func accent(for moment: RideMoment) -> Color {
        switch moment {
        case .nextStop, .passedDestination, .arrived: primaryText(for: moment)
        default: TapsoColor.journey(RideGuidancePolicy.colorRole(for: moment))
        }
    }
}

struct LockScreenRideView: View {
    let attributes: TapsoActivityAttributes
    let state: TapsoActivityAttributes.ContentState
    var isStale = false
    /// The widget draws its background with `activityBackgroundTint`; previews and tests draw it here.
    var drawsBackground = false

    private var guidance: RideGuidance { guidanceAccountingForStaleness(state, isStale: isStale, rideLength: attributes.totalStops) }
    private var moment: RideMoment { guidance.moment }
    private var primary: Color { RideSurfacePalette.primaryText(for: moment) }
    private var secondary: Color { RideSurfacePalette.secondaryText(for: moment) }
    private var accent: Color { RideSurfacePalette.accent(for: moment) }

    // The one-line fallback needs a complete status, even if a full sentence
    // would start with "Live info is…" or "Your bus is…". Preserve urgent
    // instructions verbatim. The spoken summary remains unabridged.
    static func headlineKey(_ guidance: RideGuidance, density: Density) -> String {
        guard density == .headlineOnly else { return guidance.copy.headline }
        if guidance.trust == .estimated { return "live.lock.estimate" }
        switch guidance.moment {
        case .prepare, .nextStop, .arrived: return guidance.copy.headline
        default: return guidance.copy.eyebrow
        }
    }

    // The headline already names the stop count or the next stop. Keep the
    // action first on this narrow surface. VoiceOver uses the full ride copy.
    static func detail(_ guidance: RideGuidance, exitStopName: String?, language: String?) -> String {
        switch guidance.moment {
        case .nextStop: RideText.string("live.lock.bell", language: language)
        case .prepare: RideText.string("live.lock.prepare", language: language)
        default: RideText.detail(guidance, exitStopName: exitStopName, language: language)
        }
    }

    /// One density's layout at its own ideal height. Internal so a test can measure each.
    func layout(_ density: Density) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                RouteBadge(number: attributes.routeNumber, role: badgeRole, compact: false)
                Text(verbatim: attributes.destinationName)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Spacer(minLength: 4)
                // A riding Lock Screen shows 돌이 once, as the rail marker that moves with the ride.
                if moment == .riding, !showsRail {
                    DolBuddy(moment: moment, size: 22)
                }
            }

            HStack(alignment: .center, spacing: 12) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(LocalizedStringKey(Self.headlineKey(guidance, density: density)))
                        .font(density == .headlineOnly ? .headline.weight(.heavy) : .title3.weight(.heavy))
                        .foregroundStyle(primary)
                        .lineLimit(density == .headlineOnly ? 1 : 2)
                        .minimumScaleFactor(density == .headlineOnly ? 0.75 : 0.85)
                    if density != .headlineOnly {
                        Text(verbatim: Self.detail(guidance, exitStopName: state.nextStopName, language: attributes.language))
                            .font(.footnote.weight(.medium))
                            .foregroundStyle(secondary)
                            .lineLimit(density == .full ? 2 : 1)
                            .minimumScaleFactor(0.85)
                    }
                }
                Spacer(minLength: 4)
                RemainingOrSymbol(
                    guidance: guidance,
                    remaining: state.remainingStops,
                    color: accent,
                    large: true,
                    labelOpacity: RideSurfacePalette.countLabelOpacity
                )
            }

            if showsRail, density == .full || density == .tightDetail {
                JourneyRail(
                    progress: JourneyRail.progress(remaining: state.remainingStops, total: attributes.totalStops, towardNext: RideBetweenStops.drawable(state.towardNextStop, guidance: guidance, remaining: state.remainingStops)),
                    role: guidance.colorRole,
                    stopsBeforeBoarding: guidance.stopsBeforeBoarding,
                    totalStops: attributes.totalStops,
                    trackColor: .white.opacity(0.16),
                    height: 9
                )
            }
        }
        // Apple's standard Lock Screen margin for a Live Activity is 14 points (HIG, Live Activities).
        .padding(14)
    }

    /// How much the Lock Screen shows. The system may cut a Live Activity taller than 160 points
    /// (Apple, "Displaying live data with Live Activities", read 2026-12-02), and long stop names
    /// or a large text size pushed this surface past it (measured: 185 pt at the default size with
    /// two-line copy, 367 pt at AX5). So the surface chooses what to drop, in this order, rather
    /// than leaving the cut to the system: the detail's second line, the rail, then the detail.
    /// The count and the headline are never dropped.
    enum Density: CaseIterable {
        case full, tightDetail, noRail, headlineOnly
    }

    /// The system's limit for this presentation, in points.
    static let maximumHeight: CGFloat = 160
    /// Text grows with the rider's setting up to here; beyond it even the barest layout is over the limit.
    static let largestTextSize: DynamicTypeSize = .accessibility2

    var body: some View {
        ViewThatFits(in: .vertical) {
            ForEach(Array(Density.allCases.enumerated()), id: \.offset) { _, density in
                layout(density)
            }
        }
        .dynamicTypeSize(...Self.largestTextSize)
        .frame(maxHeight: Self.maximumHeight)
        .background {
            if drawsBackground {
                RideSurfacePalette.background(for: moment)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(RideText.accessibilitySummary(
            guidance: guidance,
            routeNumber: attributes.routeNumber,
            destination: attributes.destinationName,
            remainingStops: state.remainingStops,
            exitStopName: state.nextStopName,
            language: attributes.language
        )))
    }

    /// Not on the coral next-stop surface, where a coral rail would vanish; the destination name carries it there.
    private var showsRail: Bool {
        [.riding, .prepare, .delayed, .vehicleLost, .offline].contains(moment)
    }

    private var badgeRole: RideColorRole {
        switch moment {
        case .nextStop, .passedDestination, .arrived: .neutral
        default: guidance.colorRole
        }
    }
}

/// The count when it may be shown, otherwise the moment's symbol. Last-known counts are dimmed and labelled.
struct RemainingOrSymbol: View {
    let guidance: RideGuidance
    let remaining: Int
    let color: Color
    var large = false
    /// The unit label under the numeral: dimmed on the black island, full strength on the Lock Screen
    /// (`RideSurfacePalette.countLabelOpacity`).
    var labelOpacity: Double = 0.8

    /// Dimmed, still at least 3:1 for a numeral this large on every surface (slate on basalt 3.7:1).
    static let lastKnownOpacity: Double = 0.7

    /// "stops away" while waiting, "last seen" for a last-known count, otherwise "stops".
    /// A last-known count while waiting says both: how far the bus was, and that it is not live.
    static func unitKey(_ guidance: RideGuidance, _ shown: Int) -> String {
        if guidance.isWaiting {
            return RideText.countKey(guidance.count == .lastKnown ? "count.beforeBoarding.lastKnown" : "count.beforeBoarding", shown)
        }
        return guidance.count == .lastKnown ? "count.lastKnown" : RideText.countKey("count.unit", shown)
    }

    var body: some View {
        switch guidance.count {
        case .live, .lastKnown:
            // While waiting the number is how far the bus is from the boarding stop.
            let shown = guidance.displayedCount(remaining: remaining)
            let presentation = guidance.countDisplay(remaining: remaining)
            VStack(alignment: .trailing, spacing: -2) {
                // "~N" and the dimming come from the core, the same on every surface.
                Text(verbatim: presentation?.text ?? String(shown))
                    .font(TapsoType.numeral(large ? 40 : 24))
                    .monospacedDigit()
                    .foregroundStyle(color)
                    .opacity(presentation?.isMuted ?? (guidance.count == .lastKnown) ? Self.lastKnownOpacity : 1)
                    .countTransition()
                Text(LocalizedStringKey(Self.unitKey(guidance, shown)))
                    .font(.caption2.weight(.bold))
                    .minimumScaleFactor(0.8)
                    .multilineTextAlignment(.trailing)
                    .foregroundStyle(color.opacity(labelOpacity))
            }
        case .hidden:
            Image(systemName: guidance.symbolName)
                .font(.system(size: large ? 26 : 18, weight: .bold))
                .foregroundStyle(color)
                .frame(width: large ? 48 : 32, height: large ? 48 : 32)
                .background(color.opacity(0.14), in: Circle())
        }
    }
}

// MARK: Dynamic Island

struct IslandCompactLeading: View {
    let attributes: TapsoActivityAttributes
    let state: TapsoActivityAttributes.ContentState
    /// ActivityKit's `context.isStale`: past the stale date, the island shows aged data like the Lock Screen.
    var isStale = false

    private var guidance: RideGuidance { guidanceAccountingForStaleness(state, isStale: isStale, rideLength: attributes.totalStops) }

    /// Aboard with a count the rider can see: 돌이 walks the road. Waiting, checking, lost
    /// and offline keep 돌이 beside the route number, which is how the rider spots the bus
    /// and all that is known then. Arrival puts 돌이 at the destination.
    static func ridePosition(_ guidance: RideGuidance, remaining: Int, total: Int) -> Double? {
        if guidance.moment == .arrived { return 1 }
        guard [.riding, .prepare, .nextStop, .delayed].contains(guidance.moment),
              !guidance.isWaiting, guidance.count != .hidden, remaining >= 0 else { return nil }
        return JourneyRail.progress(remaining: remaining, total: total)
    }

    var body: some View {
        Group {
            if let position = Self.ridePosition(guidance, remaining: state.remainingStops, total: attributes.totalStops) {
                DolIslandRide(progress: position, moment: guidance.moment)
            } else {
                HStack(spacing: 4) {
                    DolBuddy(moment: guidance.moment, size: 18)
                        .dolPoseTransition(guidance.moment)
                    Text(verbatim: attributes.routeNumber)
                        .font(.caption.weight(.heavy))
                        .monospacedDigit()
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                        .foregroundStyle(TapsoColor.journey(guidance.colorRole))
                }
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(String(format: RideText.string("a11y.route", language: attributes.language), attributes.routeNumber)))
        .accessibilityHint(Text("a11y.island.hint"))
    }
}

struct IslandCompactTrailing: View {
    let state: TapsoActivityAttributes.ContentState
    /// ActivityKit's `context.isStale`: past the stale date, the island shows aged data like the Lock Screen.
    var isStale = false

    /// `attributes.totalStops`, so a bus still on its way to the boarding stop reads as coming.
    let rideLength: Int
    /// `attributes.language`, so VoiceOver speaks the journey language like the rest of the island.
    var language: String? = nil
    private var guidance: RideGuidance { guidanceAccountingForStaleness(state, isStale: isStale, rideLength: rideLength) }

    var body: some View {
        let color = TapsoColor.journey(guidance.colorRole)
        // Next stop and arrival are decisions: their pills are filled, not tinted (V3).
        let decision = guidance.moment == .nextStop || guidance.moment == .arrived || guidance.moment == .passedDestination
        let onPill = decision ? TapsoColor.onJourney(guidance.colorRole) : color
        Group {
            if let compact = guidance.copy.compact {
                HStack(spacing: 3) {
                    Image(systemName: guidance.symbolName)
                        .font(.system(size: 9, weight: .black))
                    Text(LocalizedStringKey(compact))
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                    if guidance.moment == .prepare {
                        Text(state.remainingStops, format: .number)
                            .fontWeight(.black)
                            .monospacedDigit()
                    }
                }
                .font(.caption2.weight(.bold))
                .padding(.horizontal, 6)
                .padding(.vertical, 3)
                .background(color.opacity(decision ? 1 : 0.18), in: Capsule())
                .foregroundStyle(onPill)
            } else {
                let shown = guidance.displayedCount(remaining: state.remainingStops)
                HStack(alignment: .firstTextBaseline, spacing: 2) {
                    if guidance.isWaiting {
                        // A bus on its way: the outline bus says "coming", not "aboard".
                        Image(systemName: "bus")
                            .font(.system(size: 9, weight: .black))
                    }
                    let presentation = guidance.countDisplay(remaining: state.remainingStops)
                    Text(verbatim: presentation?.text ?? String(shown))
                        .font(.system(.subheadline, design: .rounded, weight: .black))
                        .monospacedDigit()
                        .opacity(presentation?.isMuted == true ? RemainingOrSymbol.lastKnownOpacity : 1)
                        .countTransition()
                    Text(LocalizedStringKey(guidance.isWaiting ? RideText.countKey("count.beforeBoarding", shown) : RideText.countKey("count.unit", shown)))
                        .font(.caption2.weight(.bold))
                }
                .foregroundStyle(color)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(compactAccessibilityLabel(state, guidance, language: language)))
    }
}

/// How the minimal island draws one moment (Dynamic Island Coexistence V3,
/// Figma `05B` › `10 Approved`). Minimal is the primary surface whenever music
/// or another activity owns the compact pair, so it must say two things at a
/// glance: this is a bus ride, and how many stops remain. Two, one and
/// arrival are three different objects, not one colour.
struct IslandMinimalStyle: Equatable {
    enum Shape: Equatable {
        /// Content on the island's own black: the riding family.
        case plain
        /// A coloured ring around the content: prepare.
        case ring
        /// A filled disc behind the content: next stop and arrival.
        case filled
    }

    let symbol: String
    let shape: Shape
    let color: Color
    /// The glyph and numeral colour on the shape.
    let foreground: Color
    /// `nil` hides the numeral (arrival, lost, offline, checking).
    let count: String?
    /// Dimmed numeral: a last-known count while rechecking.
    let dimmed: Bool

    static func style(for guidance: RideGuidance, remainingStops: Int) -> IslandMinimalStyle {
        let color = TapsoColor.journey(guidance.colorRole)
        if let ahead = guidance.stopsBeforeBoarding, guidance.moment == .riding {
            // Waiting: an outline bus and how far it still is from the boarding stop.
            let presentation = guidance.countDisplay(remaining: remainingStops)
            return IslandMinimalStyle(symbol: "bus", shape: .plain, color: color, foreground: color, count: presentation?.text ?? String(ahead), dimmed: presentation?.isMuted ?? false)
        }
        switch guidance.moment {
        case .riding:
            let presentation = guidance.countDisplay(remaining: remainingStops)
            return IslandMinimalStyle(symbol: "bus.fill", shape: .plain, color: color, foreground: color, count: presentation?.text ?? String(remainingStops), dimmed: presentation?.isMuted ?? false)
        case .prepare:
            return IslandMinimalStyle(symbol: "figure.stand", shape: .ring, color: color, foreground: color, count: String(remainingStops), dimmed: false)
        case .nextStop:
            return IslandMinimalStyle(symbol: "bell.fill", shape: .filled, color: color, foreground: TapsoColor.textOnUrgent, count: String(remainingStops), dimmed: false)
        case .arrived:
            return IslandMinimalStyle(symbol: "figure.walk", shape: .filled, color: color, foreground: TapsoColor.textOnAccent, count: nil, dimmed: false)
        case .passedDestination:
            return IslandMinimalStyle(symbol: "arrow.uturn.backward", shape: .filled, color: color, foreground: TapsoColor.textOnUrgent, count: nil, dimmed: false)
        case .delayed:
            // Rechecking with a last-known count: the count stays, dimmed, beside the recheck glyph.
            let shown = guidance.displayedCount(remaining: remainingStops)
            return IslandMinimalStyle(symbol: "arrow.clockwise", shape: .plain, color: color, foreground: color, count: remainingStops >= 0 ? String(shown) : nil, dimmed: true)
        case .checking, .vehicleLost, .offline, .ended:
            return IslandMinimalStyle(symbol: guidance.symbolName, shape: .plain, color: color, foreground: color, count: nil, dimmed: false)
        }
    }
}

struct IslandMinimal: View {
    let attributes: TapsoActivityAttributes
    let state: TapsoActivityAttributes.ContentState
    /// ActivityKit's `context.isStale`: past the stale date, the island shows aged data like the Lock Screen.
    var isStale = false

    private var guidance: RideGuidance { guidanceAccountingForStaleness(state, isStale: isStale, rideLength: attributes.totalStops) }
    private var style: IslandMinimalStyle { IslandMinimalStyle.style(for: guidance, remainingStops: state.remainingStops) }

    var body: some View {
        let style = style
        // Minimal is a circle of about 36 pt with 26–28 pt usable (05B evidence), and iOS
        // gives TAPSO this circle whenever music or another activity owns the island.
        // A glyph and a numeral side by side truncated there to "🚌 …" on a device
        // (2026-10-05), so the glyph sits above the numeral, and a numeral that still
        // does not fit drops the glyph: the count is what the rider needs.
        ViewThatFits {
            if let count = style.count {
                VStack(spacing: -2) {
                    Image(systemName: style.symbol)
                        .font(.system(size: 7, weight: .black))
                    countText(count, style: style, size: 12.5)
                }
                countText(count, style: style, size: 14)
            } else {
                Image(systemName: style.symbol)
                    .font(.system(size: 14, weight: .black))
            }
        }
        .foregroundStyle(style.foreground)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background {
            switch style.shape {
            case .plain: Color.clear
            case .ring: Circle().strokeBorder(style.color, lineWidth: 2)
            case .filled: Circle().fill(style.color)
            }
        }
        .clipShape(Circle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(minimalAccessibilityLabel(attributes, state, guidance)))
        .accessibilityHint(Text("a11y.island.hint"))
    }

    private func countText(_ count: String, style: IslandMinimalStyle, size: CGFloat) -> some View {
        Text(verbatim: count)
            .font(.system(size: size, weight: .black, design: .rounded))
            .monospacedDigit()
            .lineLimit(1)
            .minimumScaleFactor(0.6)
            .opacity(style.dimmed ? RemainingOrSymbol.lastKnownOpacity : 1)
            .countTransition()
    }
}

struct IslandExpandedLeading: View {
    let attributes: TapsoActivityAttributes
    let state: TapsoActivityAttributes.ContentState
    /// ActivityKit's `context.isStale`: past the stale date, the island shows aged data like the Lock Screen.
    var isStale = false

    private var guidance: RideGuidance { guidanceAccountingForStaleness(state, isStale: isStale, rideLength: attributes.totalStops) }

    var body: some View {
        HStack(spacing: 6) {
            DolBuddy(moment: guidance.moment, size: 26)
                .dolPoseTransition(guidance.moment)
            RouteBadge(number: attributes.routeNumber, role: guidance.colorRole, compact: true)
        }
        .padding(.leading, 4)
    }
}

struct IslandExpandedTrailing: View {
    let state: TapsoActivityAttributes.ContentState
    /// ActivityKit's `context.isStale`: past the stale date, the island shows aged data like the Lock Screen.
    var isStale = false

    /// `attributes.totalStops`, so a bus still on its way to the boarding stop reads as coming.
    let rideLength: Int
    private var guidance: RideGuidance { guidanceAccountingForStaleness(state, isStale: isStale, rideLength: rideLength) }

    var body: some View {
        RemainingOrSymbol(
            guidance: guidance,
            remaining: state.remainingStops,
            color: TapsoColor.journey(guidance.colorRole)
        )
        .padding(.trailing, 4)
        // The bottom region speaks the qualified count, including whether
        // this is a bus approaching the boarding stop or an alighting cue.
        .accessibilityHidden(true)
    }
}

struct IslandExpandedCenter: View {
    let state: TapsoActivityAttributes.ContentState
    /// ActivityKit's `context.isStale`: past the stale date, the island shows aged data like the Lock Screen.
    var isStale = false

    /// `attributes.totalStops`, so a bus still on its way to the boarding stop reads as coming.
    let rideLength: Int
    private var guidance: RideGuidance { guidanceAccountingForStaleness(state, isStale: isStale, rideLength: rideLength) }

    var body: some View {
        Text(LocalizedStringKey(guidance.copy.eyebrow))
            .font(.caption.weight(.bold))
            .foregroundStyle(TapsoColor.journey(guidance.colorRole))
            .lineLimit(1)
    }
}

struct IslandExpandedBottom: View {
    let attributes: TapsoActivityAttributes
    let state: TapsoActivityAttributes.ContentState
    /// ActivityKit's `context.isStale`: past the stale date, the island shows aged data like the Lock Screen.
    var isStale = false

    private var guidance: RideGuidance { guidanceAccountingForStaleness(state, isStale: isStale, rideLength: attributes.totalStops) }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                Text(LocalizedStringKey(guidance.copy.headline))
                    .font(.headline.weight(.heavy))
                    .foregroundStyle(TapsoColor.textOnDarkSurface)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                HStack(spacing: 4) {
                    CitrusDot(size: 7)
                    Text(verbatim: attributes.destinationName)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .minimumScaleFactor(0.85)
                }
                .font(.caption.weight(.medium))
                .foregroundStyle(TapsoColor.textOnDarkSurface.opacity(0.7))
            }
            if [.riding, .prepare, .nextStop].contains(guidance.moment) {
                JourneyRail(
                    progress: JourneyRail.progress(remaining: state.remainingStops, total: attributes.totalStops, towardNext: RideBetweenStops.drawable(state.towardNextStop, guidance: guidance, remaining: state.remainingStops)),
                    role: guidance.colorRole,
                    stopsBeforeBoarding: guidance.stopsBeforeBoarding,
                    totalStops: attributes.totalStops,
                    trackColor: .white.opacity(0.16),
                    height: 8
                )
                if guidance.trust == .estimated {
                    TrustQualifier(guidance: guidance)
                }
            } else {
                Text(verbatim: RideText.detail(guidance, exitStopName: state.nextStopName, language: attributes.language))
                    .font(.caption)
                    .foregroundStyle(TapsoColor.textOnDarkSurface.opacity(0.75))
                    .lineLimit(2)
            }
            if let plate = attributes.vehiclePlate {
                Text(verbatim: plate)
                    .font(.caption)
                    .foregroundStyle(TapsoColor.textOnDarkSurface.opacity(0.7))
            }
        }
        .padding(.horizontal, 6)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(RideText.accessibilitySummary(
            guidance: guidance,
            routeNumber: attributes.routeNumber,
            destination: attributes.destinationName,
            remainingStops: state.remainingStops,
            exitStopName: state.nextStopName,
            language: attributes.language
        )))
    }
}

/// The one small qualifier a non-live count carries (V3 `TrustQualifier`). Only
/// `estimated` adds a line: rechecking and unavailable already say their one
/// message in the headline and detail, and a second line would say it twice.
struct TrustQualifier: View {
    let guidance: RideGuidance

    var body: some View {
        HStack(spacing: 4) {
            // Not the broadcast glyph and not the journey colour: those say "live",
            // and an estimate is exactly what is not (TAPSO_V4_UX_AUDIT U-04).
            Image(systemName: "location.magnifyingglass")
                .font(.caption2.weight(.bold))
            Text("trust.qualifier.estimated")
                .font(.caption2.weight(.medium))
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }
        .foregroundStyle(TapsoColor.textSecondary)
        .accessibilityHidden(true)
    }
}

/// VoiceOver for the minimal island: the bus and the count, never the glyphs.
/// "3001번 버스, 목적지까지 8정거장" from real data; a decision moment reads its headline.
func minimalAccessibilityLabel(_ attributes: TapsoActivityAttributes, _ state: TapsoActivityAttributes.ContentState, _ guidance: RideGuidance) -> String {
    func string(_ key: String) -> String { RideText.string(key, language: attributes.language) }
    if let ahead = guidance.stopsBeforeBoarding, guidance.count == .live, guidance.moment == .riding {
        // An estimate is spoken as one, as it is drawn ("~N").
        return (guidance.isEstimated ? string("ride.predicted.eyebrow") + ". " : "")
            + String(format: string(RideText.countKey("a11y.minimal.waiting", ahead)), attributes.routeNumber, ahead)
    }
    switch guidance.count {
    case .live where guidance.moment == .riding:
        let key = RideText.countKey(guidance.trust == .estimated ? "a11y.minimal.estimated" : "a11y.minimal.count", state.remainingStops)
        return String(format: string(key), attributes.routeNumber, state.remainingStops)
    case .live, .lastKnown, .hidden:
        return String(format: string("a11y.minimal.state"), attributes.routeNumber, string(guidance.copy.headline))
    }
}

/// ActivityKit marks content stale after its stale date even if no update arrives.
/// A stale activity is treated as aged data, never as a fresh milestone.
/// `rideLength` (`attributes.totalStops`) lets a bus still on its way to the boarding
/// stop read as coming, not riding (`RideGuidancePolicy.guidance(for:rideLength:)`).
func guidanceAccountingForStaleness(
    _ state: TapsoActivityAttributes.ContentState,
    isStale: Bool,
    rideLength: Int
) -> RideGuidance {
    func guidance(_ signal: RideSignal) -> RideGuidance {
        RideGuidancePolicy.guidance(for: signal, rideLength: rideLength)
    }
    if let expiry = state.trackingValidUntil, Date() > expiry {
        return RideGuidancePolicy.guidance(for: RideSignal(phase: .vehicleRecovery, remainingStops: -1, freshness: .unknown))
    }
    guard isStale, state.freshness == .fresh else { return guidance(state.signal) }
    let signal = state.signal
    return guidance(RideSignal(
        phase: signal.phase,
        remainingStops: signal.remainingStops,
        freshness: .stale,
        destinationPassed: signal.destinationPassed,
        isOffline: signal.isOffline,
        isEstimated: signal.isEstimated ?? false
    ))
}

private func compactAccessibilityLabel(_ state: TapsoActivityAttributes.ContentState, _ guidance: RideGuidance, language: String?) -> String {
    func string(_ key: String) -> String { RideText.string(key, language: language) }
    // An estimate is spoken as one, as it is drawn ("~N").
    let estimated = guidance.isEstimated ? string("ride.predicted.eyebrow") + ". " : ""
    if let ahead = guidance.stopsBeforeBoarding, guidance.count == .live {
        return estimated + String(format: string(RideText.countKey("a11y.compact.waiting", ahead)), ahead) + " " + string(guidance.copy.headline)
    }
    switch guidance.count {
    case .live:
        return estimated + String(format: string(RideText.countKey("a11y.compact.count", state.remainingStops)), state.remainingStops) + " " + string(guidance.copy.headline)
    case .lastKnown, .hidden:
        return string(guidance.copy.headline)
    }
}

extension View {
    /// Renders an activity's localized text in its journey language (`TapsoActivityAttributes.language`),
    /// so the Lock Screen and Dynamic Island speak the language the ride started in.
    @ViewBuilder
    func journeyLocale(_ attributes: TapsoActivityAttributes) -> some View {
        if let locale = attributes.journeyLocale {
            environment(\.locale, locale)
        } else {
            self
        }
    }
}
