import Foundation

// One transfer: two buses, changing at a stop both serve.
//
// Product scope (owner decision, 2026-12-02): when no single bus runs from where
// the rider boards to where they get off, TAPSO may propose a ride with one
// change. It is the catalog on the phone, like the direct search: which variants
// stop where, in what order, and how far apart the stops are.
//
// What it is not:
//   - not a timed plan. No timetable, no waiting time, no "arrives at". Whether
//     the second bus is coming is read live at the transfer stop, when the rider
//     gets there, by the same trip list a direct ride uses;
//   - not more than one change;
//   - not a walk between two differently named stops. The change is at one
//     place: the same stop, or the pole of the same name across the road.
//
// Itineraries are compared by the road they ride (metres along each route,
// `metersAlong`), because stops do not compare across routes; when a coordinate
// is missing anywhere in the set, by stops for the whole set (one rule, as in
// `TripRanking`).

/// Two rides joined at one place.
public struct TransferTrip: Hashable, Sendable, Identifiable {
    public var id: String { first.id + ">" + second.id }
    /// Boarding place to the transfer place. Its destination is where the rider gets off to change.
    public let first: TripOption
    /// Transfer place to the destination.
    public let second: TripOption
    /// The transfer place's name, without a direction marker.
    public let transferName: String
    /// Straight-line metres between the stop the first bus sets down at and the stop the
    /// second leaves from: 0 at the same pole, the width of the road for the opposite one.
    /// `nil` when either has no coordinate.
    public let walkMeters: Int?
    /// Metres ridden on both buses; `nil` when a stop on the way has no coordinate.
    public let rideMeters: Int?
    /// Stops ridden on both buses.
    public var stopCount: Int { first.stopCount + second.stopCount }
}

public enum TransferSearchPolicy {
    /// Two poles of one name farther apart than this are not one place to change at
    /// (a terminal's far platforms, or two unrelated stops that share a name).
    public static let maxWalkMeters = 300
    /// How many itineraries a screen is given: one per pair of route numbers, shortest first.
    public static let defaultLimit = 8
}

extension DestinationSearchIndex {
    /// Every place a rider can board at, whatever the destination: each name with a
    /// stop some variant leaves from (it is not that variant's last stop). The transfer
    /// search starts from places the direct search does not list, and `places` leaves
    /// out a stop that is only ever a first stop. Sorted by name. Built on each call:
    /// keep the result, do not call it per keystroke.
    public func originPlaces() -> [BoardingPlace] {
        var departing: [Int: Set<String>] = [:]
        for route in catalog.routes {
            for position in route.stops.indices.dropLast() {
                departing[route.stops[position], default: []].insert(route.routeId)
            }
        }
        var byName: [String: (indexes: [Int], routes: Set<String>)] = [:]
        for (stopIndex, routes) in departing {
            let name = Self.placeName(catalog.stops[stopIndex].name)
            byName[name, default: ([], [])].indexes.append(stopIndex)
            byName[name, default: ([], [])].routes.formUnion(routes)
        }
        return byName.map { name, value in
            let indexes = value.indexes.sorted()
            let located = indexes.lazy.map { self.catalog.stops[$0] }.first { $0.lat != nil && $0.lng != nil }
            return BoardingPlace(name: name, stopIndexes: indexes, routeCount: value.routes.count, latitude: located?.lat, longitude: located?.lng)
        }
        .sorted { $0.name < $1.name }
    }

