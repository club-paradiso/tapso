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
        ScrollView {
            CatalogBoardingContent(
                placeName: placeName,
                places: places,
                query: query,
                recentNames: model.library.recents.map(\.boardingStopName),
                nearby: model.nearbyBoarding,
                onNearby: { Task { await model.findNearbyBoarding(towardPlaceNamed: placeName) } },
                onChoose: { model.chooseBoardingPlace($0, destinationName: placeName) }
            )
        }
        .scrollDismissesKeyboard(.interactively)
        .background(TapsoColor.backgroundPrimary)
        .safeAreaInset(edge: .top) {
            HStack(spacing: TapsoSpace.sm) {
                Image(systemName: "magnifyingglass")
                    .foregroundStyle(TapsoColor.decorative)
                TextField("boardFirst.search.placeholder", text: $query)
                    .font(.tapso(.body))
                    .submitLabel(.search)
                    .autocorrectionDisabled()
                    .accessibilityIdentifier("boarding-query")
                if !query.isEmpty {
                    Button { query = "" } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(TapsoColor.textTertiary)
                            .frame(width: TapsoSize.minimumTouch, height: TapsoSize.minimumTouch)
                    }
                    .accessibilityLabel(Text("search.clear"))
                }
            }
            .padding(.leading, TapsoSpace.md)
            .frame(minHeight: TapsoSize.primaryButtonHeight)
            .background(TapsoColor.backgroundSecondary, in: RoundedRectangle(cornerRadius: TapsoRadius.md, style: .continuous))
            .padding(.horizontal, TapsoSpace.gutter)
            .padding(.bottom, TapsoSpace.xs)
            .background(TapsoColor.backgroundPrimary)
        }
        .navigationTitle(Text("boardFirst.step.boarding"))
        .navigationBarTitleDisplayMode(.inline)
    }
}

struct CatalogBoardingContent: View {
    let placeName: String
    let places: [BoardingPlace]
    let query: String
    var recentNames: [String] = []
    var nearby: NearbyBoarding = .idle
    var onNearby: () -> Void = {}
    let onChoose: (BoardingPlace) -> Void

