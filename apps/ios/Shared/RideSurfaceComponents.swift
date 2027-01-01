import SwiftUI
import TapsoTransit

// Components shared by the app, the Lock Screen and the Dynamic Island, so the
// three surfaces draw one product. Figma: `02F iOS Ride V2`.

/// Route number in a rounded capsule. Figma: `RouteBadge / V2`.
struct RouteBadge: View {
    let number: String
    var role: RideColorRole = .neutral
    var compact = false

    var body: some View {
        HStack(spacing: compact ? 3 : 5) {
            Image(systemName: "bus.fill")
                .font(.system(size: compact ? 9 : 12, weight: .bold))
            Text(verbatim: number)
                .font(compact ? .caption.weight(.heavy) : TapsoType.routeNumber)
                .monospacedDigit()
        }
        .foregroundStyle(TapsoColor.onJourney(role))
        .padding(.horizontal, compact ? 6 : 10)
        .frame(minHeight: compact ? 18 : TapsoSize.routeBadgeHeight)
        .background(TapsoColor.journey(role), in: Capsule())
        // The route number is how a rider recognises the bus: never truncate it.
        .fixedSize()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(String(format: String(localized: "a11y.route"), number)))
    }
}

/// The tangerine destination marker. Decorative.
struct CitrusDot: View {
    var size: CGFloat = 8

    var body: some View {
        Circle()
            .fill(TapsoColor.tangerine)
            .overlay(alignment: .topTrailing) {
                Capsule()
                    .fill(Color(hex: 0x33BD6E))
                    .frame(width: size * 0.45, height: max(1, size * 0.2))
                    .rotationEffect(.degrees(-28))
                    .offset(x: size * 0.08, y: -size * 0.04)
            }
            .frame(width: size, height: size)
            .accessibilityHidden(true)
    }
}

/// 돌이, TAPSO's basalt companion. A small supporting mark whose expression
/// follows the ride; it never carries information on its own. Decorative.
/// Figma: `돌이 / V3` (`287:35`, page `05C`), redrawn in code as V4 (2026-12-02,
/// owner request: "더 귀엽게"; the Figma component still shows V3). A round
/// pebble that sits on its flat side, one sheen and three faint pores for
/// basalt, a tangerine hair pin, and a face drawn low and wide: eyes below the
/// middle and far apart, cheeks under them, and a small mouth that changes with
/// the moment. The rim takes the moment's colour.
///
/// In the app 돌이 is alive (`animated`): it blinks, glances while checking,
/// peeks now and then while the rider rests, and hops on arrival. Live
/// Activities stay still: ActivityKit gives them SwiftUI transitions only, so
/// the Lock Screen and the Dynamic Island draw the same face without motion.
/// Reduce Motion stills it everywhere.
struct DolBuddy: View {
    enum Expression: Equatable {
        /// Off the ride (Home): awake, looking at the rider.
        case awake
        case ride(RideMoment)
    }

    let expression: Expression
    var size: CGFloat = 36
    var animated = false

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(moment: RideMoment, size: CGFloat = 36, animated: Bool = false) {
        self.expression = .ride(moment)
        self.size = size
        self.animated = animated
    }

    init(expression: Expression, size: CGFloat = 36, animated: Bool = false) {
        self.expression = expression
        self.size = size
        self.animated = animated
    }

    private var accent: Color {
        switch expression {
        case .awake: TapsoColor.journeyActive
        case let .ride(moment): TapsoColor.journey(RideGuidancePolicy.colorRole(for: moment))
        }
    }

    /// Points per unit of the 72-unit Figma artboard.
    private var unit: CGFloat { size / 72 }

