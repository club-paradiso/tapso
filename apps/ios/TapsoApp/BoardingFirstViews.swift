import SwiftUI
import TapsoTransit

// Boarding-first setup on the catalog (destination → 어디서 타요? → 탈 수 있는 버스).
// A rider thinks "I board here and get off there". The old screen asked them to
// pick a route variant by its terminus and origin ("한라병원 출발 · 1곳에서 탈 수
// 있어요") before they had said where they stand.
// Figma: no Figma component yet; drawn inside the screens.

/// "어디서 타요?": only the stops from which some bus reaches the destination.
struct CatalogBoardingView: View {
    @Bindable var model: TapsoAppModel
    let placeName: String
    @State private var query = ""

    var body: some View {
        let places = model.boardingPlaces(towardPlaceNamed: placeName)
        RideSetupScreen(title: "boardFirst.step.boarding") {
            CatalogBoardingContent(
                placeName: placeName,
                places: places,
                query: query,
                recentNames: model.library.recents.map(\.boardingStopName),
                nearby: model.nearbyBoarding,
                walkMeters: model.nearbyWalkMeters,
                transferOrigins: model.transferOrigins(towardPlaceNamed: placeName, query: query),
                onChooseTransfer: { model.chooseTransferOrigin($0, destinationName: placeName) },
                onNearby: { Task { await model.findNearbyBoarding(towardPlaceNamed: placeName) } },
                onChoose: { model.chooseBoardingPlace($0, destinationName: placeName) }
            )
        }
        .rideSetupSearch($query, prompt: "boardFirst.search.placeholder")
        .task(id: placeName) { await model.findNearbyBoardingIfAllowed(towardPlaceNamed: placeName) }
    }
}

struct CatalogBoardingContent: View {
    let placeName: String
    let places: [BoardingPlace]
    let query: String
    var recentNames: [String] = []
    var nearby: NearbyBoarding = .idle
    /// Straight-line metres to the places "내 근처" found, by name.
    var walkMeters: [String: Int] = [:]
    /// Places matching the query that no single bus leaves for the destination.
    var transferOrigins: [BoardingPlace] = []
    var onChooseTransfer: (BoardingPlace) -> Void = { _ in }
    var onNearby: () -> Void = {}
    let onChoose: (BoardingPlace) -> Void

    /// Up to this many places are listed before "모두 보기".
    static let listAllLimit = 12
    @State private var showsAll = false

    /// Boarding places without a search, most buses first (`TAPSO_V6_CLARITY.md`, D1): V5
    /// listed nothing past twelve and asked the rider, who had just searched, to type again.
    /// A place more buses leave from is the likelier answer; equal counts keep catalog order.
    static func listed(_ places: [BoardingPlace]) -> [BoardingPlace] {
        places.enumerated()
            .sorted { $0.element.routeCount != $1.element.routeCount ? $0.element.routeCount > $1.element.routeCount : $0.offset < $1.offset }
            .map(\.element)
    }

    private var trimmed: String { query.trimmingCharacters(in: .whitespacesAndNewlines) }

