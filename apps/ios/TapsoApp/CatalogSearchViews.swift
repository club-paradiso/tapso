import SwiftUI
import TapsoTransit

// Destination-first on real Jeju data: the canonical catalog (`GET /v1/catalog`),
// searched on the phone. Where you get off → which bus reaches it (each
// variant kept apart) → the server's current stop list with that stop fixed →
// where you board → the bus. Figma: no current frames; the V2 destination
// search (`157:179`) and route select (`157:245`) layouts, on real data.

/// Search results and recents over the catalog.
struct CatalogDestinationSearchContent: View {
    let query: String
    let index: DestinationSearchIndex
    let recentNames: [String]
    /// The catalog's build date, shown: the network is official data as of that day, not live.
    let generatedAt: String
    var refreshFailed = false
    /// Also look the query up as a place or address (Apple Maps) and offer the stops near it.
    /// Off in snapshots, which must not reach the network.
    var lookupPlaces = true
    var onOrigin: ((TransitAPIRoute) -> Void)? = nil
    let onChoose: (DestinationPlace) -> Void

    private var trimmed: String { query.trimmingCharacters(in: .whitespacesAndNewlines) }
    /// Stop names first; then the curated tourist spots a foreign-language query names
    /// ("Seongsan", "城山日出峰"), each as its official Korean stop.
    /// Then stops found by Latin letters (`DestinationSearchIndex.latinSearch`).
    private var results: [DestinationPlace] {
        guard !trimmed.isEmpty else { return [] }
        let stops = index.search(trimmed)
        var known = Set(stops.map(\.id))
        let curated = index.touristSearch(trimmed).filter { known.insert($0.id).inserted }
        // Latin letters: a romanised stop name or a facility word ("sicheong", "airport").
        // Search only; every row still shows the official Korean name.
        let latin = index.latinSearch(trimmed).filter { known.insert($0.id).inserted }
        let combined = stops + curated + latin
        if trimmed.lowercased() == "airport" { return combined.filter { $0.name.hasPrefix("제주국제공항") } }
        return combined
    }
    private var language: JourneyLanguage { .current }
    private var recents: [DestinationPlace] {
        recentNames.compactMap { name in
            let key = DestinationSearchIndex.placeName(name)
            return index.places.first { $0.name == key }
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: TapsoSpace.lg) {
            if trimmed.isEmpty {
                if !recents.isEmpty {
                    section("search.recent", places: recents, symbol: "clock.arrow.circlepath")
                }
                Label {
                    Text(String(format: RideText.string("search.catalog.hint"), index.places.count))
                } icon: {
                    Image(systemName: "magnifyingglass")
                }
                .font(.tapso(.footnote))
                .foregroundStyle(TapsoColor.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
            } else if results.isEmpty {
                // One empty state (`TAPSO_V6_CLARITY.md`, C4): when the place search takes over,
                // a line says so and that section speaks; V5 stacked a card on top of it.
                if lookupPlaces, Self.placeLookupRuns(trimmed) {
                    NoteLine("search.catalog.noStopName", systemImage: "magnifyingglass")
                    PlaceLookupSection(query: query, index: index, stopsMatched: false, onChoose: onChoose)
                        .id(trimmed)
                } else {
                    NoticeCard(
                        systemImage: "magnifyingglass",
                        title: "search.empty.title",
                        message: "search.catalog.empty",
                        tint: TapsoColor.textTertiary
                    )
                }
            } else {
                section("search.results", places: results, symbol: "mappin")
                if let onOrigin, let guide = allTouristStopGuides.first(where: { $0.stopId == "JEB405000663" && $0.matches(trimmed) }) {
                    DisclosureGroup(String(format: RideText.string("live.route.from"), guide.spotName(for: language))) {
                        ForEach(index.catalog.routes.filter { route in
                            guard let first = route.stops.first else { return false }
                            let stop = index.catalog.stops[first]
                            return guide.poleIDs.contains(stop.id) && !stop.name.contains("입구") && !stop.name.contains("하차전용")
                        }, id: \.routeId) { variant in
                            let route = index.catalog.apiRoute(variant)
                            Button { onOrigin(route) } label: { LiveRouteRow(route: route) }
                        }
                    }
                }
                if lookupPlaces {
                    PlaceLookupSection(query: query, index: index, stopsMatched: true, onChoose: onChoose)
                        .id(trimmed)
                }
            }
            // The data's date belongs under results (C2); a failed refresh is said always.
            if refreshFailed || !trimmed.isEmpty {
                Label {
                    Text(String(format: RideText.string(refreshFailed ? "search.catalog.asOfStale" : "search.catalog.asOf"), Self.day(generatedAt)))
                } icon: {
                    Image(systemName: "info.circle")
                }
                .font(.tapso(.caption))
                .foregroundStyle(TapsoColor.textTertiary)
                .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.horizontal, TapsoSpace.gutter)
        .padding(.vertical, TapsoSpace.md)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func section(_ title: LocalizedStringKey, places: [DestinationPlace], symbol: String) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            SectionTitle(title)
                .padding(.bottom, TapsoSpace.xxs)
            ForEach(places) { place in
                StopRow(
                    name: place.name,
                    detail: detail(for: place),
                    systemImage: symbol,
                    tint: TapsoColor.tangerine
                ) { onChoose(place) }
                Divider().overlay(TapsoColor.separator)
            }
        }
    }

    /// The route count; for a curated tourist stop outside Korean, the spot's name in the
    /// rider's language first. The official Korean stop name stays the row's title.
    private func detail(for place: DestinationPlace) -> String {
        let routes = RideText.routeCount(place.routeCount)
        guard language != .ko, !place.name.contains("입구"), let guide = index.touristGuide(for: place) else { return routes }
        return "\(guide.spotName(for: language)) · \(routes)"
    }

    /// The place search starts at two letters (`PlaceLookupSection.runs`).
    static func placeLookupRuns(_ trimmed: String) -> Bool { trimmed.count >= 2 }

    /// "2026-10-03T07:41:12.000Z" → "2026-10-03".
    static func day(_ timestamp: String) -> String {
        String(timestamp.prefix(10))
    }
}

/// The catalog is not on the phone yet: loading, or why not, and the way that works without it.
struct CatalogPendingContent: View {
    let status: CatalogStatus
    let onRetry: () -> Void
    let onLive: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: TapsoSpace.lg) {
            switch status {
            case let .failed(failure):
                LiveFailureNotice(failure: failure, retry: onRetry)
            default:
                HStack(spacing: TapsoSpace.sm) {
                    ProgressView()
                    Text("search.catalog.loading")
                        .font(.tapso(.subheadline))
                        .foregroundStyle(TapsoColor.textSecondary)
                }
                .frame(maxWidth: .infinity, minHeight: 80)
            }
            LiveRideEntryCard(action: onLive)
        }
        .padding(.horizontal, TapsoSpace.gutter)
        .padding(.vertical, TapsoSpace.md)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// The destination fixed from search, kept in view while the rider chooses where to board.
struct FixedDestinationLine: View {
    let name: String

    var body: some View {
        Label {
            Text(String(format: RideText.string("live.stops.fixedDestination"), name))
                .font(.tapso(.footnote, .semibold))
                .foregroundStyle(TapsoColor.textPrimary)
                .fixedSize(horizontal: false, vertical: true)
        } icon: {
            Image(systemName: "flag.checkered")
                .foregroundStyle(TapsoColor.tangerine)
        }
        .padding(.horizontal, TapsoSpace.sm)
        .padding(.vertical, TapsoSpace.xs)
        .background(TapsoColor.tangerine.opacity(0.12), in: Capsule())
        .accessibilityElement(children: .combine)
    }
}