    /// Up to this many places are listed without a search.
    private static let listAllLimit = 12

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
            DestinationRecap(destinationName: placeName)
            VStack(alignment: .leading, spacing: TapsoSpace.xs) {
                QuestionTitle("boardFirst.question")
                Text("boardFirst.note")
                    .font(.tapso(.footnote))
                    .foregroundStyle(TapsoColor.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            if !trimmed.isEmpty {
                let results = DestinationSearchIndex.filter(places, query: trimmed)
                if results.isEmpty {
                    NoticeCard(systemImage: "magnifyingglass", title: "search.empty.title", message: "boardFirst.search.empty", tint: TapsoColor.textTertiary)
                } else {
                    section("search.results", places: results, symbol: "mappin")
                }
            } else {
                nearbyBlock
                if !recents.isEmpty {
                    section("boardFirst.recent", places: recents, symbol: "clock.arrow.circlepath")
                }
                if places.count <= Self.listAllLimit {
                    section("boardFirst.all", places: places, symbol: "mappin")
                } else {
                    Label {
                        Text(String(format: RideText.string("boardFirst.search.hint"), places.count))
                    } icon: {
                        Image(systemName: "magnifyingglass")
                    }
                    .font(.tapso(.footnote))
                    .foregroundStyle(TapsoColor.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .padding(.horizontal, TapsoSpace.gutter)
        .padding(.vertical, TapsoSpace.lg)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder
    private var nearbyBlock: some View {
        switch nearby {
        case .idle:
            Button(action: onNearby) {
                Label("boardFirst.nearby.action", systemImage: "location")
            }
            .buttonStyle(SecondaryButtonStyle())
            .accessibilityIdentifier("boarding-nearby")
        case .locating:
            HStack(spacing: TapsoSpace.sm) {
                ProgressView()
                Text("boardFirst.nearby.locating")
                    .font(.tapso(.subheadline))
                    .foregroundStyle(TapsoColor.textSecondary)
            }
            .frame(maxWidth: .infinity, minHeight: 48)
        case .unavailable:
            VStack(alignment: .leading, spacing: TapsoSpace.xs) {
                Text("boardFirst.nearby.unavailable")
                    .font(.tapso(.footnote))
                    .foregroundStyle(TapsoColor.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                Button("boardFirst.nearby.retry", action: onNearby)
                    .font(.tapso(.footnote, .semibold))
            }
        case .approximateOnly:
            // Approximate Location cannot tell one pole from the one across the road.
            Text("boardFirst.nearby.approximate")
                .font(.tapso(.footnote))
                .foregroundStyle(TapsoColor.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
        case let .found(found):
            if !found.isEmpty {
                section("boardFirst.nearby.title", places: found, symbol: "location.fill")
            }
        }
    }

    private func section(_ title: LocalizedStringKey, places: [BoardingPlace], symbol: String) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            SectionTitle(title)
                .padding(.bottom, TapsoSpace.xxs)
            ForEach(places) { place in
                StopRow(
                    name: place.name,
                    detail: String(format: RideText.string("boardFirst.routeCount"), place.routeCount),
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
        ScrollView {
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
                }
                .padding(.horizontal, TapsoSpace.gutter)
                .padding(.top, TapsoSpace.lg)
                .task(id: boardingName + "→" + placeName) {
                    // Re-read each minute: the answer changes with the clock (`TransitAPINightGuard.refreshDate`).
                    while !Task.isCancelled {
                        await model.loadHomeLastBus(for: trips)
                        try? await Task.sleep(nanoseconds: UInt64(TransitAPINightGuard.refreshFallbackSeconds) * 1_000_000_000)
                    }
                }
            }
            CatalogTripsContent(
                boardingName: boardingName,
                placeName: placeName,
                trips: trips,
                arrivals: model.tripArrivals,
                readAt: model.tripArrivalsReadAt,
                distinctions: model.tripDistinctions(trips),
                onChoose: { trip in Task { await model.chooseTrip(trip, placeName: placeName) } }
            )
        }
        .refreshable { await model.loadTripArrivals(trips) }
        // Positions age: re-read while this screen is visible, stop when it goes
        // (the task is cancelled with the view). The first read was started on entry.
        .task(id: boardingName + "→" + placeName) {
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: TapsoAppModel.tripArrivalRefreshSeconds * 1_000_000_000)
                guard !Task.isCancelled else { break }
                await model.loadTripArrivals(model.trips(fromBoardingNamed: boardingName, toPlaceNamed: placeName))
            }
        }
        .background(TapsoColor.backgroundPrimary)
        .navigationTitle(Text("setup.step.route"))
        .navigationBarTitleDisplayMode(.inline)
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
    let onChoose: (TripOption) -> Void

    var body: some View {
        // The age decides how positions are drawn; redrawn every 10 s so it never lies.
        TimelineView(.periodic(from: .now, by: 10)) { context in
            content(ranked: ranked(at: context.date), stale: isStale(at: context.date), age: age(at: context.date))
        }
    }

    // The freshness policy lives in transit-core (`TripPositionFreshness`); the view only draws it.
    private func age(at now: Date) -> Int? {
        TripPositionFreshness.ageSeconds(readAt: readAt, now: now)
    }

    /// Order, "nearest now" and "fewest stops" all come from the core (`TripRanking`):
    /// positions older than the freshness bound stop counting, and the order is the shortest ride.
    private func ranked(at now: Date) -> [RankedTrip] {
        TripRanking.rank(trips, approaches: arrivals.compactMapValues(\.approach), readAt: readAt, now: now)
    }

    private func isStale(at now: Date) -> Bool {
        TripPositionFreshness.isStale(readAt: readAt, now: now)
    }

    @ViewBuilder
    private func content(ranked: [RankedTrip], stale: Bool, age: Int?) -> some View {
        VStack(alignment: .leading, spacing: TapsoSpace.lg) {
            TapsoCard {
                StopPair(boarding: boardingName, destination: placeName)
            }
            QuestionTitle("route.question")
            if let age {
                Label(
                    String(format: RideText.string(stale ? "boardFirst.arrival.stale" : "boardFirst.arrival.age"), age),
                    systemImage: stale ? "clock.badge.exclamationmark" : "clock"
                )
                .font(.tapso(.footnote, .semibold))
                .foregroundStyle(stale ? TapsoColor.textPrimary : TapsoColor.textSecondary)
                .accessibilityIdentifier("trips-age")
            }
            // Why the list is in this order, in one line: by observed buses, or by ride length.
            Label(
                LocalizedStringKey(ranked.contains(where: \.isBest) ? "boardFirst.trips.order.nearest" : "boardFirst.trips.order.shortest"),
                systemImage: "arrow.up.arrow.down"
            )
            .font(.tapso(.footnote, .semibold))
            .foregroundStyle(TapsoColor.textSecondary)
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityIdentifier("trips-order")
            VStack(spacing: TapsoSpace.sm) {
                ForEach(ranked) { item in
                    Button { onChoose(item.trip) } label: {
                        // A stale position never earns the "nearest now" highlight (`TripRanking`).
                        card(item.trip, soonest: item.isBest, shortest: item.isShortest, stale: stale)
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("trip-\(item.trip.id)")
                }
            }
            Label("boardFirst.trips.note", systemImage: "info.circle")
                .font(.tapso(.footnote))
                .foregroundStyle(TapsoColor.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, TapsoSpace.gutter)
        .padding(.vertical, TapsoSpace.lg)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func card(_ trip: TripOption, soonest: Bool, shortest: Bool, stale: Bool) -> some View {
        HStack(alignment: .center, spacing: TapsoSpace.sm) {
            VStack(alignment: .leading, spacing: TapsoSpace.xs) {
                HStack(spacing: TapsoSpace.xs) {
                    RouteBadge(number: trip.route.routeNo)
                    if soonest {
                        Text("boardFirst.trips.soonest")
                            .font(.tapso(.caption2, .bold))
                            .foregroundStyle(TapsoColor.textOnAccent)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            // Mint like the card's outline: tangerine belongs to the destination.
                            .background(TapsoColor.journeyActive, in: Capsule())
                    }
                    if shortest {
                        // A fact of the stop list, not an observation: never mint.
                        Text("boardFirst.trips.shortest")
                            .font(.tapso(.caption2, .bold))
                            .foregroundStyle(TapsoColor.textSecondary)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .overlay { Capsule().stroke(TapsoColor.textTertiary, lineWidth: 1) }
                    }
                }
                Text(String(format: RideText.string("route.headsign"), trip.terminus))
                    .font(.tapso(.body, .semibold))
                    .foregroundStyle(TapsoColor.textPrimary)
                Text(detail(trip))
                    .font(.tapso(.footnote))
                    .foregroundStyle(TapsoColor.textSecondary)
            }
            .multilineTextAlignment(.leading)
            Spacer(minLength: TapsoSpace.xs)
            arrival(arrivals[trip.id], stale: stale)
            Image(systemName: "chevron.forward")
                .font(.tapso(.footnote, .bold))
                .foregroundStyle(TapsoColor.textTertiary)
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
        .accessibilityElement(children: .combine)
    }

    /// Ride length, and for twins (one stop list under two provider route IDs,
    /// `DECISIONS.md`) which of them: their buses report on their own IDs.
    private func detail(_ trip: TripOption) -> String {
        let length = String(format: RideText.string("boardFirst.trips.rideLength"), trip.stopCount)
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
    private func arrival(_ arrival: TripArrival?, stale: Bool) -> some View {
        switch arrival {
        case .loading, .none:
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
                }
            }
            // Mint only while current; an old position is drawn neutral.
            .foregroundStyle(stale ? TapsoColor.textTertiary : TapsoColor.mintDeep)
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