    private var recents: [BoardingPlace] {
        var seen = Set<String>()
        return recentNames.compactMap { name in
            let key = DestinationSearchIndex.placeName(name)
            guard seen.insert(key).inserted else { return nil }
            return places.first { $0.name == key }
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: TapsoSpace.lg) {
            // The question first, then where the ride ends, small (D3).
            RideSetupQuestion(key: "boardFirst.question") {
                Text("boardFirst.note")
                    .font(.tapso(.footnote))
                    .foregroundStyle(TapsoColor.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                DestinationRecap(destinationName: placeName)
            }

            if !trimmed.isEmpty {
                let results = DestinationSearchIndex.filter(places, query: trimmed)
                if results.isEmpty, transferOrigins.isEmpty {
                    NoticeCard(systemImage: "magnifyingglass", title: "search.empty.title", message: "boardFirst.search.empty", tint: TapsoColor.textTertiary)
                } else if !results.isEmpty {
                    section("search.results", places: results, symbol: "mappin")
                }
                if !transferOrigins.isEmpty {
                    // No single bus runs from these to the destination: one change does.
                    VStack(alignment: .leading, spacing: 0) {
                        SectionTitle("boardFirst.transfer.title")
                            .padding(.bottom, TapsoSpace.xxs)
                        ForEach(transferOrigins) { place in
                            StopRow(
                                name: place.name,
                                detail: RideText.string("boardFirst.transfer.rowDetail"),
                                systemImage: "arrow.triangle.swap",
                                tint: TapsoColor.decorative
                            ) { onChooseTransfer(place) }
                            .accessibilityIdentifier("transfer-origin-\(place.name)")
                            Divider().overlay(TapsoColor.separator)
                        }
                    }
                }
            } else {
                nearbyBlock
                if !recents.isEmpty {
                    section("boardFirst.recent", places: recents, symbol: "clock.arrow.circlepath")
                }
                let listed = Self.listed(places)
                section(places.count > Self.listAllLimit ? "boardFirst.all.mostBuses" : "boardFirst.all",
                        places: showsAll ? listed : Array(listed.prefix(Self.listAllLimit)), symbol: "mappin")
                if !showsAll, places.count > Self.listAllLimit {
                    Button {
                        withAnimation(TapsoMotion.settle) { showsAll = true }
                    } label: {
                        Text(String(format: RideText.string("boardFirst.all.showAll"), places.count))
                            .font(.tapso(.subheadline, .semibold))
                            .frame(minHeight: TapsoSize.minimumTouch)
                    }
                    .foregroundStyle(TapsoColor.decorative)
                    .accessibilityIdentifier("boarding-show-all")
                }
            }
        }
        .padding(.horizontal, TapsoSpace.gutter)
        .padding(.vertical, TapsoSpace.lg)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var nearbyBlock: some View {
        SetupNearbyContent(state: nearby, onNearby: onNearby) { found in
            section("boardFirst.nearby.title", places: found, symbol: "location.fill", walk: true)
        }
    }

    /// A nearby place says how far it is: "가까운 순서" without a distance asks the rider to trust it.
    private func detail(_ place: BoardingPlace, walk: Bool) -> String {
        let routes = RideText.routeCount(place.routeCount)
        guard walk, let meters = walkMeters[place.name] else { return routes }
        return String(format: RideText.string("boardFirst.nearby.detail"), NearbyStops.walkMinutes(forStraightLine: Double(meters)), meters) + " · " + routes
    }

    private func section(_ title: LocalizedStringKey, places: [BoardingPlace], symbol: String, walk: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            SectionTitle(title)
                .padding(.bottom, TapsoSpace.xxs)
            ForEach(places) { place in
                StopRow(
                    name: place.name,
                    detail: detail(place, walk: walk),
                    systemImage: symbol,
                    tint: TapsoColor.decorative
                ) { onChoose(place) }
                .accessibilityIdentifier("boarding-\(place.name)")
                Divider().overlay(TapsoColor.separator)
            }
        }
    }
}

/// "어떤 버스를 탈까요?" with both ends fixed: only the buses from here to there,
/// the one nearest along its own route first.
struct CatalogTripsView: View {
    @Bindable var model: TapsoAppModel
    let placeName: String
    let boardingName: String

