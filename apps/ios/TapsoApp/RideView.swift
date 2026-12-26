import SwiftUI
import TapsoTransit

/// The ride. Remaining stops first, then the destination, then what to do.
/// Riding, two stops, next stop and arrival are four different layouts, not
/// one counter. Figma: `04 iOS — RIDE` › `iOS — RIDE · Product V2` (`157:10`).
struct RideView: View {
    @Bindable var model: TapsoAppModel
    @State private var confirmingEnd = false
    @State private var showingDiagnostics = false
    /// Its own flag: Home under the navigation stack presents from `model.isFeedbackPresented`.
    @State private var showingFeedback = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        NavigationStack {
            ScrollView {
                let notice = Self.primaryNotice(
                    ended: model.liveRideEndedByServer,
                    failure: model.isLiveRide ? model.liveFailure : nil,
                    guidance: model.guidance, resumed: model.resumedAfterRelaunch
                )
                if notice == .failure, let failure = model.liveFailure {
                    LiveFailureNotice(failure: failure)
                        .padding(.horizontal, TapsoSpace.gutter)
                        .padding(.top, TapsoSpace.md)
                }
                if notice == .ended {
                    NoticeCard(
                        systemImage: "stop.circle",
                        title: "live.ride.ended.title",
                        message: "live.ride.ended.body",
                        tint: TapsoColor.journeyDegraded,
                        actionTitle: "ride.end.action",
                        action: { Task { await model.cancelRide() } }
                    )
                    .padding(.horizontal, TapsoSpace.gutter)
                    .padding(.top, TapsoSpace.md)
                } else if let guidance = model.guidance {
                    RideContent(
                        snapshot: RideSnapshot(model: model, guidance: guidance),
                        onFinish: { Task { await model.finishRide() } },
                        onMapSearch: { app in
                            guard let request = model.rescueMapRequest(for: app) else { return }
                            Task { await model.openMapApp(request) }
                        },
                        onDismissResume: { model.dismissResumeNotice() },
                        onKeepAlive: { model.setRideKeepAlive($0) },
                        primaryNotice: notice
                    )
                    .animation(TapsoMotion.animation(TapsoMotion.emphasis, reduceMotion: reduceMotion), value: guidance.moment)
                }
                // A hybrid ride without Precise Location continues on official progress alone; say so plainly.
                if model.isLiveRide, model.hybridTrackingEnabled, model.ridePrecision == .reducedAccuracy {
                    Label("ride.location.approximate", systemImage: "location.slash")
                        .font(.tapso(.footnote))
                        .foregroundStyle(TapsoColor.textSecondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, TapsoSpace.gutter)
                        .padding(.bottom, TapsoSpace.md)
                        .accessibilityIdentifier("ride-location-approximate")
                }
            }
            .refreshable { await model.recheckRidePosition() }
            .background(TapsoColor.backgroundPrimary)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .principal) {
                    HStack(spacing: TapsoSpace.xs) {
                        RouteBadge(number: model.routeNumber, role: model.guidance?.colorRole ?? .journeyActive, compact: true)
                        Text(verbatim: model.destinationName)
                            .font(.tapso(.subheadline, .semibold))
                            .lineLimit(1)
                    }
                    .accessibilityElement(children: .combine)
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
                        if model.isLiveRide {
                            Button("ride.refresh", systemImage: "arrow.clockwise") {
                                Task { await model.recheckRidePosition() }
                            }
                            .disabled(model.isRecheckingPosition)
                        }
                        #if DEBUG || TAPSO_FIELD_TOOLS
                        Button("feedback.entry", systemImage: "exclamationmark.bubble") { showingFeedback = true }
                        if model.isLiveRide {
                            Button("ride.menu.trace", systemImage: "waveform.path") { showingDiagnostics = true }
                            // Field validation: tap the moment the bus passes a stop (RideTrace `ground_truth_stop`).
                            Button("ride.menu.markStop", systemImage: "mappin.and.ellipse") { model.markPhysicalStopPassage() }
                        }
                        #endif
                        if !model.isLiveRide {
                            Button("ride.menu.demo", systemImage: "testtube.2") { model.isDemoPanelPresented = true }
                        }
                        Button("ride.menu.end", systemImage: "xmark.circle", role: .destructive) { confirmingEnd = true }
                    } label: {
                        Image(systemName: "ellipsis.circle")
                            .frame(width: TapsoSize.minimumTouch, height: TapsoSize.minimumTouch)
                    }
                    .accessibilityLabel(Text("ride.menu"))
                }
            }
            .safeAreaInset(edge: .bottom) {
                if model.guidance?.moment != .arrived, model.guidance?.moment != .passedDestination {
                    Button("ride.end") { confirmingEnd = true }
                        .buttonStyle(SecondaryButtonStyle(foreground: TapsoColor.textSecondary))
                        .padding(.horizontal, TapsoSpace.gutter)
                        .padding(.bottom, TapsoSpace.xs)
                        .background(TapsoColor.backgroundPrimary)
                }
            }
            .overlay(alignment: .top) {
                if model.isRecheckingPosition {
                    ProgressView("ride.refreshing")
                        .padding(TapsoSpace.sm)
                        .background(TapsoColor.backgroundSecondary, in: Capsule())
                }
            }
            .sheet(isPresented: $showingFeedback) { FeedbackView(model: model) }
            .sheet(isPresented: $showingDiagnostics) {
                #if DEBUG || TAPSO_FIELD_TOOLS
                NavigationStack {
                    ScrollView {
                        VStack(alignment: .leading, spacing: TapsoSpace.md) {
                            Text(verbatim: TapsoBuild.identity().line)
                                .font(.tapso(.footnote).monospacedDigit())
                            Text(verbatim: model.rideTrace.text)
                                .font(.system(.caption2, design: .monospaced))
                                .textSelection(.enabled)
                            if !model.hybridDiagnosticLines.isEmpty {
                                Text(verbatim: "Hybrid engine\n" + model.hybridDiagnosticLines.joined(separator: "\n"))
                                    .font(.system(.caption2, design: .monospaced))
                                    .textSelection(.enabled)
                            }
                        }
                        .padding()
                    }
                    .navigationTitle("ride.trace.title")
                    .toolbar {
                        ToolbarItem(placement: .confirmationAction) {
                            ShareLink(item: model.rideTrace.text, preview: SharePreview("TAPSO ride trace")) {
                                Label("ride.trace.share", systemImage: "square.and.arrow.up")
                            }
                        }
                    }
                }
                #endif
            }
            .confirmationDialog(Text("ride.end.confirm"), isPresented: $confirmingEnd, titleVisibility: .visible) {
                Button("ride.end.action", role: .destructive) { Task { await model.cancelRide() } }
                Button("common.keepRiding", role: .cancel) {}
            }
            .sheet(isPresented: $model.isDemoPanelPresented) {
                DemoControlsView(model: model)
                    .presentationDetents([.medium])
            }
        }
    }
}

