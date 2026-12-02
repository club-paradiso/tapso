import Foundation

// "Which of these trips should I take, and why?" for direct trips between one
// boarding place and one destination.
//
// Two separate claims, never merged into a score:
//   shortest  the fewest stops to ride. A property of the trip alone.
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

public struct RankedTrip: Hashable, Sendable, Identifiable {
    public var id: String { trip.id }
    public let trip: TripOption
    /// Fewest stops to ride, when some other trip on the list is longer.
    public let isShortest: Bool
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
    public static func rank(
        _ trips: [TripOption],
        approaches: [String: TripApproach],
        readAt: Date?,
        now: Date,
        walkStraightLineMeters: Double? = nil,
        scheduleNotes: [String: TripScheduleNote] = [:]
    ) -> [RankedTrip] {
        let shortestFirst = trips.sorted(by: shorterRideFirst)
        let age = TripPositionFreshness.ageSeconds(readAt: readAt, now: now)
        let current = readAt != nil && !TripPositionFreshness.isStale(readAt: readAt, now: now)
        let live = current ? approaches : [:]
        // `nearestFirst` keeps ties and bus-less trips in the given order.
        let ordered = TripApproach.nearestFirst(shortestFirst, approaches: live)
        let fewest = trips.map(\.stopCount).min()
        let someLonger = trips.contains { $0.stopCount != fewest }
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
                isShortest: someLonger && trip.stopCount == fewest,
                isBest: offset == 0 && live[trip.id] != nil,
                reasons: reasons
            )
        }
    }

    /// Fewest stops, then route number, then route ID and positions: total.
    static func shorterRideFirst(_ left: TripOption, _ right: TripOption) -> Bool {
        if left.stopCount != right.stopCount { return left.stopCount < right.stopCount }
        if left.route.routeNo != right.route.routeNo { return DestinationSearchIndex.routeNumberOrder(left.route.routeNo, right.route.routeNo) }
        return left.id < right.id
    }
}
