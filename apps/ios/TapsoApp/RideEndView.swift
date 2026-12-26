import SwiftUI
import TapsoTransit

/// After the ride: a short close, and the walk handed to a map app.
/// Figma: `04 iOS — RIDE` › `V2 / 19 End journey` (`159:1076`); with a shared place and the last
/// buses, `09 Return / Rescue` › `V3 / 25` (`193:3125`).
struct RideEndView: View {
    @Bindable var model: TapsoAppModel
    let outcome: RideOutcome
    @State private var timetableSheet: TransitAPITimetable?

    var body: some View {
        ScrollView {
            RideEndContent(
                outcome: outcome,
                naverAvailable: model.mapRequest(for: .naverMap, outcome: outcome) != nil,
                kakaoAvailable: model.mapRequest(for: .kakaoMap, outcome: outcome) != nil,
                handoffFailed: model.mapHandoffFailed,
                onMap: { app in
                    guard let request = model.mapRequest(for: app, outcome: outcome) else { return }
                    Task { await model.openMapApp(request) }
                },
                onDone: { model.dismissOutcome() },
                transfer: outcome.moment == .passedDestination ? nil : model.transferToContinue(afterArrivingAt: outcome.destination.name),
                onContinueTransfer: { model.continueTransfer($0) },
                appleMapsAvailable: model.appleMapsTarget(for: outcome) != nil,
                appleMapsFailed: model.appleMapsFailed,
                onAppleMaps: { model.openAppleMaps(for: outcome) },
                returnService: model.returnService,
                onRetryReturn: { Task { await model.loadReturnService(for: outcome) } },
                returnPin: { model.pinAvailability(for: $0) },
                onPinReturn: { row in Task { await model.pinReturnReminder(row) } },
                onUnpinReturn: { Task { await model.unpinReturnReminder() } },
                returnReminderUnavailable: model.returnReminderUnavailable,
                // Tonight's official schedule, read and refreshed on its own: it does not wait
                // for the timetable download below. Hides itself when no table answers.
                tonight: outcome.cityCode == nil ? nil : AnyView(NightGuardSection(
                    view: model.nightGuards[outcome.routeNumber]?.view,
                    refresh: { await model.loadNightGuard(routeNumber: outcome.routeNumber) },
                    surface: TapsoColor.backgroundSecondary
                )),
                // The route's official timetable for the way back: TAGO publishes no Jeju service day.
                // Tonight's reading is the block above, so the card does not repeat it.
                timetable: outcome.cityCode == nil ? nil : AnyView(TimetableCard(
                    routeNumber: outcome.routeNumber,
                    load: model.timetables[outcome.routeNumber],
                    onLoad: { Task { await model.loadTimetable(routeNumber: outcome.routeNumber) } },
                    onShowAll: { timetableSheet = $0 }
                ))
            )
        }
        .sheet(isPresented: Binding(get: { timetableSheet != nil }, set: { if !$0 { timetableSheet = nil } })) {
            if let view = timetableSheet {
                TimetableSheet(view: view)
            }
        }
        .background(TapsoColor.backgroundPrimary)
        .task { await model.loadReturnService(for: outcome) }
    }
}

struct RideEndContent: View {
    let outcome: RideOutcome
    let naverAvailable: Bool
    let kakaoAvailable: Bool
    let handoffFailed: MapApp?
    let onMap: (MapApp) -> Void
    let onDone: () -> Void
    /// The ride was the first of a journey with one change: the way on comes first.
    var transfer: PendingTransfer? = nil
    var onContinueTransfer: (PendingTransfer) -> Void = { _ in }
    var appleMapsAvailable = false
    var appleMapsFailed = false
    var onAppleMaps: () -> Void = {}
    /// Live rides: today's last buses for the way back.
    var returnService: ReturnService = .idle
    var onRetryReturn: () -> Void = {}
    /// Whether each variant's last bus can count down on the Lock Screen.
    var returnPin: (ReturnServiceRow) -> TapsoAppModel.ReturnPinAvailability = { _ in .notOffered }
    var onPinReturn: (ReturnServiceRow) -> Void = { _ in }
    var onUnpinReturn: () -> Void = {}
    var returnReminderUnavailable = false
    /// Tonight's official schedule (`NightGuardSection`), after a live ride.
    var tonight: AnyView? = nil
    /// The route's official timetable card, after a live ride.
    var timetable: AnyView? = nil

    private var passed: Bool { outcome.moment == .passedDestination }
    /// The shared place the walk goes to, when the ride started from one.
    private var placeName: String? { outcome.place.flatMap { $0.name ?? $0.address } }