extension RideView {
    enum PrimaryNotice: Equatable { case ended, failure, status, resumed, none }

    /// Terminal sessions have no current progress. Guidance already describes a
    /// transient outage. A resume confirmation must never push an alighting cue down.
    static func primaryNotice(ended: Bool, failure: TransitAPIFailure?,
                              guidance: RideGuidance?, resumed: Bool) -> PrimaryNotice {
        if ended { return .ended }
        if let failure, showsFailureNotice(failure, trust: guidance?.trust) { return .failure }
        guard let guidance else { return .none }
        switch guidance.moment {
        case .delayed, .vehicleLost, .offline, .checking: return .status
        case .prepare, .nextStop, .arrived, .passedDestination, .ended: return .none
        default: return resumed ? .resumed : .none
        }
    }

    /// Whether a live failure deserves its own notice beside the guidance.
    /// Never when the guidance already carries a rechecking or unavailable word
    /// for a transient failure: that would be the same problem said twice.
    static func showsFailureNotice(_ failure: TransitAPIFailure, trust: RideTrust?) -> Bool {
        guard failure.isTransient else { return true }
        switch trust {
        case .rechecking, .unavailable: return false
        case .live, .estimated, nil: return true
        }
    }
}

/// Everything the ride screen shows, as plain values. The screen and the
/// snapshot tests build the same content from it.
struct RideSnapshot {
    let guidance: RideGuidance
    let routeNumber: String
    let destinationName: String
    let remainingStops: Int
    let totalStops: Int
    /// 0…0.9 of the way to the next stop, when the server observed it (`RideBetweenStops`).
    var towardNextStop: Double? = nil
    let currentStopName: String
    let upcomingStops: [String]
    let plate: String?
    let liveActivityUnavailable: Bool
    let resumed: Bool
    let mapHandoffFailed: MapApp?
    /// Past the stop: the Rescue plan for the way back.
    let rescue: PassedStopAdvice?
    let kakaoAvailable: Bool
    /// What keeps the Lock Screen current while TAPSO is closed, said plainly on the ride screen.
    let backgroundUpdates: BackgroundUpdates
    /// The rider asked to keep going when closed, and location access was refused.
    let keepAliveDenied: Bool