    var body: some View {
        let trips = model.trips(fromBoardingNamed: boardingName, toPlaceNamed: placeName)
        RideSetupScreen(title: "setup.step.route") {
            if model.isHome(placeName) {
                // The destination is home: what the timetable says about the last bus there.
                TimelineView(.periodic(from: .now, by: 30)) { context in
                    let rows = model.homeLastBusRows(for: trips, now: context.date)
                    let lastChance = HomeReturn.lastChance(rows)
                    HomeLastBusCard(
                        rows: rows,
                        loading: model.homeLastBusLoading(for: trips),
                        warning: model.homeWarning,
                        warningDenied: model.homeWarningDenied,
                        countdownPinned: lastChance.map { model.pinnedReturn?.routeID == "home:" + $0.routeNo } ?? false,
                        countdownAvailable: lastChance.map { model.homeCountdown(for: $0, boardingName: boardingName, now: context.date) != nil } ?? false,
                        now: context.date,
                        onWarn: { row in Task { await model.scheduleHomeWarning(row) } },
                        onCancelWarning: { Task { await model.cancelHomeWarning() } },
                        onCountdown: { row in Task { await model.pinHomeCountdown(row, boardingName: boardingName) } }
                    )
                    .task(id: model.homeWarning.map { $0.fireAt <= context.date }) {
                        model.expireHomeWarning(now: context.date)
                    }
                }
                .padding(.horizontal, TapsoSpace.gutter)
                .padding(.top, TapsoSpace.lg)
                // Re-read each minute: the answer changes with the clock (`TransitAPINightGuard.refreshDate`).
                .periodicTask(id: boardingName + "→" + placeName, every: TransitAPINightGuard.refreshFallbackSeconds, startsImmediately: true) {
                    await model.loadHomeLastBus(for: trips)
                }
            }
            CatalogTripsContent(
                boardingName: boardingName,
                placeName: placeName,
                trips: trips,
                arrivals: model.tripArrivals,
                readAt: model.tripArrivalsReadAt,
                distinctions: model.tripDistinctions(trips),
                rideMeters: model.rideMeters(trips),
                walkMeters: model.nearbyWalkMeters[boardingName],
                estimateRows: model.tripEstimateRows,
                estimatesReceivedAt: model.tripEstimatesReceivedAt,
                onChoose: { trip in Task { await model.chooseTrip(trip, placeName: placeName) } }
            )
        }
        .refreshable { await model.loadTripArrivals(trips) }
        // Positions age: re-read while this screen is visible, stop when it goes
        // (the task is cancelled with the view). The first read was started on entry.
        .periodicTask(id: boardingName + "→" + placeName, every: TimeInterval(TapsoAppModel.tripArrivalRefreshSeconds)) {
            await model.loadTripArrivals(model.trips(fromBoardingNamed: boardingName, toPlaceNamed: placeName))
        }

    }
}

struct CatalogTripsContent: View {
    let boardingName: String
    let placeName: String
    let trips: [TripOption]
    let arrivals: [String: TripArrival]
    /// When the positions were last read; `nil` before the first read finishes.
    var readAt: Date? = nil
    /// Same number, same terminus, different stops: what tells each apart (by trip id).
    var distinctions: [String: TripDistinction] = [:]
    /// Metres each trip rides along its route, by trip id (`DestinationSearchIndex.rideMeters`).
    var rideMeters: [String: Int] = [:]
    /// Straight-line metres from the rider to the boarding place, only after "내 근처".
    var walkMeters: Int? = nil
    /// The provider's arrival estimates for the boarding stop, and when the server read them.
    var estimateRows: [TransitAPIArrival] = []
    var estimatesReceivedAt: Date? = nil
    let onChoose: (TripOption) -> Void

    var body: some View {
        // The age decides how positions are drawn; redrawn every 10 s so it never lies.
        TimelineView(.periodic(from: .now, by: 10)) { context in
            content(
                ranked: ranked(at: context.date), stale: isStale(at: context.date), age: age(at: context.date),
                estimates: ArrivalEstimates.byTrip(trips, rows: estimateRows, receivedAt: estimatesReceivedAt, now: context.date)
            )
        }
    }

    // The freshness policy lives in transit-core (`TripPositionFreshness`); the view only draws it.
    private func age(at now: Date) -> Int? {
        TripPositionFreshness.ageSeconds(readAt: readAt, now: now)
    }

    /// Order, "nearest now" and "fewest stops" all come from the core (`TripRanking`):
    /// positions older than the freshness bound stop counting, and the order is the shortest ride.
    private func ranked(at now: Date) -> [RankedTrip] {
        TripRanking.rank(trips, approaches: arrivals.compactMapValues(\.approach), readAt: readAt, now: now, rideMeters: rideMeters)
    }

