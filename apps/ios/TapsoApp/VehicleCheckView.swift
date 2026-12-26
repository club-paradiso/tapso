import ActivityKit
import UserNotifications
import SwiftUI
import TapsoTransit

/// Finds the physical bus and asks the rider to confirm it. Nothing is
/// selected without the rider's tap. Figma: `03 iOS — GO` › `V2 / 07 Matching (searching)`
/// (`158:214`), `V2 / 08 Vehicle confirmation` (`158:277`), `V2 / 09 Multiple candidates` (`158:353`).
struct VehicleCheckView: View {
    @Bindable var model: TapsoAppModel
    @Environment(\.scenePhase) private var phase
    @State private var readiness: BoardingReadiness?

    var body: some View {
        ScrollView {
            if let draft = model.draft, let route = draft.route {
                if draft.isLive, let failure = model.liveFailure {
                    // Polling has stopped (a failure that will not pass, or a lost create): retry reads again.
                    LiveFailureNotice(failure: failure, retry: model.liveCheckStopped ? { model.retryLiveVehicleCheck() } : nil)
                        .padding(.horizontal, TapsoSpace.gutter)
                        .padding(.top, TapsoSpace.lg)
                }
                VehicleCheckContent(
                    check: model.vehicleCheck,
                    routeNumber: route.number,
                    boardingName: draft.boarding?.name ?? "",
                    destinationName: draft.destination?.name ?? "",
                    direction: route.destinationName,
                    readiness: draft.isLive ? readiness : nil,
                    isLive: draft.isLive,
                    liveNeverObserved: model.liveRouteNeverObserved,
                    stopped: draft.isLive && model.liveCheckStopped,
                    onConfirm: { proposal in Task { await model.confirmVehicle(proposal) } },
                    onReject: { model.rejectProposal($0) }
                )
                // Only for a pole whose 제주버스 station id is verified; otherwise nothing is shown.
                if let handoff = model.accessibilityBoardingHandoff {
                    AccessibilityBoardingCard(
                        handoff: handoff,
                        openFailed: model.accessibilityHandoffFailed,
                        onOpen: { Task { await model.openAccessibilityBoarding(handoff) } }
                    )
                    .padding(.horizontal, TapsoSpace.gutter)
                    .padding(.bottom, TapsoSpace.lg)
                }
            }
        }
        .background(TapsoColor.backgroundPrimary)
        .task(id: phase) {
            guard phase == .active, model.draft?.isLive == true else { return }
            let notifications = await PermissionSnapshot.notificationAuthorizationStatus()
            guard !Task.isCancelled else { return }
            readiness = BoardingReadiness(notifications: notifications,
                activities: ActivityAuthorizationInfo().areActivitiesEnabled, lowPower: ProcessInfo.processInfo.isLowPowerModeEnabled)
        }
        .onReceive(NotificationCenter.default.publisher(for: .NSProcessInfoPowerStateDidChange)) { _ in
            readiness?.lowPower = ProcessInfo.processInfo.isLowPowerModeEnabled
        }
        .navigationTitle(Text("check.title"))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("common.cancel") { model.cancelSetup() }
            }
        }
    }
}