    enum BackgroundUpdates: Equatable {
        /// The synthetic demo plays only while the app is open.
        case demo
        /// A live ride without a registered push token: updates arrive while TAPSO is open.
        case liveForegroundOnly
        /// The rider asked TAPSO to keep going when closed (`RideKeepAlive`).
        case liveKeepAlive
        /// The server accepted the Live Activity push token and updates it in the background.
        case livePush
    }

    @MainActor
    init(model: TapsoAppModel, guidance: RideGuidance) {
        self.init(
            guidance: guidance,
            routeNumber: model.routeNumber,
            destinationName: model.destinationName,
            remainingStops: model.remainingStops,
            totalStops: model.totalStops,
            towardNextStop: model.towardNextStop,
            currentStopName: model.currentStopName,
            upcomingStops: model.upcomingStopNames,
            plate: model.vehiclePlate,
            liveActivityUnavailable: model.liveActivityUnavailable,
            resumed: model.resumedAfterRelaunch,
            mapHandoffFailed: model.mapHandoffFailed,
            rescue: model.passedStopAdvice,
            kakaoAvailable: model.rescueMapRequest(for: .kakaoMap) != nil,
            backgroundUpdates: !model.isLiveRide ? .demo
                : model.liveActivityPushRegistered ? .livePush
                : model.keepAliveEnabled ? .liveKeepAlive : .liveForegroundOnly,
            keepAliveDenied: model.keepAliveDenied
        )
    }

    init(
        guidance: RideGuidance,
        routeNumber: String,
        destinationName: String,
        remainingStops: Int,
        totalStops: Int,
        towardNextStop: Double? = nil,
        currentStopName: String,
        upcomingStops: [String],
        plate: String?,
        liveActivityUnavailable: Bool = false,
        resumed: Bool = false,
        mapHandoffFailed: MapApp? = nil,
        rescue: PassedStopAdvice? = nil,
        kakaoAvailable: Bool = false,
        backgroundUpdates: BackgroundUpdates = .demo,
        keepAliveDenied: Bool = false
    ) {
        self.guidance = guidance
        self.routeNumber = routeNumber
        self.destinationName = destinationName
        self.remainingStops = remainingStops
        self.totalStops = totalStops
        self.towardNextStop = towardNextStop
        self.currentStopName = currentStopName
        self.upcomingStops = upcomingStops
        self.plate = plate
        self.liveActivityUnavailable = liveActivityUnavailable
        self.resumed = resumed
        self.mapHandoffFailed = mapHandoffFailed
        self.rescue = rescue
        self.kakaoAvailable = kakaoAvailable
        self.backgroundUpdates = backgroundUpdates
        self.keepAliveDenied = keepAliveDenied
    }
}

struct RideContent: View {
    let snapshot: RideSnapshot

    private var closeAppKey: LocalizedStringKey {
        switch snapshot.backgroundUpdates {
        case .demo: "ride.closeApp"
        case .liveForegroundOnly: "ride.closeApp.live"
        case .liveKeepAlive: "ride.keepAlive.on"
        case .livePush: "ride.closeApp.livePush"
        }
    }
    let onFinish: () -> Void
    let onMapSearch: (MapApp) -> Void
    let onDismissResume: () -> Void
    var onKeepAlive: (Bool) -> Void = { _ in }

    var primaryNotice: RideView.PrimaryNotice? = nil

    private var guidance: RideGuidance { snapshot.guidance }