    /// Rides with one change from `boarding` to `destination`, shortest first: one per pair
    /// of route numbers, at the transfer place that makes that pair's ride shortest.
    ///
    /// A variant that already runs from the boarding place to the destination is never a
    /// first bus (the rider would stay on it), and no bus is changed for itself.
    public func transferTrips(
        from boarding: BoardingPlace,
        to destination: DestinationPlace,
        limit: Int = TransferSearchPolicy.defaultLimit
    ) -> [TransferTrip] {
        let boardSet = Set(boarding.stopIndexes)
        let destSet = Set(destination.stopIndexes)
        guard !boardSet.isEmpty, !destSet.isEmpty, boardSet.isDisjoint(with: destSet) else { return [] }
        let routes = catalog.routes
        let stops = catalog.stops

        // Second buses: for every stop that has the destination later on its variant,
        // the ride from that stop to the next time the variant reaches the destination.
        struct Leg { let route: Int; let board: Int; let alight: Int }
        var secondByPlace: [String: [Leg]] = [:]
        for (routeIndex, route) in routes.enumerated() {
            var nextDestination: Int?
            var legs: [String: Leg] = [:]
            for position in stride(from: route.stops.count - 1, through: 0, by: -1) {
                let stop = route.stops[position]
                if destSet.contains(stop) { nextDestination = position; continue }
                guard let alight = nextDestination else { continue }
                let name = Self.placeName(stops[stop].name)
                // On a loop the place can come twice: keep the shorter ride.
                if let kept = legs[name], kept.alight - kept.board <= alight - position { continue }
                legs[name] = Leg(route: routeIndex, board: position, alight: alight)
            }
            for (name, leg) in legs { secondByPlace[name, default: []].append(leg) }
        }
        guard !secondByPlace.isEmpty else { return [] }

        // Road covered up to each position of a variant, or nil from the first unlocated stop on.
        var roadCache: [Int: [Double?]] = [:]
        func road(_ routeIndex: Int) -> [Double?] {
            if let cached = roadCache[routeIndex] { return cached }
            let route = routes[routeIndex]
            var sums: [Double?] = [0]
            var total: Double? = 0
            for position in 1..<max(1, route.stops.count) {
                let a = stops[route.stops[position - 1]], b = stops[route.stops[position]]
                if let running = total, let aLat = a.lat, let aLng = a.lng, let bLat = b.lat, let bLng = b.lng {
                    total = running + NearbyStops.distanceMeters(aLat, aLng, bLat, bLng)
                } else {
                    total = nil
                }
                sums.append(total)
            }
            roadCache[routeIndex] = sums
            return sums
        }
        func meters(_ leg: Leg) -> Double? {
            let sums = road(leg.route)
            guard let from = sums[leg.board], let to = sums[leg.alight] else { return nil }
            return to - from
        }
        func walk(_ first: Leg, _ second: Leg) -> Double? {
            let a = stops[routes[first.route].stops[first.alight]], b = stops[routes[second.route].stops[second.board]]
            guard let aLat = a.lat, let aLng = a.lng, let bLat = b.lat, let bLng = b.lng else { return nil }
            return NearbyStops.distanceMeters(aLat, aLng, bLat, bLng)
        }

        struct Candidate { let first: Leg; let second: Leg; let place: String; let meters: Double?; let stops: Int; let walk: Double? }
        var candidates: [Candidate] = []
        for (routeIndex, route) in routes.enumerated() {
            // A variant that reaches the destination after the boarding place is a direct ride.
            var boarded: Int?
            var direct = false
            for (position, stop) in route.stops.enumerated() {
                if boardSet.contains(stop) { boarded = position } else if boarded != nil, destSet.contains(stop) { direct = true; break }
            }
            guard boarded != nil, !direct else { continue }
            var lastBoard: Int?
            for (position, stop) in route.stops.enumerated() {
                if boardSet.contains(stop) { lastBoard = position; continue }
                guard let board = lastBoard else { continue }
                let name = Self.placeName(stops[stop].name)
                guard name != boarding.name, name != destination.name, let seconds = secondByPlace[name] else { continue }
                let first = Leg(route: routeIndex, board: board, alight: position)
                for second in seconds where routes[second.route].routeNo != route.routeNo {
                    let between = walk(first, second)
                    if let between, between > Double(TransferSearchPolicy.maxWalkMeters) { continue }
                    let total: Double? = meters(first).flatMap { one in meters(second).map { one + $0 } }
                    candidates.append(Candidate(
                        first: first, second: second, place: name, meters: total,
                        stops: (first.alight - first.board) + (second.alight - second.board), walk: between
                    ))
                }
            }
        }
        guard !candidates.isEmpty else { return [] }

        // One unit for the whole set, then a total order that never depends on the input's.
        let byRoad = candidates.allSatisfy { $0.meters != nil }
        func key(_ candidate: Candidate) -> [String] {
            [routes[candidate.first.route].routeNo, routes[candidate.second.route].routeNo, candidate.place,
             routes[candidate.first.route].routeId, routes[candidate.second.route].routeId]
        }
        func shorter(_ left: Candidate, _ right: Candidate) -> Bool {
            if byRoad, let l = left.meters, let r = right.meters, abs(l - r) >= Double(TripRanking.sameRoadMeters) { return l < r }
            if left.stops != right.stops { return left.stops < right.stops }
            if let l = left.walk, let r = right.walk, l != r { return l < r }
            return key(left).lexicographicallyPrecedes(key(right))
        }
        var bestByPair: [String: Candidate] = [:]
        for candidate in candidates {
            let pair = routes[candidate.first.route].routeNo + ">" + routes[candidate.second.route].routeNo
            if let kept = bestByPair[pair], !shorter(candidate, kept) { continue }
            bestByPair[pair] = candidate
        }
        return bestByPair.values.sorted(by: shorter).prefix(max(0, limit)).map { candidate in
            TransferTrip(
                first: option(candidate.first), second: option(candidate.second), transferName: candidate.place,
                walkMeters: candidate.walk.map { Int($0.rounded()) },
                rideMeters: candidate.meters.map { Int($0.rounded()) }
            )
        }

        func option(_ leg: Leg) -> TripOption {
            let route = routes[leg.route]
            let board = stops[route.stops[leg.board]], alight = stops[route.stops[leg.alight]]
            return TripOption(
                route: route,
                boardingPosition: leg.board, boardingSequence: route.sequence(at: leg.board),
                boardingStopID: board.id, boardingName: board.name,
                destinationPosition: leg.alight, destinationSequence: route.sequence(at: leg.alight),
                destinationStopID: alight.id, destinationName: alight.name,
                terminus: route.end ?? stops[route.stops[route.stops.count - 1]].name
            )
        }
    }
}
