import Foundation

// "Which bus comes first?" across different route variants. A stop count is
// not comparable between routes: on the 2026-10-03 catalog, from 제주대학교병원
// toward 제주지방법원, route 111's stops average about 4 km apart and route
// 212's about 0.6 km, so "2 stops away" on 111 can be farther than "6 stops
// away" on 212. Buses are therefore ranked by the distance they still have to
// travel along their own route, summed stop to stop from the catalog's
// coordinates. That is a distance, never a promised time: traffic and dwell
// are unknown, and the UI says "nearest", not "fastest".

/// Where a variant's nearest approaching bus is, relative to the boarding stop.
public struct TripApproach: Hashable, Sendable {
    /// Stops between the bus and the boarding stop (0: at the stop).
    public let stopsAway: Int
    /// Metres along the route from the bus's stop to the boarding stop, or
    /// `nil` when a stop on the way has no coordinate (never guessed).
    public let metersAway: Int?

    public init(stopsAway: Int, metersAway: Int?) {
        self.stopsAway = stopsAway
        self.metersAway = metersAway
    }
}

extension DestinationSearchIndex {
    /// Metres along `route` from the stop at `from` to the stop at `to`
    /// (positions, `from <= to`), summed segment by segment; `nil` if any stop
    /// in between has no coordinate.
    public func metersAlong(_ route: JejuTransitCatalog.Route, from: Int, to: Int) -> Double? {
        guard from >= 0, to < route.stops.count, from <= to else { return nil }
        var total = 0.0
        var position = from
        while position < to {
            let a = catalog.stops[route.stops[position]]
            let b = catalog.stops[route.stops[position + 1]]
            guard let aLat = a.lat, let aLng = a.lng, let bLat = b.lat, let bLng = b.lng else { return nil }
            total += NearbyStops.distanceMeters(aLat, aLng, bLat, bLng)
            position += 1
        }
        return total
    }

    /// Metres the trip rides along its route, boarding stop to destination; `nil`
    /// when a stop on the way has no coordinate. A sum of straight lines between
    /// stops, so a little under the road's real length; never a time.
    public func rideMeters(of trip: TripOption) -> Int? {
        metersAlong(trip.route, from: trip.boardingPosition, to: trip.destinationPosition).map { Int($0.rounded()) }
    }

    /// Straight-line metres from a point to a boarding place; `nil` when the place has no coordinate.
    public static func straightLineMeters(to place: BoardingPlace, latitude: Double, longitude: Double) -> Double? {
        guard let lat = place.latitude, let lng = place.longitude else { return nil }
        return NearbyStops.distanceMeters(latitude, longitude, lat, lng)
    }

    /// The nearest bus still coming to the trip's boarding stop, from the
    /// provider stop sequences its buses report. A bus past the stop, beyond
    /// `horizonStops`, or on a sequence the variant does not list is ignored.
    /// Nearest means least distance along the route when every candidate has
    /// one, else fewest stops (one rule for the whole set: see `nearestFirst`).
    public func approach(of trip: TripOption, vehicleSequences: [Int?], horizonStops: Int = StopNudge.horizonStops) -> TripApproach? {
        let route = trip.route
        var positionBySequence: [Int: Int] = [:]
        for position in 0...trip.boardingPosition {
            positionBySequence[route.sequence(at: position)] = position
        }
        let candidates: [TripApproach] = vehicleSequences.compactMap { sequence in
            guard let sequence, let position = positionBySequence[sequence] else { return nil }
            let stops = trip.boardingPosition - position
            guard stops >= 0, stops <= horizonStops else { return nil }
            let meters = metersAlong(route, from: position, to: trip.boardingPosition).map { Int($0.rounded()) }
            return TripApproach(stopsAway: stops, metersAway: meters)
        }
        let byMeters = candidates.allSatisfy { $0.metersAway != nil }
        return candidates.min { TripApproach.key($0, byMeters: byMeters) < TripApproach.key($1, byMeters: byMeters) }
    }