    var body: some View {
        Group {
            if animated, !reduceMotion {
                // 24 fps redraws only this small view; the motion is slow enough not to need more.
                TimelineView(.animation(minimumInterval: 1 / 24)) { context in
                    figure(DolMotion(expression: expression, time: context.date.timeIntervalSinceReferenceDate))
                }
            } else {
                figure(.still)
            }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }

    private func figure(_ motion: DolMotion) -> some View {
        ZStack {
            DolShape(kind: .body)
                .fill(TapsoColor.basalt)
            DolShape(kind: .body)
                .stroke(accent, lineWidth: max(1, 3 * unit))
            DolShape(kind: .sheen)
                .fill(.white.opacity(0.13))
            // Below 30 pt the pores are under a pixel: noise, not texture.
            if size >= 30 {
                DolShape(kind: .circles(DolFace.pores))
                    .fill(.white.opacity(0.10))
            }
            face(motion)
                .scaleEffect(x: 1, y: motion.openness, anchor: UnitPoint(x: 0.5, y: DolFace.eyeLine / 72))
            // The mouth is outside the blink: only the eyes close.
            mouth
            tangerinePin
        }
        .scaleEffect(x: 1, y: motion.breath, anchor: UnitPoint(x: 0.5, y: 62 / 72))
        .offset(y: motion.hop * unit)
    }

    @ViewBuilder
    private func face(_ motion: DolMotion) -> some View {
        let eyeStroke = StrokeStyle(lineWidth: max(1, 3.4 * unit), lineCap: .round)
        switch expression {
        case .awake:
            eyes(gaze: .zero)
            cheeks
        case let .ride(moment):
            switch moment {
            case .checking:
                eyes(gaze: CGPoint(x: motion.glance, y: -0.5))
            case .riding:
                // On the island 돌이 is walking the road, so it is awake; three curves
                // (two shut eyes and a mouth) also blur into one squiggle under 26 pt.
                if motion.peeking || size < 26 {
                    eyes(gaze: .zero)
                } else {
                    DolShape(kind: .arcs(DolFace.resting)).stroke(.white, style: eyeStroke)
                }
                cheeks
            case .prepare:
                eyes(gaze: CGPoint(x: 2.2, y: 0))
                cheeks
            case .nextStop, .passedDestination:
                eyes(gaze: CGPoint(x: -0.8, y: -1.4), radius: 8.4, pupil: 3.4)
            case .arrived, .ended:
                DolShape(kind: .arcs(DolFace.smiling)).stroke(.white, style: eyeStroke)
                cheeks
            case .delayed, .vehicleLost, .offline:
                DolShape(kind: .bars(DolFace.squinting)).fill(.white)
            }
        }
    }

    /// Open eyes: a white eye, a basalt pupil and a glint.
    /// Under 26 pt the pupil and glint are under a point and muddy the eye, so
    /// the island draws white eyes only.
    @ViewBuilder
    private func eyes(gaze: CGPoint, radius: CGFloat = 7.4, pupil: CGFloat = 4.3) -> some View {
        let eyes = DolFace.eyes(gaze: gaze, radius: radius, pupil: pupil)
        if size < 26 {
            DolShape(kind: .circles(DolFace.eyes(gaze: .zero, radius: 5.6, pupil: 0).whites)).fill(.white)
        } else {
            DolShape(kind: .circles(eyes.whites)).fill(.white)
            DolShape(kind: .circles(eyes.pupils)).fill(TapsoColor.basalt)
            DolShape(kind: .circles(eyes.glints)).fill(.white)
        }
    }

    /// A tangerine hair pin on the crown: Jeju, and the destination colour,
    /// worn rather than placed beside. The basalt ring keeps it apart from the
    /// rim; the leaf and glint drop under 22 pt.
    @ViewBuilder
    private var tangerinePin: some View {
        if size >= 22 {
            DolShape(kind: .leaf).fill(DolFace.leafGreen)
            DolShape(kind: .bars([DolFace.stem])).fill(DolFace.leafGreen)
        }
        DolShape(kind: .circles([DolFace.pin])).fill(TapsoColor.tangerine)
        DolShape(kind: .circles([DolFace.pin])).stroke(TapsoColor.basalt, lineWidth: max(0.5, 1.6 * unit))
        if size >= 22 {
            DolShape(kind: .circles([DolFace.pinGlint])).fill(.white.opacity(0.55))
        }
    }

    /// Coral cheeks on the calm moments; off in alerts and uncertainty. They are
    /// wide enough (10 units) to stay over a point down to the island's 16 pt.
    @ViewBuilder
    private var cheeks: some View {
        if size >= 16 {
            DolShape(kind: .ellipses(DolFace.blush)).fill(TapsoColor.dolCheek)
        }
    }

    /// A small mouth under the eyes: a smile on the calm moments, a round "oh" when
    /// the stop is next, a wide smile on arrival, a flat line over data that is not
    /// current. Checking has none: 돌이 is looking, not reacting. Under 26 pt the
    /// drawing is the plainer `mini` set; the flat line (under a point) and the arrival
    /// mouth (which merges with the smiling eyes) are left out.
    @ViewBuilder
    private var mouth: some View {
        let small = size < 26
        let stroke = StrokeStyle(lineWidth: max(0.9, (small ? 3.8 : 2.8) * unit), lineCap: .round)
        switch expression {
        case .awake, .ride(.riding), .ride(.prepare):
            DolShape(kind: .arcs([small ? DolFace.miniSmile : DolFace.smile])).stroke(.white, style: stroke)
        case .ride(.nextStop), .ride(.passedDestination):
            DolShape(kind: .circles([small ? DolFace.miniGasp : DolFace.gasp])).fill(.white)
        case .ride(.arrived), .ride(.ended):
            // Under 26 pt the smiling eyes and a mouth run into one squiggle: the eyes alone smile.
            if !small {
                DolShape(kind: .arcs([DolFace.cheer])).stroke(.white, style: stroke)
            }
        case .ride(.delayed), .ride(.vehicleLost), .ride(.offline):
            if !small {
                DolShape(kind: .bars([DolFace.flat])).fill(.white.opacity(0.9))
            }
        case .ride(.checking):
            EmptyView()
        }
    }
}

extension View {
    /// On a Live Activity 돌이 cannot move continuously; ActivityKit animates only the
    /// change between two pushed or updated contents. A new moment is a new identity,
    /// so the pose swaps with a short scale-and-fade; the same moment keeps its identity
    /// and an unchanged (or stale, re-sent) content does not animate at all.
    /// Under Reduce Motion the pose only cross-fades: no scale.
    func dolPoseTransition(_ moment: RideMoment) -> some View {
        modifier(DolPoseTransition(moment: moment))
    }

