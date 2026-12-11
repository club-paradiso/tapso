import Foundation

// "Which of these trips should I take, and why?" for direct trips between one
// boarding place and one destination.
//
// Two separate claims, never merged into a score:
//   shortest  the least road to ride: metres along the route, summed stop to
//             stop from the catalog's coordinates, when every trip on the list
//             has them; otherwise the fewest stops. A property of the trip
//             alone. Stops are the fallback because they do not compare across
//             routes (`TripApproach`): an express's 5 stops can be 20 km.
//   best      the trip whose bus is observed nearest the boarding stop right
//             now. It needs a current position read; without one nothing is
//             best and the order is the shortest ride.
//
// Nothing here is a time. A bus's distance is not an arrival time (traffic and
// dwell are unknown), a timetable fact is the route's origin on paper, and a
// walk is a straight line. Each reason carries its kind so a screen can never
// draw an estimate or a timetable as an observation.

/// What kind of knowledge a reason is.
public enum TripReasonKind: Hashable, Sendable {
    /// A bus position read from the provider, with its age.
    case observed
    /// A timetable fact, at the route's starting stop. Never a running bus.
    case scheduled
    /// The catalog's stop list: does not change during the day.
    case fixed
    /// Computed from a straight line.
    case estimate
}

/// A timetable caution for a route number. Only what NightGuard answers for
/// the whole number; a time at the rider's stop is not derivable.
public enum TripScheduleNote: Hashable, Sendable {
    case beforeFirstDeparture
    case lastScheduledDeparturePassed
}

public enum TripReason: Hashable, Sendable {
    case busApproaching(TripApproach, ageSeconds: Int)
    case ride(stops: Int)
    case walk(minutes: Int, straightLineMeters: Int)
    case schedule(TripScheduleNote)

    public var kind: TripReasonKind {
        switch self {
        case .busApproaching: .observed
        case .ride: .fixed
        case .walk: .estimate
        case .schedule: .scheduled
        }
    }
}

/// What "shortest" was measured in for one list.
public enum TripShortestBasis: Hashable, Sendable {
    /// Metres along the route: every trip on the list had them.
    case distance
    /// Stops: some trip had a stop without a coordinate.
    case stops
}

public struct RankedTrip: Hashable, Sendable, Identifiable {
    public var id: String { trip.id }
    public let trip: TripOption
    /// The least road (or fewest stops) to ride, when some other trip on the list is longer.
    public var isShortest: Bool { shortestBy != nil }
    /// Set on the shortest trips only: what they are shortest in.
    public let shortestBy: TripShortestBasis?
    /// Metres along the route from the boarding stop to the destination, when known.
    public let rideMeters: Int?
    /// First on the list because its bus is observed nearest now.
    public let isBest: Bool
    /// Observed first, then fixed, estimate, scheduled.
    public let reasons: [TripReason]
}

public enum TripRanking {
    /// Trips in the order a rider should read them.
    ///
    /// With a current read (`readAt` set and not stale): trips with an
    /// approaching bus first, nearest first (`TripApproach`'s one rule for the
    /// set), then the rest. Everywhere else, and for every tie: fewest stops,
    /// route number, route ID, so the order never depends on the input's.
    ///
    /// - Parameters:
    ///   - approaches: the nearest approaching bus per trip ID, from one read.
    ///   - readAt: when that read reached the phone; `nil` before the first.
    ///   - walkStraightLineMeters: from the rider to the boarding stop, only
    ///     when the rider gave a location. Stated as a reason, never ranked on:
    ///     every trip here leaves from the same stop.
    ///   - scheduleNotes: by route number.
    ///   - rideMeters: by trip ID, `DestinationSearchIndex.rideMeters(of:)`. When
    ///     every trip has one, "shortest" and the fallback order are by distance.
    public static func rank(
        _ trips: [TripOption],
        approaches: [String: TripApproach],
        readAt: Date?,
        now: Date,
        walkStraightLineMeters: Double? = nil,
        scheduleNotes: [String: TripScheduleNote] = [:],
        rideMeters: [String: Int] = [:]
    ) -> [RankedTrip] {
        let byDistance = !trips.isEmpty && trips.allSatisfy { rideMeters[$0.id] != nil }
        let shortestFirst = trips.sorted { left, right in
            if byDistance, let l = rideMeters[left.id], let r = rideMeters[right.id], abs(l - r) >= sameRoadMeters {
                return l < r
            }
            return shorterRideFirst(left, right)
        }
        let age = TripPositionFreshness.ageSeconds(readAt: readAt, now: now)
        let current = readAt != nil && !TripPositionFreshness.isStale(readAt: readAt, now: now)
        let live = current ? approaches : [:]
        // `nearestFirst` keeps ties and bus-less trips in the given order.
        let ordered = TripApproach.nearestFirst(shortestFirst, approaches: live)
        let fewest = trips.map(\.stopCount).min()
        let least = byDistance ? trips.compactMap { rideMeters[$0.id] }.min() : nil
        func shortest(_ trip: TripOption) -> TripShortestBasis? {
            if let least {
                // Named only when it saves real road: some trip is at least `sameRoadMeters` longer.
                guard trips.contains(where: { rideMeters[$0.id]! - least >= sameRoadMeters }) else { return nil }
                return rideMeters[trip.id]! - least < sameRoadMeters ? .distance : nil
            }
            guard trips.contains(where: { $0.stopCount != fewest }) else { return nil }
            return trip.stopCount == fewest ? .stops : nil
        }
        return ordered.enumerated().map { offset, trip in
            var reasons: [TripReason] = []
            if let approach = live[trip.id], let age { reasons.append(.busApproaching(approach, ageSeconds: age)) }
            reasons.append(.ride(stops: trip.stopCount))
            if let meters = walkStraightLineMeters, meters >= 0 {
                reasons.append(.walk(minutes: NearbyStops.walkMinutes(forStraightLine: meters), straightLineMeters: Int(meters.rounded())))
            }
            if let note = scheduleNotes[trip.route.routeNo] { reasons.append(.schedule(note)) }
            return RankedTrip(
                trip: trip,
                shortestBy: shortest(trip),
                rideMeters: rideMeters[trip.id],
                isBest: offset == 0 && live[trip.id] != nil,
                reasons: reasons
            )
        }
    }

    /// Two rides within this many metres are the same length: the sum of straight
    /// lines between stops is not exact to the metre, and nobody chooses a bus for 100 m.
    public static let sameRoadMeters = 100

    /// Fewest stops, then route number, then route ID and positions: total.
    static func shorterRideFirst(_ left: TripOption, _ right: TripOption) -> Bool {
        if left.stopCount != right.stopCount { return left.stopCount < right.stopCount }
        if left.route.routeNo != right.route.routeNo { return DestinationSearchIndex.routeNumberOrder(left.route.routeNo, right.route.routeNo) }
        return left.id < right.id
    }
}