    var body: some View {
        VStack(alignment: .leading, spacing: TapsoSpace.lg) {
            let notice = primaryNotice ?? RideView.primaryNotice(
                ended: false, failure: nil, guidance: guidance, resumed: snapshot.resumed
            )
            if notice == .resumed {
                NoticeCard(
                    systemImage: "arrow.clockwise.circle",
                    title: "ride.resumed.title",
                    message: "ride.resumed.body",
                    tint: TapsoColor.decorative,
                    actionTitle: "common.ok",
                    action: onDismissResume
                )
            }

            if notice == .status {
                StatusBanner(guidance: guidance)
            }

            RideHeroCard(snapshot: snapshot, onFinish: onFinish, onMapSearch: onMapSearch)
            if snapshot.resumed && notice != .resumed {
                Button(action: onDismissResume) {
                    Label("ride.resumed.title", systemImage: "arrow.clockwise.circle")
                        .frame(minHeight: TapsoSize.minimumTouch)
                }
                .accessibilityHint(Text("common.ok"))
            }

            if let plate = snapshot.plate {
                // The bus the rider confirmed, named as such rather than a loose number between cards.
                Label {
                    Text(verbatim: plate)
                        .monospacedDigit()
                } icon: {
                    Image(systemName: "bus")
                }
                .font(.tapso(.footnote, .semibold))
                .foregroundStyle(TapsoColor.textSecondary)
                .padding(.leading, TapsoSpace.md)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(Text(String(format: RideText.string("a11y.trust.plate"), plate.filter(\.isNumber))))
            }

            if ![.arrived, .passedDestination, .ended].contains(guidance.moment), guidance.count != .hidden {
                StopLadder(
                    current: snapshot.currentStopName,
                    upcoming: snapshot.upcomingStops,
                    role: guidance.colorRole
                )
            }

            if let failed = snapshot.mapHandoffFailed {
                NoticeCard(
                    systemImage: "map",
                    title: "handoff.failed.title",
                    message: LocalizedStringKey("handoff.failed." + failed.rawValue),
                    tint: TapsoColor.journeyDegraded
                )
            }

            footer
        }
        .padding(.horizontal, TapsoSpace.gutter)
        .padding(.vertical, TapsoSpace.md)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder
    private var footer: some View {
        if snapshot.liveActivityUnavailable {
            NoticeCard(
                systemImage: "iphone.slash",
                title: "ride.liveActivityOff.title",
                message: "ride.liveActivityOff.body",
                tint: TapsoColor.journeyDegraded
            )
        } else if snapshot.backgroundUpdates == .liveForegroundOnly || snapshot.backgroundUpdates == .liveKeepAlive,
                  [.riding, .prepare].contains(guidance.moment) {
            keepAliveCard
        } else if guidance.moment == .riding {
            Label(closeAppKey, systemImage: "iphone.gen3.radiowaves.left.and.right")
                .font(.tapso(.footnote))
                .foregroundStyle(TapsoColor.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    /// Without push, the rider chooses whether TAPSO keeps going when closed (`RideKeepAlive`).
    private var keepAliveCard: some View {
        let on = snapshot.backgroundUpdates == .liveKeepAlive
        return TapsoCard {
            VStack(alignment: .leading, spacing: TapsoSpace.xs) {
                Toggle(isOn: Binding(get: { on }, set: { onKeepAlive($0) })) {
                    Label("ride.keepAlive.title", systemImage: "lock.iphone")
                        .font(.tapso(.subheadline, .semibold))
                        .foregroundStyle(TapsoColor.textPrimary)
                }
                .tint(TapsoColor.journeyActive)
                .accessibilityIdentifier("ride-keep-alive")
                Text(on ? "ride.keepAlive.on" : "ride.closeApp.live")
                    .font(.tapso(.footnote))
                    .foregroundStyle(TapsoColor.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                if snapshot.keepAliveDenied {
                    Text("ride.keepAlive.denied")
                        .font(.tapso(.footnote, .semibold))
                        .foregroundStyle(TapsoColor.journeyNext)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }
}

/// The moment-specific hero. Figma: `RideHero / V2` variants.
struct RideHeroCard: View {
    let snapshot: RideSnapshot
    let onFinish: () -> Void
    let onMapSearch: (MapApp) -> Void

    @ScaledMetric(relativeTo: .largeTitle) private var numeralSize = TapsoType.heroNumeralBase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// A last-known count is dimmed so it never reads as current, and still clears the 3:1
    /// that large text needs on the ride card: 4.0:1 in light appearance, 5.9:1 in dark.
    /// At the earlier 45 % the light card read 2.9:1.
    static let lastKnownOpacity: Double = 0.55

    /// Whether the ride card's 돌이 moves at all. Not while the signals disagree; the
    /// stale moments are drawn still by `DolMotion` itself.
    static func animatesDol(_ moment: RideMoment) -> Bool {
        moment != .checking
    }

    private var guidance: RideGuidance { snapshot.guidance }
    private var fill: Color { TapsoColor.journey(guidance.colorRole) }
    private var onFill: Color { TapsoColor.onJourney(guidance.colorRole) }

    var body: some View {
        Group {
            switch guidance.moment {
            case .prepare: prepare
            case .nextStop: nextStop
            case .arrived: arrived
            case .passedDestination: passed
            default: riding
            }
        }
        .accessibilityElement(children: .contain)
    }

    /// "How is my ride going?" A big count, calm colour.
    private var riding: some View {
        VStack(alignment: .leading, spacing: TapsoSpace.sm) {
            if guidance.isEstimated {
                Text("ride.predicted.eyebrow")
                    .font(.tapso(.caption))
                    .foregroundStyle(TapsoColor.textSecondary)
            }
            if guidance.isWaiting {
                // The confirmed bus has not reached the boarding stop: the number below is how
                // far the bus still is from the rider, never a ride already under way.
                VStack(alignment: .leading, spacing: 2) {
                    Label {
                        Text("ride.waiting.headline")
                    } icon: {
                        Image(systemName: "bus")
                    }
                    .font(.tapso(.headline))
                    .foregroundStyle(TapsoColor.mintDeep)
                    Text("ride.waiting.detail")
                        .font(.tapso(.footnote))
                        .foregroundStyle(TapsoColor.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .accessibilityIdentifier("ride-waiting")
            }
            if guidance.count == .hidden {
                // Signals disagree: no number to act on until they agree again.
                Text(String(format: RideText.string("ride.toDestination"), snapshot.destinationName))
                    .font(.tapso(.title2, .bold))
                    .foregroundStyle(TapsoColor.textPrimary)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                ViewThatFits(in: .horizontal) {
                    HStack(alignment: .firstTextBaseline, spacing: TapsoSpace.xs) {
                        numeral
                        countLabels
                    }
                    VStack(alignment: .leading, spacing: 0) {
                        numeral
                        countLabels
                    }
                }
            }
            if guidance.count != .hidden {
                JourneyRail(
                    progress: JourneyRail.progress(
                        remaining: snapshot.remainingStops, total: snapshot.totalStops,
                        towardNext: RideBetweenStops.drawable(snapshot.towardNextStop, guidance: guidance, remaining: snapshot.remainingStops)
                    ),
                    role: guidance.colorRole,
                    stopsBeforeBoarding: guidance.stopsBeforeBoarding,
                    totalStops: snapshot.totalStops
                )
                .padding(.top, TapsoSpace.xs)
            }
        }
        .padding(TapsoSpace.lg)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(TapsoColor.backgroundSecondary, in: RoundedRectangle(cornerRadius: TapsoRadius.lg, style: .continuous))
        .overlay(alignment: .topTrailing) {
            // While the signals disagree 돌이 is drawn still: nothing on the ride screen may look
            // as if TAPSO were following the bus. Delayed, lost and offline are still by `DolMotion`.
            DolBuddy(moment: guidance.moment, size: 34, animated: Self.animatesDol(guidance.moment))
                .padding(TapsoSpace.md)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(RideText.accessibilitySummary(
            guidance: guidance,
            routeNumber: snapshot.routeNumber,
            destination: snapshot.destinationName,
            remainingStops: snapshot.remainingStops
        )))
        .accessibilityIdentifier("remaining-stops")
    }

    /// While waiting: stops until the bus reaches the boarding stop. Otherwise stops to the destination.
    private var shownCount: Int { guidance.displayedCount(remaining: snapshot.remainingStops) }

    private var numeral: some View {
        // The same count the Lock Screen and the island draw: "~N" and dimmed for an estimate.
        let presentation = guidance.countDisplay(remaining: snapshot.remainingStops)
        return Text(verbatim: presentation?.text ?? String(shownCount))
            .font(TapsoType.numeral(min(numeralSize, TapsoType.heroNumeralMax)))
            .monospacedDigit()
            .foregroundStyle(TapsoColor.textPrimary)
            .opacity(presentation?.isMuted ?? (guidance.count == .lastKnown) ? Self.lastKnownOpacity : 1)
            .countTransition()
    }

    private var countLabels: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(LocalizedStringKey(countUnitKey))
                .font(.tapso(.title3, .bold))
                .foregroundStyle(TapsoColor.textSecondary)
            if guidance.isWaiting {
                // The ride itself, so the two numbers are never confused.
                Text(String(format: RideText.string(RideText.countKey("ride.waiting.rideLength", snapshot.totalStops)), snapshot.totalStops))
                    .font(.tapso(.subheadline, .semibold))
                    .foregroundStyle(TapsoColor.textPrimary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Text(String(format: RideText.string("ride.toDestination"), snapshot.destinationName))
                .font(.tapso(.subheadline, .semibold))
                .foregroundStyle(TapsoColor.textPrimary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var countUnitKey: String {
        if guidance.isWaiting {
            return RideText.countKey(guidance.count == .lastKnown ? "count.beforeBoarding.lastKnown.long" : "count.beforeBoarding.long", shownCount)
        }
        return RideText.countKey(guidance.count == .lastKnown ? "count.lastKnown.long" : "count.unit.long", shownCount)
    }

    /// "Should I start preparing?" Amber, a fixed two, and what comes before your stop.
    private var prepare: some View {
        VStack(alignment: .leading, spacing: TapsoSpace.sm) {
            Label(LocalizedStringKey(guidance.copy.eyebrow), systemImage: guidance.symbolName)
                .font(.tapso(.subheadline, .bold))
            Text(LocalizedStringKey(guidance.copy.headline))
                .font(.tapso(.largeTitle, .heavy))
                .fixedSize(horizontal: false, vertical: true)
            Text(LocalizedStringKey(guidance.copy.detail))
                .font(.tapso(.title3, .semibold))
            if let next = snapshot.upcomingStops.first {
                HStack(spacing: TapsoSpace.xs) {
                    Text("ride.nextStopLabel")
                        .font(.tapso(.subheadline, .semibold))
                        .opacity(0.75)
                    Text(verbatim: next)
                        .font(.tapso(.subheadline, .bold))
                }
                .padding(.top, TapsoSpace.xxs)
            }
        }
        .foregroundStyle(onFill)
        .padding(TapsoSpace.xl)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(fill, in: RoundedRectangle(cornerRadius: TapsoRadius.lg, style: .continuous))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(RideText.accessibilitySummary(
            guidance: guidance,
            routeNumber: snapshot.routeNumber,
            destination: snapshot.destinationName,
            remainingStops: snapshot.remainingStops
        )))
    }

    /// "Do I get off next?" Coral, the destination name, and the stop button.
    private var nextStop: some View {
        VStack(alignment: .leading, spacing: TapsoSpace.md) {
            HStack(spacing: TapsoSpace.sm) {
                Image(systemName: guidance.symbolName)
                    .font(.tapso(.title, .bold))
                    .symbolEffect(.bounce, value: reduceMotion ? nil : guidance.moment)
                Text(LocalizedStringKey(guidance.copy.headline))
                    .font(.tapso(.largeTitle, .black))
                    .fixedSize(horizontal: false, vertical: true)
            }
            Text(verbatim: snapshot.destinationName)
                .font(.tapso(.title, .bold))
                .fixedSize(horizontal: false, vertical: true)
            // Full strength: dimmed to 90 % the white line read 4.4:1 on the light coral.
            Text(LocalizedStringKey(guidance.copy.detail))
                .font(.tapso(.headline))
                .fixedSize(horizontal: false, vertical: true)
        }
        .foregroundStyle(onFill)
        .padding(TapsoSpace.xl)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(fill, in: RoundedRectangle(cornerRadius: TapsoRadius.lg, style: .continuous))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(RideText.accessibilitySummary(
            guidance: guidance,
            routeNumber: snapshot.routeNumber,
            destination: snapshot.destinationName,
            remainingStops: snapshot.remainingStops
        )))
        .accessibilityAddTraits(.updatesFrequently)
    }

    /// "Is this where I leave?" Tangerine, the destination, one button.
    private var arrived: some View {
        VStack(alignment: .leading, spacing: TapsoSpace.md) {
            HStack(spacing: TapsoSpace.sm) {
                Image(systemName: guidance.symbolName)
                    .font(.tapso(.title, .bold))
                Text(LocalizedStringKey(guidance.copy.headline))
                    .font(.tapso(.largeTitle, .black))
                    .fixedSize(horizontal: false, vertical: true)
            }
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isHeader)
            Text(verbatim: snapshot.destinationName)
                .font(.tapso(.title, .bold))
                .fixedSize(horizontal: false, vertical: true)
            Text(LocalizedStringKey(guidance.copy.detail))
                .font(.tapso(.headline))
                .opacity(0.85)
            Button(action: onFinish) {
                Label("ride.gotOff", systemImage: "checkmark")
            }
            .buttonStyle(PrimaryButtonStyle(fill: TapsoColor.textOnAccent, foreground: .white))
            .accessibilityIdentifier("finish-ride")
            .padding(.top, TapsoSpace.xs)
        }
        .foregroundStyle(onFill)
        .padding(TapsoSpace.xl)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(fill, in: RoundedRectangle(cornerRadius: TapsoRadius.lg, style: .continuous))
    }

    /// The destination went by. Where to get off, then the way back in the Rescue
    /// plan's order (`PassedStopRescue`): a measured short walk first, the map app last.
    private var passed: some View {
        VStack(alignment: .leading, spacing: TapsoSpace.md) {
            Label(LocalizedStringKey(guidance.copy.headline), systemImage: guidance.symbolName)
                .font(.tapso(.title2, .heavy))
                .foregroundStyle(TapsoColor.journeyNext)
                .accessibilityAddTraits(.isHeader)
            Text(verbatim: RideText.detail(guidance, exitStopName: snapshot.rescue?.exitStop?.stop.name))
                .font(.tapso(.headline))
                .foregroundStyle(TapsoColor.textPrimary)
                .fixedSize(horizontal: false, vertical: true)
            Text(String(format: RideText.string("ride.passed.destination"), snapshot.destinationName))
                .font(.tapso(.subheadline))
                .foregroundStyle(TapsoColor.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
            if let rescue = snapshot.rescue {
                RescueOptionList(advice: rescue)
            }
            Button { onMapSearch(.naverMap) } label: {
                Label("handoff.naver.findDestination", systemImage: "map")
            }
            .buttonStyle(PrimaryButtonStyle())
            if snapshot.kakaoAvailable {
                Button { onMapSearch(.kakaoMap) } label: {
                    Label("handoff.kakao.findDestination", systemImage: "map")
                }
                .buttonStyle(SecondaryButtonStyle())
            }
            Button(action: onFinish) {
                Text("ride.passed.end")
            }
            .buttonStyle(SecondaryButtonStyle())
        }
        .padding(TapsoSpace.xl)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(TapsoColor.journeyNext.opacity(0.08), in: RoundedRectangle(cornerRadius: TapsoRadius.lg, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: TapsoRadius.lg, style: .continuous)
                .stroke(TapsoColor.journeyNext, lineWidth: 2)
        }
    }
}

/// The Rescue plan's options in its order; the first is the suggestion when there is a
/// choice. A walk shows its straight-line distance, never minutes: the real walk is longer.
/// Figma: `09 Return / Rescue` › `V3 / 26 Passed stop` (`195:3021`); component
/// `RescueOption / V3` on `02G iOS Product V3`.
struct RescueOptionList: View {
    let advice: PassedStopAdvice

    var body: some View {
        VStack(alignment: .leading, spacing: TapsoSpace.sm) {
            ForEach(Array(rows.enumerated()), id: \.offset) { index, row in
                HStack(alignment: .firstTextBaseline, spacing: TapsoSpace.sm) {
                    Image(systemName: row.symbol)
                        .foregroundStyle(TapsoColor.journeyNext)
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: TapsoSpace.xs) {
                            Text(verbatim: row.title)
                                .font(.tapso(.subheadline, .semibold))
                                .foregroundStyle(TapsoColor.textPrimary)
                            if index == 0 && rows.count > 1 {
                                Text("rescue.suggested")
                                    .font(.tapso(.caption, .bold))
                                    .foregroundStyle(TapsoColor.journeyNext)
                            }
                        }
                        Text(verbatim: row.detail)
                            .font(.tapso(.footnote))
                            .foregroundStyle(TapsoColor.textSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .accessibilityElement(children: .combine)
            }
            if advice.walkTooFar, let meters = advice.straightLineMeters {
                Text(String(format: RideText.string("rescue.walk.tooFar"), meters))
                    .font(.tapso(.footnote))
                    .foregroundStyle(TapsoColor.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private struct Row {
        let symbol: String
        let title: String
        let detail: String
    }

    /// A passed-stop plan holds a walk back and the map app; `PassedStopRescue` never offers a ride back.
    private var rows: [Row] {
        advice.plan.options.compactMap { option -> Row? in
            switch option.action {
            case .walkBack:
                guard let meters = advice.straightLineMeters else { return nil }
                return Row(
                    symbol: "figure.walk",
                    title: RideText.string("rescue.walkBack.title"),
                    detail: String(format: RideText.string("rescue.walkBack.detail"), meters)
                )
            case .openMapApp:
                return Row(symbol: "map", title: RideText.string("rescue.mapApp.title"), detail: RideText.string("rescue.mapApp.detail"))
            case .rideBack, .waitForNextConnection, .takeAlternativeRoute:
                return nil
            }
        }
    }
}

/// The stops ahead, nearest first, ending at the destination. Figma: `StopLadder / V2`.
struct StopLadder: View {
    let current: String
    let upcoming: [String]
    let role: RideColorRole

    private let visible = 3

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            row(name: current, kind: .current)
            let ahead = Array(upcoming.dropLast())
            ForEach(Array(ahead.prefix(visible).enumerated()), id: \.offset) { _, name in
                row(name: name, kind: .ahead)
            }
            if ahead.count > visible {
                row(name: String(format: RideText.string("ride.moreStops"), ahead.count - visible), kind: .gap)
            }
            if let destination = upcoming.last {
                row(name: destination, kind: .destination)
            }
        }
        .padding(TapsoSpace.md)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(TapsoColor.backgroundSecondary, in: RoundedRectangle(cornerRadius: TapsoRadius.lg, style: .continuous))
        .accessibilityElement(children: .combine)
        .accessibilityLabel(Text("ride.stopsAhead"))
    }

    private enum Kind { case current, ahead, gap, destination }

    private func row(name: String, kind: Kind) -> some View {
        HStack(spacing: TapsoSpace.sm) {
            ZStack {
                if kind != .destination {
                    Rectangle()
                        .fill(TapsoColor.separator)
                        .frame(width: 2)
                        .offset(y: 16)
                }
                switch kind {
                case .current:
                    Image(systemName: "bus.fill")
                        .font(.tapso(.caption, .bold))
                        .foregroundStyle(TapsoColor.onJourney(role))
                        .frame(width: 22, height: 22)
                        .background(TapsoColor.journey(role), in: Circle())
                case .ahead:
                    Circle().stroke(TapsoColor.textTertiary, lineWidth: 2).frame(width: 10, height: 10)
                case .gap:
                    Image(systemName: "ellipsis").font(.tapso(.caption)).foregroundStyle(TapsoColor.textTertiary)
                case .destination:
                    CitrusDot(size: 16)
                }
            }
            .frame(width: 24, height: 32)
            Text(verbatim: name)
                .font(kind == .destination || kind == .current ? .tapso(.body, .semibold) : .tapso(.subheadline))
                .foregroundStyle(kind == .gap ? TapsoColor.textTertiary : TapsoColor.textPrimary)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            if kind == .current {
                Text("ride.now").font(.tapso(.caption, .bold)).foregroundStyle(TapsoColor.textSecondary)
            } else if kind == .destination {
                // The citrus dot carries the destination colour; tangerine text read 2.0:1 on the card.
                Text("ride.getOffHere").font(.tapso(.caption, .bold)).foregroundStyle(TapsoColor.textPrimary)
            }
        }
    }
}