    /// The count's rolling digits (`numericText`, also honoured by Live Activities).
    /// Under Reduce Motion the new number replaces the old one without rolling.
    func countTransition() -> some View {
        modifier(CountTransition())
    }
}

private struct DolPoseTransition: ViewModifier {
    let moment: RideMoment
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content
            .id(moment)
            .transition(reduceMotion ? .opacity : .opacity.combined(with: .scale(scale: 0.8)))
    }
}

private struct CountTransition: ViewModifier {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content.contentTransition(reduceMotion ? .identity : .numericText())
    }
}

/// 돌이's motion at one instant, a pure function of the clock so every frame
/// is reproducible and nothing is stored. Units are the 72-unit artboard.
struct DolMotion: Equatable {
    /// 1 open, 0 shut. Applies to open eyes; arcs and bars are already shut.
    var openness: CGFloat = 1
    /// Horizontal pupil offset while checking.
    var glance: CGFloat = 0
    /// Resting eyes open for a moment: "still watching".
    var peeking = false
    /// Vertical offset (negative is up) on arrival.
    var hop: CGFloat = 0
    /// Vertical scale of the whole pebble, from its flat bottom.
    var breath: CGFloat = 1

    static let still = DolMotion()

    static let blinkPeriod: Double = 4.2
    static let blinkDuration: Double = 0.16
    static let peekPeriod: Double = 7
    static let peekStart: Double = 5.2
    static let peekDuration: Double = 1.4
    /// Breath depth as a share of the pebble's height. At the ride card's 34 pt the
    /// earlier 2 % was 0.7 pt, under a pixel's worth of change on most frames: a
    /// still picture to the rider (`LIVE_RIDE_RELIABILITY_HOME_V3.md` §7). 4.5 % is
    /// about 1.5 pt, visible without becoming a bounce.
    static let breathDepth: CGFloat = 0.045
    static let breathPeriod: Double = 3.4
    static let hopPeriod: Double = 2.4
    static let hopDuration: Double = 0.5

    init(openness: CGFloat = 1, glance: CGFloat = 0, peeking: Bool = false, hop: CGFloat = 0, breath: CGFloat = 1) {
        self.openness = openness
        self.glance = glance
        self.peeking = peeking
        self.hop = hop
        self.breath = breath
    }

    init(expression: DolBuddy.Expression, time: Double) {
        let moment: RideMoment? = if case let .ride(moment) = expression { moment } else { nil }
        // Delayed, lost, offline and ended are drawn still: 돌이 never looks carefree
        // over data that is not current. Motion means "TAPSO is following the bus".
        if !Self.isStill(moment) {
            breath = 1 - Self.breathDepth * CGFloat(0.5 + 0.5 * sin(2 * .pi * time / Self.breathPeriod))
        }

        switch moment {
        case nil, .checking, .prepare, .nextStop, .passedDestination:
            openness = Self.blink(at: time)
        case .riding:
            let phase = time.truncatingRemainder(dividingBy: Self.peekPeriod)
            peeking = phase >= Self.peekStart && phase < Self.peekStart + Self.peekDuration
            if peeking {
                // Opens with a blink, so the peek reads as waking, not as a cut.
                openness = Self.blinkShape((phase - Self.peekStart) / Self.blinkDuration)
            }
        case .arrived:
            let phase = time.truncatingRemainder(dividingBy: Self.hopPeriod)
            if phase < Self.hopDuration {
                hop = -5 * CGFloat(sin(.pi * phase / Self.hopDuration))
            }
        case .ended, .delayed, .vehicleLost, .offline:
            break
        }
        if moment == .checking {
            // Dwell at each side, then cross: tanh flattens the sine's peaks.
            let swing = tanh(3 * sin(2 * .pi * time / 1.8)) / tanh(3)
            glance = 2.6 * CGFloat(swing)
        }
    }