    private func isStale(at now: Date) -> Bool {
        TripPositionFreshness.isStale(readAt: readAt, now: now)
    }

    @ViewBuilder
    private func content(ranked: [RankedTrip], stale: Bool, age: Int?, estimates: [String: TripArrivalEstimate]) -> some View {
        VStack(alignment: .leading, spacing: TapsoSpace.lg) {
            RideSetupQuestion(key: "route.question") {
                TapsoCard {
                    StopPair(boarding: boardingName, destination: placeName)
                }
            }
            if let walkMeters {
                // A straight line and a walking pace: an estimate, and labelled as one.
                Label(
                    String(format: RideText.string("boardFirst.trips.walk"), NearbyStops.walkMinutes(forStraightLine: Double(walkMeters)), walkMeters),
                    systemImage: "figure.walk"
                )
                .font(.tapso(.footnote, .semibold))
                .foregroundStyle(TapsoColor.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("trips-walk")
            }
            if let age {
                Label(
                    String(format: RideText.string(stale ? "boardFirst.arrival.stale" : "boardFirst.arrival.age"), age),
                    systemImage: stale ? "clock.badge.exclamationmark" : "clock"
                )
                .font(.tapso(.footnote, .semibold))
                .foregroundStyle(stale ? TapsoColor.textPrimary : TapsoColor.textSecondary)
                .accessibilityIdentifier("trips-age")
            }
            HStack(alignment: .center) {
                VStack(alignment: .leading, spacing: TapsoSpace.xxs) {
                    Text("boardFirst.trips.direct").font(.tapso(.headline))
                    NoteLine(LocalizedStringKey(orderKey(ranked)))
                        .accessibilityIdentifier("trips-order")
                }
                InfoButton(title: "boardFirst.trips.direct", topics: [
                    InfoTopic(id: "position", title: "boardFirst.trips.direct",
                              paragraphs: [RideText.string("boardFirst.trips.note")]),
                    InfoTopic(id: "estimate", title: "boardFirst.estimate.title",
                              paragraphs: [RideText.string("boardFirst.estimate.note")])
                ])
            }
            LazyVStack(spacing: TapsoSpace.sm) {
                ForEach(ranked) { item in
                    Button { onChoose(item.trip) } label: {
                        // A stale position never earns the "nearest now" highlight (`TripRanking`).
                        card(item, stale: stale, estimate: estimates[item.trip.id])
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("trip-\(item.trip.id)")
                }
            }

        }
        .padding(.horizontal, TapsoSpace.gutter)
        .padding(.vertical, TapsoSpace.lg)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// Why the list is in this order. Without bus positions it is the shortest ride, in
    /// whichever unit the whole list could be measured in.
    private func orderKey(_ ranked: [RankedTrip]) -> String {
        if ranked.contains(where: \.isBest) { return "boardFirst.trips.order.nearest" }
        let byRoad = !ranked.isEmpty && ranked.allSatisfy { $0.rideMeters != nil }
        return byRoad ? "boardFirst.trips.order.shortestRoad" : "boardFirst.trips.order.shortest"
    }

    @Environment(\.dynamicTypeSize) private var typeSize

    private func card(_ item: RankedTrip, stale: Bool, estimate: TripArrivalEstimate?) -> some View {
        let trip = item.trip
        let soonest = item.isBest
        let layout = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: TapsoSpace.sm))
            : AnyLayout(HStackLayout(alignment: .center, spacing: TapsoSpace.sm))
        let length = detail(trip, rideMeters: item.rideMeters)
        let position = arrivals[trip.id] ?? .loading
        let estimateText = estimate.map { value in
            value.minutes.map { String(format: RideText.string("boardFirst.estimate.minutes"), $0) }
                ?? RideText.string("boardFirst.estimate.soon")
        }
        return layout {
            VStack(alignment: .leading, spacing: TapsoSpace.xs) {
                // Both claims can hold at once; side by side they were cut to "가장 가까이…",
                // so when they do not fit beside the badge they take their own line.
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: TapsoSpace.xs) {
                        RouteBadge(number: trip.route.routeNo)
                        chips(item)
                    }
                    VStack(alignment: .leading, spacing: TapsoSpace.xs) {
                        RouteBadge(number: trip.route.routeNo)
                        chips(item)
                    }
                }
                Text(String(format: RideText.string("route.headsign"), trip.terminus))
                    .font(.tapso(.body, .semibold))
                    .foregroundStyle(TapsoColor.textPrimary)
                Text(length)
                    .font(.tapso(.footnote))
                    .fixedSize(horizontal: false, vertical: true)
                    .foregroundStyle(TapsoColor.textSecondary)
            }
            .multilineTextAlignment(.leading)
            if !typeSize.isAccessibilitySize { Spacer(minLength: TapsoSpace.xs) }
            VStack(alignment: typeSize.isAccessibilitySize ? .leading : .trailing, spacing: 2) {
                arrival(stale ? .unavailable : position)
                if let estimateText {
                    // The provider's estimate: its own line and label, never the mint of an observed bus.
                    Text(estimateText)
                        .font(.tapso(.caption, .semibold))
                        .monospacedDigit()
                        .foregroundStyle(TapsoColor.textSecondary)
                        .multilineTextAlignment(.trailing)
                }
            }
            if !typeSize.isAccessibilitySize {
                Image(systemName: "chevron.forward")
                    .font(.tapso(.footnote, .bold))
                    .foregroundStyle(TapsoColor.textTertiary)
            }
        }
        .padding(TapsoSpace.md)
        .background(TapsoColor.backgroundSecondary, in: RoundedRectangle(cornerRadius: TapsoRadius.lg, style: .continuous))
        .overlay {
            if soonest {
                RoundedRectangle(cornerRadius: TapsoRadius.lg, style: .continuous)
                    .stroke(TapsoColor.journeyActive, lineWidth: 2)
            }
        }
        .contentShape(Rectangle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: Self.sentence(
            route: trip.route.routeNo, direction: trip.terminus, boarding: boardingName,
            destination: placeName, detail: length, position: position, stale: stale,
            estimate: estimateText, nearest: soonest, shortest: item.shortestBy != nil
                ? RideText.string(item.shortestBy == .distance ? "boardFirst.trips.shortestRoad" : "boardFirst.trips.shortest") : nil
        )))
    }

    private static func approachDistance(_ meters: Int) -> String {
        String(format: RideText.string("distance.about"), RideText.distance(meters))
    }

    static func sentence(route: String, direction: String, boarding: String, destination: String,
                         detail: String, position: TripArrival, stale: Bool, estimate: String?,
                         nearest: Bool, shortest: String?) -> String {
        let status: String
        switch stale ? TripArrival.unavailable : position {
        case .loading: status = RideText.string("boardFirst.arrival.loading")
        case .noneNearby: status = RideText.string("boardFirst.arrival.none")
        case .notChecked: status = RideText.string("boardFirst.arrival.notChecked")
        case .unavailable: status = RideText.string("boardFirst.arrival.unavailable")
        case let .approaching(bus):
            let stops = bus.stopsAway == 0 ? RideText.string("boardFirst.arrival.atStop")
                : String(format: RideText.string(bus.stopsAway == 1 ? "a11y.compact.waiting.one" : "a11y.compact.waiting"), bus.stopsAway)
            if bus.stopsAway > 0, let meters = bus.metersAway {
                status = stops + ", " + Self.approachDistance(meters)
            } else {
                status = stops
            }
        }
        let parts: [String?] = [
            String(format: RideText.string("a11y.route"), route),
            String(format: RideText.string("route.headsign"), direction),
            status, estimate,
            String(format: RideText.string("a11y.stopPair"), boarding, destination),
            detail, nearest && !stale ? RideText.string("boardFirst.trips.soonest") : nil, shortest
        ]
        return parts.compactMap { $0 }.joined(separator: ", ")
    }

    @ViewBuilder
    private func chips(_ item: RankedTrip) -> some View {
        if item.isBest {
            Text("boardFirst.trips.soonest")
                .font(.tapso(.caption2, .bold))
                .foregroundStyle(TapsoColor.textOnAccent)
                .padding(.horizontal, 6)
                .padding(.vertical, 2)
                // Mint like the card's outline: tangerine belongs to the destination.
                .background(TapsoColor.journeyActive, in: Capsule())
                .fixedSize()
        }
        if let basis = item.shortestBy {
            // A fact of the stop list, not an observation: never mint.
            Text(LocalizedStringKey(basis == .distance ? "boardFirst.trips.shortestRoad" : "boardFirst.trips.shortest"))
                .font(.tapso(.caption2, .bold))
                .foregroundStyle(TapsoColor.textSecondary)
                .padding(.horizontal, 6)
                .padding(.vertical, 2)
                .overlay { Capsule().stroke(TapsoColor.textTertiary, lineWidth: 1) }
                .fixedSize()
        }
    }

    /// Ride length, and for twins (one stop list under two provider route IDs,
    /// `DECISIONS.md`) which of them: their buses report on their own IDs.
    private func detail(_ trip: TripOption, rideMeters: Int?) -> String {
        // Stops and road together: 5 stops on an express and 5 on a local are not the same ride.
        let length = rideMeters.map { String(format: RideText.string("boardFirst.trips.rideLengthRoad"), trip.stopCount, RideText.distance($0)) }
            ?? String(format: RideText.string("boardFirst.trips.rideLength"), trip.stopCount)
        let twins = trips
            .filter { $0.route.routeNo == trip.route.routeNo && $0.route.stops == trip.route.stops }
            .sorted { $0.route.routeId < $1.route.routeId }
        if twins.count > 1, let ordinal = twins.firstIndex(where: { $0.id == trip.id }) {
            return length + " · " + String(format: RideText.string("boardFirst.trips.twin"), ordinal + 1, twins.count)
        }
        switch distinctions[trip.id] {
        case let .via(stop)?: return length + " · " + String(format: RideText.string("boardFirst.trips.via"), stop)
        case let .skips(stop)?: return length + " · " + String(format: RideText.string("boardFirst.trips.skips"), stop)
        case let .ordinal(position, of: count)?: return length + " · " + String(format: RideText.string("boardFirst.trips.variant"), position, count)
        case nil: return length
        }
    }

    @ViewBuilder
    private func arrival(_ arrival: TripArrival) -> some View {
        switch arrival {
        case .loading:
            ProgressView()
                .accessibilityLabel(Text("boardFirst.arrival.loading"))
        case let .approaching(approach):
            let count = approach.stopsAway
            VStack(alignment: .trailing, spacing: 0) {
                if count == 0 {
                    Text("boardFirst.arrival.atStop")
                        .font(.tapso(.subheadline, .heavy))
                } else {
                    Text(verbatim: String(count))
                        .font(.tapso(.title2, .black))
                        .monospacedDigit()
                    Text("boardFirst.arrival.stopsAway")
                        .font(.tapso(.caption2, .bold))
                    if let meters = approach.metersAway {
                        // What the order is by: the road the bus still has to cover.
                        Text(Self.approachDistance(meters))
                            .font(.tapso(.caption2))
                            .monospacedDigit()
                    }
                }
            }
            // Only current positions reach this branch.
            .foregroundStyle(TapsoColor.mintDeep)
        case .noneNearby:
            Text("boardFirst.arrival.none")
                .font(.tapso(.caption, .semibold))
                .foregroundStyle(TapsoColor.textTertiary)
                .multilineTextAlignment(.trailing)
        case .notChecked:
            Text("boardFirst.arrival.notChecked")
                .font(.tapso(.caption, .semibold))
                .foregroundStyle(TapsoColor.textTertiary)
                .multilineTextAlignment(.trailing)
        case .unavailable:
            Image(systemName: "wifi.slash")
                .foregroundStyle(TapsoColor.textTertiary)
                .accessibilityLabel(Text("boardFirst.arrival.unavailable"))
        }
    }
}