struct VehicleCheckContent: View {
    let check: VehicleCheck
    let routeNumber: String
    let boardingName: String
    let destinationName: String
    var direction: String? = nil
    var readiness: BoardingReadiness? = nil
    /// Live: the buses come from TAPSO's server. Demo: synthetic.
    var isLive = false
    /// The route number has never been seen with a bus: say the bus may not show up here.
    var liveNeverObserved = false
    /// Reading has stopped on a failure: nothing here may say it is still looking.
    var stopped = false
    let onConfirm: (VehicleProposal) -> Void
    let onReject: (VehicleProposal) -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(alignment: .leading, spacing: TapsoSpace.lg) {
            BoardingContextCard(routeNumber: routeNumber, boardingName: boardingName, destinationName: destinationName, direction: direction)
            if let readiness { BoardingReadinessView(value: readiness) }

            VStack(alignment: .leading, spacing: TapsoSpace.xs) {
                HStack(spacing: TapsoSpace.sm) {
                    // Proposed: 돌이 looks at the rider, who checks the plate. Confirmed: it can rest.
                    DolBuddy(
                        expression: check.stage == .confirmed ? .ride(.riding) : check.stage == .proposed ? .awake : .ride(.checking),
                        size: 32,
                        animated: true
                    )
                    Text(LocalizedStringKey(check.headlineKey))
                        .font(.tapso(.title2, .bold))
                        .foregroundStyle(TapsoColor.textPrimary)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityAddTraits(.isHeader)
                }
                Text(detail)
                    .font(.tapso(.subheadline))
                    .foregroundStyle(TapsoColor.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .accessibilityElement(children: .combine)

            switch check.stage {
            case .searching, .notFoundYet:
                if !stopped {
                    SearchingIndicator(reduceMotion: reduceMotion)
                }
                if liveNeverObserved {
                    // An observation about the feed, never "this bus does not run".
                    NoticeCard(
                        systemImage: "antenna.radiowaves.left.and.right.slash",
                        title: "check.liveUnobserved.title",
                        message: "check.liveUnobserved.body",
                        tint: TapsoColor.decorative
                    )
                    .accessibilityIdentifier("check-live-unobserved")
                }
            case .proposed, .confirmed:
                if let proposal = check.proposals.first {
                    ConfirmationCard(proposal: proposal, routeNumber: routeNumber, confirmed: check.stage == .confirmed)
                    if check.stage == .proposed {
                        VStack(spacing: TapsoSpace.sm) {
                            Button { onConfirm(proposal) } label: {
                                Text("check.confirm")
                            }
                            .buttonStyle(PrimaryButtonStyle())
                            .accessibilityIdentifier("confirm-vehicle")
                            Button { onReject(proposal) } label: {
                                Text("check.reject")
                            }
                            .buttonStyle(SecondaryButtonStyle())
                        }
                    }
                }
            case .similarBuses, .choose:
                // `choose`: no suggestion is allowed (issue #80). Every bus is a
                // card the rider taps after reading its plate; none is first by
                // anything but where it is.
                VStack(spacing: TapsoSpace.sm) {
                    ForEach(check.proposals) { proposal in
                        Button { onConfirm(proposal) } label: {
                            ConfirmationCard(proposal: proposal, routeNumber: routeNumber, confirmed: false, selectable: true, plateDistinguishes: check.plateDistinguishes(proposal))
                        }
                        .buttonStyle(.plain)
                        .accessibilityHint(Text("check.pick.hint"))
                    }
                    Button { check.proposals.forEach(onReject) } label: {
                        Text(LocalizedStringKey(check.stage == .choose ? "check.choose.none" : "check.noneOfThese"))
                    }
                    .buttonStyle(SecondaryButtonStyle())
                }
            }

            Label(LocalizedStringKey(isLive ? "check.why.live" : "check.why"), systemImage: "info.circle")
                .font(.tapso(.footnote))
                .foregroundStyle(TapsoColor.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, TapsoSpace.gutter)
        .padding(.vertical, TapsoSpace.lg)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var detail: String {
        switch check.stage {
        case .searching, .notFoundYet:
            String(format: RideText.string(check.detailKey), routeNumber)
        default:
            RideText.string(check.detailKey)
        }
    }
}

/// Route, boarding stop and destination for the ride being set up. Figma: `BoardingContextCard / V2`.
/// The official 제주버스 "교통약자 승차예약" handoff (`BOARDING_ANCHOR_POSITION_V2.md` §2).
/// An accessibility boarding-support request made on the official site, not a seat booking:
/// TAPSO opens the page and claims nothing about the result. Not every rider needs it, so it
/// sits below the vehicle check as a quiet card, never a step.
struct AccessibilityBoardingCard: View {
    let handoff: JejuAccessibilityBoardingHandoff
    let openFailed: Bool
    let onOpen: () -> Void

    var body: some View {
        TapsoCard {
            VStack(alignment: .leading, spacing: TapsoSpace.xs) {
                Label("check.accessibility.title", systemImage: "figure.roll")
                    .font(.tapso(.subheadline, .semibold))
                    .foregroundStyle(TapsoColor.textPrimary)
                Text("check.accessibility.body")
                    .font(.tapso(.footnote))
                    .foregroundStyle(TapsoColor.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                Text(verbatim: String(format: RideText.string("check.accessibility.context"), handoff.routeNumber, handoff.stopName))
                    .font(.tapso(.footnote, .semibold))
                    .foregroundStyle(TapsoColor.textSecondary)
                Button(action: onOpen) {
                    Label("check.accessibility.action", systemImage: "arrow.up.right.square")
                }
                .buttonStyle(SecondaryButtonStyle())
                .accessibilityHint(Text("check.accessibility.external"))
                .accessibilityIdentifier("accessibility-boarding-open")
                if openFailed {
                    Text("check.accessibility.failed")
                        .font(.tapso(.footnote))
                        .foregroundStyle(TapsoColor.textSecondary)
                }
            }
        }
        .accessibilityIdentifier("accessibility-boarding")
    }
}

/// Read-only. A permission is never proof that push delivery works.
struct BoardingReadiness {
    let notifications: UNAuthorizationStatus
    let activities: Bool
    var lowPower: Bool

    var notificationNote: String? {
        switch notifications {
        case .authorized: nil
        case .provisional: "settings.boarding.quiet"
        case .ephemeral: "settings.boarding.temporary"
        case .notDetermined: "settings.boarding.notAsked"
        case .denied: "settings.boarding.off"
        @unknown default: "settings.boarding.unknown"
        }
    }

    var notes: [String] {
        [notificationNote, activities ? nil : "settings.boarding.lock",
         lowPower ? "settings.boarding.power" : nil].compactMap { $0 }
    }
}

struct BoardingReadinessView: View {
    let value: BoardingReadiness
    @Environment(\.openURL) private var openURL

    var body: some View {
        if !value.notes.isEmpty {
            VStack(alignment: .leading, spacing: TapsoSpace.xs) {
                ForEach(value.notes, id: \.self) { key in
                    NoteLine(LocalizedStringKey(key))
                }
                if !value.activities || value.notifications == .denied || value.notifications == .provisional {
                    Button {
                        if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
                    } label: {
                        Text("settings.openSystem")
                            .underline()
                            .multilineTextAlignment(.leading)
                            .lineLimit(nil)
                            .fixedSize(horizontal: false, vertical: true)
                            .frame(minHeight: TapsoSize.minimumTouch, alignment: .leading)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }
}

struct BoardingContextCard: View {
    let routeNumber: String
    let boardingName: String
    let destinationName: String
    var direction: String? = nil
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let header = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: TapsoSpace.xs))
            : AnyLayout(HStackLayout(spacing: TapsoSpace.sm))
        TapsoCard {
            VStack(alignment: .leading, spacing: TapsoSpace.sm) {
                header {
                    RouteBadge(number: routeNumber)
                    if let direction, !direction.isEmpty {
                        Text(String(format: RideText.string("route.headsign"), direction))
                            .font(.tapso(.body, .semibold))
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                StopPair(boarding: boardingName, destination: destinationName)
            }
        }
    }
}

/// One candidate bus: the plate as painted on the bus, and where it is. Figma: `ConfirmationCard / V2`.
struct ConfirmationCard: View {
    @Environment(\.dynamicTypeSize) private var typeSize
    let proposal: VehicleProposal
    let routeNumber: String
    let confirmed: Bool
    var selectable = false
    /// Two cards share this position: the plate is what tells them apart (`VehicleCheck.plateDistinguishes`).
    var plateDistinguishes = false

    /// With no position to lead with (a confirmed bus, an unplaced one) the plate is all there is.
    private var plateLeads: Bool { plateDistinguishes || proposal.position == .unknown }

    var body: some View {
        let plate = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: TapsoSpace.xxs))
            : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: TapsoSpace.xs))
        HStack(spacing: TapsoSpace.md) {
            VStack(alignment: .leading, spacing: TapsoSpace.xxs) {
                RouteBadge(number: routeNumber, role: confirmed ? .journeyActive : .journeyChecking)
                // Where the bus is leads: that is what a rider at the stop can see. The plate
                // is the tie-breaker, and is drawn large only when two cards share a position.
                Text(position)
                    .font(.tapso(proposal.position == .unknown ? .subheadline : .title, proposal.position == .unknown ? .semibold : .heavy))
                    .foregroundStyle(proposal.position == .unknown ? TapsoColor.textSecondary : TapsoColor.textPrimary)
                    .fixedSize(horizontal: false, vertical: true)
                plate {
                    Text("check.plateHint")
                        .font(.tapso(.footnote))
                        .lineLimit(nil)
                        .fixedSize(horizontal: false, vertical: true)
                        .foregroundStyle(TapsoColor.textTertiary)
                    Text(verbatim: proposal.maskedPlate)
                        .font(.tapso(plateLeads ? .title2 : .subheadline, plateLeads ? .heavy : .semibold))
                        .monospacedDigit()
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                        .layoutPriority(1)
                        .foregroundStyle(plateLeads ? TapsoColor.textPrimary : TapsoColor.textSecondary)
                }
            }
            if !typeSize.isAccessibilitySize {
                Spacer(minLength: 0)
                Image(systemName: confirmed ? "checkmark.circle.fill" : (selectable ? "hand.tap" : "bus.doubledecker"))
                    .font(.tapso(.title))
                    .foregroundStyle(confirmed ? TapsoColor.vehicleConfirmed : TapsoColor.vehicleNeedsConfirmation)
            }
        }
        .padding(TapsoSpace.lg)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(TapsoColor.backgroundElevated, in: RoundedRectangle(cornerRadius: TapsoRadius.lg, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: TapsoRadius.lg, style: .continuous)
                .stroke(
                    confirmed ? TapsoColor.vehicleConfirmed : TapsoColor.vehicleNeedsConfirmation.opacity(0.5),
                    lineWidth: confirmed ? 2 : 1.5
                )
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(String(
            format: RideText.string("a11y.proposal"),
            routeNumber,
            proposal.maskedPlate.filter(\.isNumber),
            position
        )))
    }

    private var position: String {
        switch proposal.position {
        case .atStop: RideText.string("check.position.atStop")
        case let .away(count): String(format: RideText.string(RideText.countKey("check.position.away", count)), count)
        case .justPassed: RideText.string("check.position.justPassed")
        case .unknown: RideText.string("check.position.unknown")
        }
    }
}

/// Waiting for the bus: one quiet signal (the symbol's own pulse, off under Reduce Motion).
/// The card itself stays still; two pulsing layers read as alarm, not as "still looking".
private struct SearchingIndicator: View {
    let reduceMotion: Bool

    var body: some View {
        HStack(spacing: TapsoSpace.sm) {
            Image(systemName: "arrow.triangle.2.circlepath")
                .font(.tapso(.headline))
                .foregroundStyle(TapsoColor.journeyChecking)
                .symbolEffect(.pulse, options: .repeating, isActive: !reduceMotion)
            Text("check.searching.live")
                .font(.tapso(.subheadline, .semibold))
                .foregroundStyle(TapsoColor.journeyChecking)
        }
        .padding(TapsoSpace.md)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(TapsoColor.journeyChecking.opacity(0.1), in: RoundedRectangle(cornerRadius: TapsoRadius.md, style: .continuous))
        .accessibilityElement(children: .combine)
    }
}