    /// Moments whose 돌이 does not move at all.
    static func isStill(_ moment: RideMoment?) -> Bool {
        switch moment {
        case .delayed, .vehicleLost, .offline, .ended: true
        default: false
        }
    }

    /// A blink every `blinkPeriod`; every third one is a double blink.
    static func blink(at time: Double) -> CGFloat {
        let cycle = Int(time / blinkPeriod)
        let phase = time.truncatingRemainder(dividingBy: blinkPeriod)
        if phase < blinkDuration {
            return blinkShape(phase / blinkDuration)
        }
        if cycle % 3 == 2, phase >= 0.28, phase < 0.28 + blinkDuration {
            return blinkShape((phase - 0.28) / blinkDuration)
        }
        return 1
    }

    /// 1 → 0 → 1 over progress 0...1; 1 outside it. Never fully 0, so the
    /// shape keeps a hairline instead of vanishing.
    static func blinkShape(_ progress: Double) -> CGFloat {
        guard progress >= 0, progress < 1 else { return 1 }
        return max(0.08, CGFloat(abs(cos(.pi * progress))))
    }
}

/// 돌이's geometry on the 72-unit Figma artboard (`돌이 / V3`).
private enum DolFace {
    struct Dot: Sendable { let x, y, r: CGFloat }
    /// A quadratic arc from (x0, y) through control (cx, cy) to (x1, y).
    struct Arc: Sendable { let x0, x1, y, cx, cy: CGFloat }
    struct Box: Sendable { let x, y, width, height: CGFloat }

    static let pores = [Dot(x: 44, y: 56, r: 1.3), Dot(x: 50, y: 54.5, r: 0.95), Dot(x: 39.5, y: 58, r: 0.8)]
    /// The eyes' height on the artboard: below the middle of the pebble (37), which is
    /// most of what makes a face read as young.
    static let eyeLine: CGFloat = 40
    /// Eye centres: low and 20 units apart (V3 was 16 apart at 37.5).
    static let eyeCentres = [CGPoint(x: 26, y: eyeLine), CGPoint(x: 46, y: eyeLine)]
    static let resting = [Arc(x0: 20, x1: 32, y: 39.5, cx: 26, cy: 45.5), Arc(x0: 40, x1: 52, y: 39.5, cx: 46, cy: 45.5)]
    static let smiling = [Arc(x0: 20, x1: 32, y: 43, cx: 26, cy: 34), Arc(x0: 40, x1: 52, y: 43, cx: 46, cy: 34)]
    static let blush = [Box(x: 9.5, y: 45.5, width: 10, height: 6), Box(x: 52.5, y: 45.5, width: 10, height: 6)]
    static let pin = Dot(x: 55, y: 16, r: 6.4)
    static let pinGlint = Dot(x: 53.2, y: 14.2, r: 1.5)
    static let stem = Box(x: 54.2, y: 8.4, width: 1.6, height: 2.6)
    /// The leaf green of `CitrusDot`.
    static let leafGreen = Color(hex: 0x33BD6E)
    static let squinting = [Box(x: 21, y: 38.3, width: 10, height: 3.4), Box(x: 41, y: 38.3, width: 10, height: 3.4)]
    /// Mouths, centred between the eyes.
    static let smile = Arc(x0: 32.2, x1: 39.8, y: 47, cx: 36, cy: 51.6)
    static let cheer = Arc(x0: 30, x1: 42, y: 46.5, cx: 36, cy: 56)
    static let gasp = Dot(x: 36, y: 49.5, r: 2.5)
    static let flat = Box(x: 32.5, y: 47.4, width: 7, height: 2.4)
    /// The same mouths for the island's 16–24 pt, wide enough to stay over a point.
    static let miniSmile = Arc(x0: 30.5, x1: 41.5, y: 47, cx: 36, cy: 54)
    static let miniGasp = Dot(x: 36, y: 50, r: 3.4)
    /// The rail marker's face: larger, plainer eyes and pin that survive 16 pt.
    static let markerEyes = [Dot(x: 25, y: 39, r: 6.8), Dot(x: 47, y: 39, r: 6.8)]
    static let markerSquint = [Box(x: 17, y: 36.5, width: 15, height: 6), Box(x: 40, y: 36.5, width: 15, height: 6)]
    static let markerPin = Dot(x: 56, y: 15, r: 8.5)
    /// A simple smile survives the small rail size; unavailable data stays neutral.
    static let markerSmile = [Arc(x0: 30.5, x1: 41.5, y: 48, cx: 36, cy: 55)]
    static let markerBlush = [Box(x: 7.5, y: 45, width: 11, height: 6.5), Box(x: 53.5, y: 45, width: 11, height: 6.5)]