    var body: some View {
        VStack(alignment: .leading, spacing: TapsoSpace.xl) {
            VStack(alignment: .leading, spacing: TapsoSpace.sm) {
                DolBuddy(moment: passed ? .passedDestination : .arrived, size: 56, animated: true)
                Text(passed ? LocalizedStringKey("end.passed.title") : LocalizedStringKey("end.title"))
                    .font(.tapso(.largeTitle, .bold))
                    .foregroundStyle(TapsoColor.textPrimary)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.isHeader)
                HStack(spacing: TapsoSpace.xs) {
                    RouteBadge(number: outcome.routeNumber)
                    Text(verbatim: outcome.destination.name)
                        .fixedSize(horizontal: false, vertical: true)
                        .font(.tapso(.headline))
                        .foregroundStyle(TapsoColor.textPrimary)
                }
                Text(passed ? LocalizedStringKey("end.passed.body") : LocalizedStringKey("end.body"))
                    .font(.tapso(.subheadline))
                    .foregroundStyle(TapsoColor.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            if let transfer {
                TransferContinueCard(transfer: transfer) { onContinueTransfer(transfer) }
            }

            ForEach(ReturnScreenLayout.sections(timetableOffered: tonight != nil || timetable != nil), id: \.self) { section in
                self.section(section)
            }
        }
        // This is the content of a vertical scroll view. Let the entire page
        // grow so a long return row cannot take height from the heading.
        .fixedSize(horizontal: false, vertical: true)
        .padding(.horizontal, TapsoSpace.gutter)
        .padding(.vertical, TapsoSpace.xxl)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder
    private func mapButton(_ choice: WalkMapChoice) -> some View {
        switch choice {
        case .naver: Button("handoff.continue.naverMap") { onMap(.naverMap) }
        case .kakao: Button("handoff.continue.kakaoMap") { onMap(.kakaoMap) }
        case .apple: Button("handoff.show.appleMaps", action: onAppleMaps)
        }
    }

    @ViewBuilder
    private func section(_ section: ReturnScreenSection) -> some View {
        switch section {
        case .handoff:
            TapsoCard {
                VStack(alignment: .leading, spacing: TapsoSpace.sm) {
                    if let placeName {
                        Label {
                            Text(String(format: RideText.string("handoff.place.title"), placeName))
                        } icon: {
                            Image(systemName: "figure.walk")
                        }
                        .font(.tapso(.headline))
                        .foregroundStyle(TapsoColor.textPrimary)
                        Text("handoff.place.body")
                            .font(.tapso(.subheadline))
                            .foregroundStyle(TapsoColor.textSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                    } else {
                        Label("handoff.title", systemImage: "figure.walk")
                            .font(.tapso(.headline))
                            .foregroundStyle(TapsoColor.textPrimary)
                        Text("handoff.body")
                            .font(.tapso(.subheadline))
                            .foregroundStyle(TapsoColor.textSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    let choices = WalkMapChoice.options(naver: naverAvailable, kakao: kakaoAvailable, apple: appleMapsAvailable)
                    if let only = choices.first, choices.count == 1 {
                        mapButton(only).buttonStyle(SecondaryButtonStyle())
                    } else if !choices.isEmpty {
                        Menu {
                            ForEach(choices, id: \.self) { choice in mapButton(choice) }
                        } label: {
                            Label("handoff.choose", systemImage: "map")
                                .font(.tapso(.body, .semibold))
                                .frame(maxWidth: .infinity, minHeight: TapsoSize.minimumTouch)
                                .contentShape(Rectangle())
                        }
                        .accessibilityIdentifier("walk-map-chooser")
                    } else {
                        Text("handoff.noTarget")
                            .font(.tapso(.footnote))
                            .foregroundStyle(TapsoColor.textSecondary)
                    }
                    if outcome.place == nil && !kakaoAvailable {
                        Text("handoff.kakao.unavailable")
                            .font(.tapso(.footnote))
                            .foregroundStyle(TapsoColor.textTertiary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    if let place = outcome.place, place.coordinate == nil {
                        Text("handoff.place.nameOnly")
                            .font(.tapso(.footnote))
                            .foregroundStyle(TapsoColor.textTertiary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    if let handoffFailed {
                        Text(LocalizedStringKey("handoff.failed." + handoffFailed.rawValue))
                            .font(.tapso(.footnote))
                            .foregroundStyle(TapsoColor.journeyNext)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    if appleMapsFailed {
                        Text("handoff.failed.appleMaps")
                            .font(.tapso(.footnote))
                            .foregroundStyle(TapsoColor.journeyNext)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
        case .tonight:
            if let tonight { tonight }
        case .returnTrips:
            ReturnTripCard(
                service: returnService,
                onRetry: onRetryReturn,
                pin: returnPin,
                onPin: onPinReturn,
                onUnpin: onUnpinReturn,
                unavailable: returnReminderUnavailable
            )
        case .timetable:
            if let timetable { timetable }
        case .done:
            Button("end.done", action: onDone)
                .buttonStyle(PrimaryButtonStyle())
                .accessibilityIdentifier("end-done")
        }
    }
}

/// The blocks of the screen after a live ride, in order. TAGO's route info usually has no
/// Jeju last bus (V4 system audit F-03), so the last-bus rows mostly read "막차 정보 없음":
/// tonight's official schedule comes first, then those rows, then the full table as reference.
enum ReturnScreenSection: Hashable {
    case handoff
    case tonight
    case returnTrips
    case timetable
    case done
}

enum ReturnScreenLayout {
    /// `timetableOffered`: the ride has a city code, so official tables can be read for it.
    static func sections(timetableOffered: Bool) -> [ReturnScreenSection] {
        timetableOffered ? [.handoff, .tonight, .returnTrips, .timetable, .done] : [.handoff, .returnTrips, .done]
    }
}

/// Today's last buses of the route number, for the way back after a live ride.
/// Figma: `ReturnTripRow / V3` on `02G iOS Product V3`. Times are departures from each variant's starting
/// stop; the card says so, and never turns a published headway into a timetable.
struct ReturnTripCard: View {
    let service: ReturnService
    var onRetry: () -> Void = {}
    var pin: (ReturnServiceRow) -> TapsoAppModel.ReturnPinAvailability = { _ in .notOffered }
    var onPin: (ReturnServiceRow) -> Void = { _ in }
    var onUnpin: () -> Void = {}
    /// The last countdown could not start: Live Activities are off for TAPSO.
    var unavailable = false

    var body: some View {
        switch service {
        case .idle:
            EmptyView()
        case .loading:
            TapsoCard {
                HStack(spacing: TapsoSpace.sm) {
                    ProgressView()
                    Text("returnTrip.loading")
                        .font(.tapso(.subheadline))
                        .foregroundStyle(TapsoColor.textSecondary)
                }
            }
        case let .failed(failure):
            LiveFailureNotice(failure: failure, retry: onRetry)
        case let .loaded(rows):
            TapsoCard {
                VStack(alignment: .leading, spacing: TapsoSpace.sm) {
                    Label("returnTrip.title", systemImage: "moon.stars")
                        .fixedSize(horizontal: false, vertical: true)
                        .font(.tapso(.headline))
                        .foregroundStyle(TapsoColor.textPrimary)
                    ForEach(rows) { row in
                        ReturnTripRow(row: row, pin: pin(row), onPin: { onPin(row) }, onUnpin: onUnpin)
                        if row.id != rows.last?.id {
                            Divider().overlay(TapsoColor.separator)
                        }
                    }
                    if unavailable {
                        Text("returnTrip.pin.unavailable")
                            .font(.tapso(.footnote))
                            .foregroundStyle(TapsoColor.journeyNext)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    if rows.contains(where: { pin($0) == .tooEarly }) {
                        Text("returnTrip.pin.window")
                            .font(.tapso(.footnote))
                            .foregroundStyle(TapsoColor.textTertiary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Text("returnTrip.note")
                        .font(.tapso(.footnote))
                        .foregroundStyle(TapsoColor.textTertiary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }
}

struct ReturnTripRow: View {
    @Environment(\.dynamicTypeSize) private var typeSize
    let row: ReturnServiceRow
    var pin: TapsoAppModel.ReturnPinAvailability = .notOffered
    var onPin: () -> Void = {}
    var onUnpin: () -> Void = {}

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            summary
                .accessibilityElement(children: .combine)
            pinControl
        }
        // The parent scrolls. Never compress the departure deadline to make
        // the first direction fit beside the rest of tonight's information.
        .fixedSize(horizontal: false, vertical: true)
        .padding(.vertical, TapsoSpace.xxs)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// The countdown on the Lock Screen: offered while it fits a Live Activity's eight hours.
    @ViewBuilder
    private var pinControl: some View {
        switch pin {
        case .pinned:
            HStack(spacing: TapsoSpace.xs) {
                Label("returnTrip.pinned", systemImage: "lock.fill")
                    .font(.tapso(.footnote, .semibold))
                    .foregroundStyle(TapsoColor.decorative)
                Spacer(minLength: 0)
                Button("returnTrip.unpin", action: onUnpin)
                    .font(.tapso(.footnote, .semibold))
                    .frame(minHeight: TapsoSize.minimumTouch)
            }
        case .available:
            Button(action: onPin) {
                Label("returnTrip.pin", systemImage: "moon.stars")
                    .font(.tapso(.footnote, .semibold))
                    .frame(minHeight: TapsoSize.minimumTouch)
            }
            .foregroundStyle(TapsoColor.action)
        case .tooEarly, .notOffered:
            EmptyView()
        }
    }

    private var summary: some View {
        let direction = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: TapsoSpace.xs))
            : AnyLayout(HStackLayout(alignment: .center, spacing: TapsoSpace.xs))
        return VStack(alignment: .leading, spacing: 4) {
            direction {
                RouteBadge(number: row.route.routeNumber)
                Text(String(format: RideText.string("returnTrip.direction"), row.route.startStopName ?? "—", row.route.endStopName ?? "—"))
                    .font(.tapso(.subheadline, .semibold))
                    .foregroundStyle(TapsoColor.textPrimary)
                    .fixedSize(horizontal: false, vertical: true)
                if row.ridden {
                    Text("returnTrip.ridden")
                        .font(.tapso(.caption2, .bold))
                        .foregroundStyle(TapsoColor.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.horizontal, typeSize.isAccessibilitySize ? 0 : 6)
                        .padding(.vertical, 2)
                        .background(typeSize.isAccessibilitySize ? Color.clear : TapsoColor.backgroundElevated, in: Capsule())
                }
            }
            // The level's colour sits on its symbol; the words stay in ink, so the tangerine
            // "be at the stop by" (2.1:1 as text) reads, and no level is told by colour alone.
            Label {
                Text(verbatim: levelText)
                    .foregroundStyle(TapsoColor.textPrimary)
            } icon: {
                Image(systemName: levelSymbol)
                    .foregroundStyle(levelColor)
            }
            .font(.tapso(.subheadline, .bold))
            .fixedSize(horizontal: false, vertical: true)
            if let detail = detailText {
                Text(verbatim: detail)
                    .font(.tapso(.footnote))
                    .foregroundStyle(TapsoColor.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var advice: LastBusAdvice { row.advice }

    private var levelText: String {
        let by = advice.beAtStopBy ?? ""
        switch advice.level {
        case .comfortable: return RideText.string("returnTrip.level.comfortable")
        case .leaveBy: return String(format: RideText.string("returnTrip.level.leaveBy"), by)
        case .tight: return String(format: RideText.string("returnTrip.level.tight"), by)
        case .notRecommended:
            return RideText.string(advice.isGone ? "returnTrip.level.gone" : "returnTrip.level.now")
        case .unknown: return RideText.string("returnTrip.level.unknown")
        }
    }

    private var levelSymbol: String {
        switch advice.level {
        case .comfortable: "checkmark.circle.fill"
        case .leaveBy: "clock.fill"
        case .tight, .notRecommended: "exclamationmark.circle.fill"
        case .unknown: "questionmark.circle"
        }
    }

    private var levelColor: Color {
        switch advice.level {
        // From a timetable, never observed: neutral, not mint (U-09). The glyph carries the level.
        case .comfortable: TapsoColor.decorative
        case .leaveBy: TapsoColor.journeyArrival
        case .tight, .notRecommended: TapsoColor.journeyNext
        case .unknown: TapsoColor.textSecondary
        }
    }

    private var detailText: String? {
        var parts: [String] = []
        if let last = advice.lastDeparture {
            parts.append(String(format: RideText.string("returnTrip.last"), RideText.clock(last)))
        }
        if let headway = advice.headwayMinutes {
            let key = switch advice.day {
            case .weekday: "returnTrip.headway.weekday"
            case .saturday: "returnTrip.headway.saturday"
            case .sunday: "returnTrip.headway.sunday"
            }
            parts.append(String(format: RideText.string(key), headway))
        }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }
}


/// Availability means a valid destination for the app. Only the OS open result
/// can establish success. Never redirect a failed launch to a different provider.
enum WalkMapChoice: Hashable {
    case naver, kakao, apple

    static func options(naver: Bool, kakao: Bool, apple: Bool) -> [Self] {
        [naver ? Self.naver : nil, kakao ? Self.kakao : nil, apple ? Self.apple : nil].compactMap { $0 }
    }
}