    /// Which variants to ask about first when only `budget` reads are allowed:
    /// one variant per route number in turn (the given order within a number),
    /// so every number gets a look before any number gets a second one.
    public static func arrivalCheckOrder(_ trips: [TripOption], budget: Int) -> [TripOption] {
        guard budget > 0 else { return [] }
        var queues: [String: [TripOption]] = [:]
        var numbers: [String] = []
        for trip in trips {
            if queues[trip.route.routeNo] == nil { numbers.append(trip.route.routeNo) }
            queues[trip.route.routeNo, default: []].append(trip)
        }
        var picked: [TripOption] = []
        var round = 0
        while picked.count < budget {
            var added = false
            for number in numbers {
                guard let queue = queues[number], round < queue.count else { continue }
                picked.append(queue[round])
                added = true
                if picked.count == budget { break }
            }
            if !added { break }
            round += 1
        }
        return picked
    }
}

extension TripApproach {
    /// The sort key under one rule for a whole set: metres when every member has
    /// them, otherwise stops for all. Mixing the two pair by pair is not a total
    /// order (1 stop/10 km < 2 stops/? < 3 stops/1 km < 1 stop/10 km).
    static func key(_ approach: TripApproach, byMeters: Bool) -> Int {
        byMeters ? approach.metersAway ?? Int.max : approach.stopsAway
    }

    /// Trips with an approaching bus first, nearest first: by distance along the
    /// route when every approaching bus has one, else by stops for all. The rest,
    /// and ties, keep their given order (ride length).
    public static func nearestFirst(_ trips: [TripOption], approaches: [String: TripApproach]) -> [TripOption] {
        let present = trips.compactMap { approaches[$0.id] }
        let byMeters = present.allSatisfy { $0.metersAway != nil }
        return trips.enumerated().sorted { left, right in
            switch (approaches[left.element.id], approaches[right.element.id]) {
            case let (l?, r?):
                let lk = key(l, byMeters: byMeters), rk = key(r, byMeters: byMeters)
                return lk != rk ? lk < rk : left.offset < right.offset
            case (.some, .none): return true
            case (.none, .some): return false
            case (.none, .none): return left.offset < right.offset
            }
        }.map(\.element)
    }
}

/// How one trip's variant differs from others with the same number and terminus.
public enum TripDistinction: Hashable, Sendable {
    /// It serves a stop none of the others does ("송당로타리 경유").
    case via(String)
    /// It skips a stop every other one serves ("송당로타리 미경유").
    case skips(String)
    /// No single stop tells it apart from all the others: its place among them,
    /// in provider route ID order ("다른 경로 2/3").
    case ordinal(Int, of: Int)
}

extension DestinationSearchIndex {
    /// What tells this trip's variant apart from other trips with the same route
    /// number and terminus but a different stop list ("111 … 방면" twice on one
    /// screen, 2026-10-13). Every label separates it from every sibling: a stop
    /// no sibling serves, else a stop every sibling serves and it skips, else its
    /// ordinal. `nil` when nothing needs telling apart, or when the stop lists
    /// are the same (those are twins, labelled separately).
    public func tripDistinction(_ trip: TripOption, among trips: [TripOption]) -> TripDistinction? {
        let siblings = trips.filter {
            $0.id != trip.id && $0.route.routeNo == trip.route.routeNo && $0.terminus == trip.terminus && $0.route.stops != trip.route.stops
        }
        guard !siblings.isEmpty else { return nil }
        let name = { (index: Int) in DestinationSearchIndex.placeName(self.catalog.stops[index].name) }
        let mine = trip.route.stops.map(name)
        let mineSet = Set(mine)
        let siblingSets = siblings.map { Set($0.route.stops.map(name)) }
        let anySibling = siblingSets.reduce(into: Set<String>()) { $0.formUnion($1) }
        if let own = mine.first(where: { !anySibling.contains($0) }) { return .via(own) }
        // In route order of the first sibling, so the label is stable across builds.
        let everySibling = siblingSets.dropFirst().reduce(siblingSets[0]) { $0.intersection($1) }
        if let skipped = siblings[0].route.stops.map(name).first(where: { everySibling.contains($0) && !mineSet.contains($0) }) {
            return .skips(skipped)
        }
        let group = (siblings + [trip]).map(\.route.routeId).sorted()
        return .ordinal((group.firstIndex(of: trip.route.routeId) ?? 0) + 1, of: group.count)
    }
}