    /// Whites, pupils and glints for a gaze (artboard units from a pupil that
    /// sits slightly down and in, looking at the rider).
    static func eyes(gaze: CGPoint, radius: CGFloat, pupil: CGFloat) -> (whites: [Dot], pupils: [Dot], glints: [Dot]) {
        let reach = max(0, radius - pupil - 0.6)
        let dx = min(reach, max(-reach, 0.8 + gaze.x))
        let dy = min(reach, max(-reach, 1 + gaze.y))
        let whites = eyeCentres.map { Dot(x: $0.x, y: $0.y, r: radius) }
        let pupils = eyeCentres.map { Dot(x: $0.x + dx, y: $0.y + dy, r: pupil) }
        let glints = pupils.map { Dot(x: $0.x + $0.r * 0.35, y: $0.y - $0.r * 0.4, r: $0.r * 0.36) }
        return (whites, pupils, glints)
    }
}

private struct DolShape: Shape {
    enum Kind: Sendable {
        case body, sheen, leaf
        case circles([DolFace.Dot])
        case arcs([DolFace.Arc])
        case ellipses([DolFace.Box])
        case bars([DolFace.Box])
    }

    let kind: Kind

    func path(in rect: CGRect) -> Path {
        var path = Path()
        switch kind {
        case .body:
            // A dome on a flat base, 60 wide and 50 tall, its crown a little left of
            // centre so it stays a pebble and not a circle.
            path.move(to: CGPoint(x: 34, y: 12))
            path.addCurve(to: CGPoint(x: 66, y: 39), control1: CGPoint(x: 50, y: 11), control2: CGPoint(x: 66, y: 22))
            path.addCurve(to: CGPoint(x: 37, y: 62), control1: CGPoint(x: 66, y: 54), control2: CGPoint(x: 54, y: 62))
            path.addCurve(to: CGPoint(x: 6, y: 40), control1: CGPoint(x: 19, y: 62), control2: CGPoint(x: 6, y: 55))
            path.addCurve(to: CGPoint(x: 34, y: 12), control1: CGPoint(x: 6, y: 24), control2: CGPoint(x: 18, y: 13))
            path.closeSubpath()
        case .sheen:
            path.move(to: CGPoint(x: 14, y: 29))
            path.addCurve(to: CGPoint(x: 33, y: 16.5), control1: CGPoint(x: 17, y: 22), control2: CGPoint(x: 24, y: 17))
            path.addCurve(to: CGPoint(x: 17.5, y: 31), control1: CGPoint(x: 26, y: 19.5), control2: CGPoint(x: 20, y: 24))
            path.addCurve(to: CGPoint(x: 14, y: 29), control1: CGPoint(x: 16.8, y: 32.6), control2: CGPoint(x: 13.6, y: 31.6))
            path.closeSubpath()
        case .leaf:
            path.move(to: CGPoint(x: 58.5, y: 9.5))
            path.addCurve(to: CGPoint(x: 67.5, y: 7), control1: CGPoint(x: 61, y: 6), control2: CGPoint(x: 65.5, y: 5.5))
            path.addCurve(to: CGPoint(x: 58.5, y: 9.5), control1: CGPoint(x: 65.5, y: 10), control2: CGPoint(x: 61.5, y: 11))
            path.closeSubpath()
        case let .circles(dots):
            for dot in dots {
                path.addEllipse(in: CGRect(x: dot.x - dot.r, y: dot.y - dot.r, width: dot.r * 2, height: dot.r * 2))
            }
        case let .arcs(arcs):
            for arc in arcs {
                path.move(to: CGPoint(x: arc.x0, y: arc.y))
                path.addQuadCurve(to: CGPoint(x: arc.x1, y: arc.y), control: CGPoint(x: arc.cx, y: arc.cy))
            }
        case let .ellipses(boxes):
            for box in boxes {
                path.addEllipse(in: CGRect(x: box.x, y: box.y, width: box.width, height: box.height))
            }
        case let .bars(boxes):
            for box in boxes {
                path.addRoundedRect(
                    in: CGRect(x: box.x, y: box.y, width: box.width, height: box.height),
                    cornerSize: CGSize(width: box.height / 2, height: box.height / 2)
                )
            }
        }
        let scale = CGAffineTransform(translationX: rect.minX, y: rect.minY)
            .scaledBy(x: rect.width / 72, y: rect.height / 72)
        return path.applying(scale)
    }
}

/// The stop rail: TAPSO's one signature device. Figma: `JourneyRail / V2`, marker per
/// `LIVE_RIDE_RELIABILITY_HOME_V3.md` §8, waiting zone per `docs/beta/DESIGN_DIRECTION.md`.
///
/// Every part is a fact, not decoration:
/// - each bead on the track is a real stop of the rider's ride (up to `maxBeads`);
/// - 돌이 is the confirmed bus, placed where the evidence puts it
///   (`progress(remaining:total:)`), moving only when a new answer arrives;
/// - while the bus has not reached the boarding stop (`stopsBeforeBoarding`), 돌이
///   waits in a dashed zone *before* the boarding ring, so "coming" and "aboard"
///   are two different pictures, not one number with two meanings;
/// - the tangerine dot is the destination.
///
/// Nothing advances the marker between answers, and a jump of two stops is one
/// slide, not an invented stop in between. Between two stops the marker stands where
/// the bus's own GPS point was last observed (`RideBetweenStops`), never where a
/// clock would put it. With Reduce Motion it jumps.
struct JourneyRail: View {
    /// 0 at boarding, 1 at the destination.
    let progress: Double
    let role: RideColorRole
    /// Stops the bus still has to travel to reach the boarding stop; `nil` once the rider can be aboard.
    var stopsBeforeBoarding: Int? = nil
    /// Stops in the ride, for the beads; `0` draws none.
    var totalStops: Int = 0
    var trackColor: Color = TapsoColor.separator
    var height: CGFloat = 10

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// How long the marker takes to reach a new position.
    static let moveDuration: Double = 0.7
    /// Beyond this many stops the beads would crowd; the track is drawn plain.
    static let maxBeads = 16
    /// The waiting zone never takes more than this share of the rail.
    static let waitingShare: CGFloat = 0.26

    var body: some View {
        GeometryReader { proxy in
            let marker = height + 8
            let track = height / 2.5
            let waitingWidth = stopsBeforeBoarding == nil ? 0 : min(proxy.size.width * Self.waitingShare, 84)
            let rideStart = waitingWidth
            let rideWidth = max(0, proxy.size.width - rideStart)
            let clamped = stopsBeforeBoarding == nil ? min(max(progress, 0), 1) : 0
            let travel = max(0, rideWidth - marker)
            ZStack(alignment: .leading) {
                if waitingWidth > 0 {
                    // Road the rider is not on yet: dashed, never filled.
                    Path { path in
                        path.move(to: CGPoint(x: track / 2, y: track / 2))
                        path.addLine(to: CGPoint(x: waitingWidth, y: track / 2))
                    }
                    .stroke(trackColor, style: StrokeStyle(lineWidth: track, lineCap: .round, dash: [track * 1.2, track * 1.4]))
                    .frame(width: waitingWidth, height: track)
                    Circle()
                        .strokeBorder(TapsoColor.journey(role), lineWidth: max(1.5, track / 2))
                        .frame(width: track * 2.6, height: track * 2.6)
                        .offset(x: rideStart - track * 1.3)
                }
                Capsule().fill(trackColor)
                    .frame(width: rideWidth, height: track)
                    .offset(x: rideStart)
                if stopsBeforeBoarding == nil {
                    Capsule().fill(TapsoColor.journey(role))
                        .frame(width: max(marker / 2, travel * clamped + marker / 2), height: track)
                        .offset(x: rideStart)
                }
                beads(rideStart: rideStart, travel: travel, marker: marker, track: track, progress: clamped)
                CitrusDot(size: height)
                    .offset(x: proxy.size.width - height)
                DolRailMarker(size: marker, role: role, waiting: stopsBeforeBoarding != nil)
                    .offset(x: markerOffset(waitingWidth: waitingWidth, marker: marker, rideStart: rideStart, travel: travel, progress: clamped))
            }
            .frame(maxHeight: .infinity)
            .animation(reduceMotion ? nil : .smooth(duration: Self.moveDuration), value: clamped)
            .animation(reduceMotion ? nil : .smooth(duration: Self.moveDuration), value: stopsBeforeBoarding)
        }
        .frame(height: height + 8)
        .accessibilityHidden(true)
    }

    /// One bead per stop between boarding and destination (the ends are the ring and the dot).
    @ViewBuilder
    private func beads(rideStart: CGFloat, travel: CGFloat, marker: CGFloat, track: CGFloat, progress: Double) -> some View {
        if totalStops > 1, totalStops <= Self.maxBeads {
            ForEach(1..<totalStops, id: \.self) { index in
                let fraction = Double(index) / Double(totalStops)
                Circle()
                    .fill(stopsBeforeBoarding == nil && fraction <= progress ? TapsoColor.journey(role) : trackColor)
                    .frame(width: track + 3, height: track + 3)
                    .offset(x: rideStart + travel * fraction + marker / 2 - (track + 3) / 2)
            }
        }
    }

    private func markerOffset(waitingWidth: CGFloat, marker: CGFloat, rideStart: CGFloat, travel: CGFloat, progress: Double) -> CGFloat {
        if let ahead = stopsBeforeBoarding {
            // Closer to the ring as the bus nears the stop; four or more stops out it waits at the start.
            let nearness = max(0, 1 - Double(ahead) / 4)
            return max(0, waitingWidth - marker * 1.1) * nearness
        }
        return rideStart + travel * progress
    }

    /// An unknown count (`-1`) is no progress at all, never "at the destination".
    /// `towardNext` (0…0.9) places the marker between this count and the next one when the
    /// bus's position between the two stops was observed (`RideBetweenStops`).
    static func progress(remaining: Int, total: Int, towardNext: Double = 0) -> Double {
        RideBetweenStops.railProgress(remaining: remaining, total: total, towardNext: towardNext)
    }
}

/// The compact island's ride: 돌이 walking a short road to the tangerine destination.
///
/// The compact leading region is about 50 pt wide, too short for `JourneyRail`'s beads
/// and waiting zone, so this draws only what still reads there: a road, the part
/// already travelled in the moment's colour, the destination, and 돌이 where the
/// evidence puts the bus (`JourneyRail.progress`). As on the rail, nothing moves
/// 돌이 between answers. How a new position arrives is the system's: Apple's
/// ActivityKit documentation says a Live Activity "ignores any animation modifiers"
/// and "uses the system's animation timing instead", so this view sets none.
struct DolIslandRide: View {
    /// 0 at boarding, 1 at the destination.
    let progress: Double
    let moment: RideMoment
    var width: CGFloat = 48
    var dol: CGFloat = 18

    static let road: CGFloat = 2.5
    static let destination: CGFloat = 7

    /// 돌이's left edge for a progress, so tests can hold the geometry to account.
    static func offset(progress: Double, width: CGFloat, dol: CGFloat) -> CGFloat {
        let travel = max(0, width - dol - destination / 2)
        return travel * CGFloat(min(max(progress, 0), 1))
    }

    var body: some View {
        let role = RideGuidancePolicy.colorRole(for: moment)
        let x = Self.offset(progress: progress, width: width, dol: dol)
        // 돌이's flat base is at 62/72 of its height: the road runs just under it.
        let roadY = dol * 62 / 72 - Self.road / 2
        ZStack(alignment: .topLeading) {
            Capsule().fill(.white.opacity(0.22))
                .frame(width: width - Self.destination / 2, height: Self.road)
                .offset(y: roadY)
            Capsule().fill(TapsoColor.journey(role))
                .frame(width: x + dol / 2, height: Self.road)
                .offset(y: roadY)
            CitrusDot(size: Self.destination)
                .offset(x: width - Self.destination, y: roadY + Self.road / 2 - Self.destination / 2)
            DolBuddy(moment: moment, size: dol)
                .dolPoseTransition(moment)
                .offset(x: x)
        }
        .frame(width: width, height: dol, alignment: .topLeading)
        .accessibilityHidden(true)
    }
}

/// 돌이 reduced to a rail marker (16–18 pt): the basalt pebble, a rim in the
/// moment's colour, two bold eyes and the tangerine pin. The sheen and pores of
/// `DolBuddy` are under a point at this size and are left out rather than shrunk
/// into noise. A small smile and cheeks appear for reliable states; uncertain
/// data stays neutral, with squinting for degraded data.
struct DolRailMarker: View {
    let size: CGFloat
    let role: RideColorRole
    /// The bus is still on its way: 돌이 is drawn with a dashed rim, off the ride.
    var waiting = false

    var body: some View {
        let unit = size / 72
        ZStack {
            DolShape(kind: .body).fill(TapsoColor.basalt)
            DolShape(kind: .body).stroke(
                TapsoColor.journey(role),
                style: StrokeStyle(lineWidth: max(1.5, 6 * unit), dash: waiting ? [max(2, 9 * unit), max(1.5, 6 * unit)] : [])
            )
            if role == .journeyDegraded {
                DolShape(kind: .bars(DolFace.markerSquint)).fill(.white)
            } else {
                DolShape(kind: .circles(DolFace.markerEyes)).fill(.white)
            }
            if role != .journeyDegraded && role != .journeyChecking {
                DolShape(kind: .arcs(DolFace.markerSmile))
                    .stroke(.white, style: StrokeStyle(lineWidth: 3.8 * unit, lineCap: .round))
                DolShape(kind: .ellipses(DolFace.markerBlush)).fill(TapsoColor.dolCheek)
            }
            DolShape(kind: .circles([DolFace.markerPin])).fill(TapsoColor.tangerine)
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

enum RideText {
    /// `language` is a journey language (`TapsoActivityAttributes.language`). A Live Activity
    /// renders in the widget extension's process, whose language can differ from the one the
    /// ride started in; `.environment(\.locale)` reaches only `Text(LocalizedStringKey)`, so
    /// strings built here read the matching `.lproj` directly. Without one, or for a language
    /// the bundle lacks, they follow the process.
    static func string(_ key: String, language: String? = nil) -> String {
        if let bundle = bundle(for: language) {
            return bundle.localizedString(forKey: key, value: nil, table: nil)
        }
        return String(localized: String.LocalizationValue(key))
    }

    private static func bundle(for language: String?) -> Bundle? {
        guard let language, let path = Bundle.main.path(forResource: language, ofType: "lproj") else { return nil }
        return Bundle(path: path)
    }

    /// The catalog counts route variants, never vehicles currently approaching.
    static func routeCount(_ count: Int, language: String? = nil) -> String {
        String(format: string(countKey("search.catalog.routes", count), language: language), count)
    }

    /// A published `HH:MM` as a wall clock: "24:30" reads "다음날 00:30", never a 24th hour.
    static func clock(_ time: String, language: String? = nil, departure: Date? = nil, now: Date = Date()) -> String {
        let shown = TimetableClock.display(time)
        if let departure {
            var calendar = Calendar(identifier: .gregorian)
            calendar.timeZone = TimeZone(identifier: "Asia/Seoul")!
            if calendar.startOfDay(for: departure) <= calendar.startOfDay(for: now) { return shown.text }
        }
        return shown.nextDay ? String(format: string("route.timetable.nextDay", language: language), shown.text) : shown.text
    }

    /// A distance for reading at a glance: to 50 m under a kilometre, to 0.1 km above.
    /// The digits are exact enough for a sum of straight lines between stops, no more.
    static func distance(_ meters: Int, language: String? = nil) -> String {
        if meters < 1000 {
            return String(format: string("distance.m", language: language), max(50, Int((Double(meters) / 50).rounded()) * 50))
        }
        return String(format: string("distance.km", language: language), String(format: "%.1f", Double(meters) / 1000))
    }

    /// The singular variant (`<key>.one`) for a count of one, so English never says "1 stops".
    static func countKey(_ key: String, _ count: Int) -> String {
        count == 1 ? key + ".one" : key
    }

    /// The moment's detail line. Past the stop it names the stop to get off at when the
    /// ride knows it (`PassedStopRescue`), so the app, Lock Screen and island say the same.
    static func detail(_ guidance: RideGuidance, exitStopName: String? = nil, language: String? = nil) -> String {
        if guidance.moment == .passedDestination, let exitStopName, !exitStopName.isEmpty {
            return String(format: string("rescue.exitAt", language: language), exitStopName)
        }
        return string(guidance.copy.detail, language: language)
    }

    /// VoiceOver sentence for a ride: the count only when it is safe to act on.
    static func accessibilitySummary(
        guidance: RideGuidance,
        routeNumber: String,
        destination: String,
        remainingStops: Int,
        exitStopName: String? = nil,
        language: String? = nil
    ) -> String {
        func string(_ key: String) -> String { Self.string(key, language: language) }
        let headline = string(guidance.copy.headline)
        let detail = Self.detail(guidance, exitStopName: exitStopName, language: language)
        // An estimated count is read out as one ("예상 위치. …"), as every surface draws it.
        let summary = summaryText(guidance: guidance, routeNumber: routeNumber, destination: destination, remainingStops: remainingStops, headline: headline, detail: detail, string: string)
        return guidance.isEstimated ? string("ride.predicted.eyebrow") + ". " + summary : summary
    }

    private static func summaryText(
        guidance: RideGuidance,
        routeNumber: String,
        destination: String,
        remainingStops: Int,
        headline: String,
        detail: String,
        string: (String) -> String
    ) -> String {
        if let ahead = guidance.stopsBeforeBoarding, guidance.count != .hidden {
            // Waiting: the number is how far the bus is from the rider, never a ride count.
            return String(format: string(countKey("a11y.ride.waiting", ahead)), routeNumber, destination, ahead, headline, detail)
        }
        switch guidance.count {
        case .live:
            return String(format: string(countKey("a11y.ride.live", remainingStops)), routeNumber, destination, remainingStops, headline, detail)
        case .lastKnown:
            return String(format: string(countKey("a11y.ride.lastKnown", remainingStops)), routeNumber, destination, remainingStops, headline, detail)
        case .hidden:
            return String(format: string("a11y.ride.hidden"), routeNumber, destination, headline, detail)
        }
    }
}
