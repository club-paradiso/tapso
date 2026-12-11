import Foundation

// The provider's arrival estimates for a boarding stop (`GET /v1/arrivals`,
// TAGO dataset 15098530), and when the trip list may show one.
//
// Owner decision (2026-12-02): show them. What they are stays on the screen:
//   - an estimate the provider computed, by a method it does not state;
//   - with no vehicle number: it is about "a bus of this route", never the bus
//     a rider confirmed, and never joined to an observed position;
//   - with no computation time: its age is known only from when TAPSO's server
//     read it.
// So an estimate is drawn beside the observed position with its own label, it
// never orders the list, never drives an alert, and stops being shown when the
// read is as old as a stale position.

/// One row of `GET /v1/arrivals`.
public struct TransitAPIArrival: Codable, Hashable, Sendable {
    public let routeId: String
    public let routeNo: String
    public let stopsAway: Int
    public let providerEstimateSeconds: Double
    /// Always `PROVIDER_ESTIMATE`; anything else is not an estimate TAPSO knows how to show.
    public let label: String

    public init(routeId: String, routeNo: String, stopsAway: Int, providerEstimateSeconds: Double, label: String = "PROVIDER_ESTIMATE") {
        self.routeId = routeId
        self.routeNo = routeNo
        self.stopsAway = stopsAway
        self.providerEstimateSeconds = providerEstimateSeconds
        self.label = label
    }
}

public struct TransitAPIArrivalList: Codable, Hashable, Sendable {
    public let items: [TransitAPIArrival]
    public let meta: Meta

    public struct Meta: Codable, Hashable, Sendable {
        /// When TAPSO's server read the estimates (ISO 8601).
        public let receivedAt: String?
    }
}

/// What the trip list shows for one trip.
public struct TripArrivalEstimate: Hashable, Sendable {
    /// Whole minutes, at least 1; `nil` means under a minute ("곧 도착").
    public let minutes: Int?
    /// The provider's own stop count for the same estimate.
    public let stopsAway: Int
}

public enum ArrivalEstimates {
    /// An estimate above this is not shown: the provider answers with very large values
    /// for buses that have not left their terminus, and "약 140분" helps nobody choose.
    public static let maxSeconds: Double = 90 * 60

    /// The estimate to show for each trip, by trip ID.
    ///
    /// A row belongs to a trip when it is for the trip's own variant (`routeId`); a route
    /// number is not enough, because another variant of the number may not go to the
    /// destination. With several buses of the variant on the way, the soonest. Nothing is
    /// shown from a read older than a stale position (`TripPositionFreshness`), from a row
    /// with another label, or from a value that is not a plausible wait.
    public static func byTrip(
        _ trips: [TripOption],
        rows: [TransitAPIArrival],
        receivedAt: Date?,
        now: Date
    ) -> [String: TripArrivalEstimate] {
        guard let receivedAt, !TripPositionFreshness.isStale(readAt: receivedAt, now: now) else { return [:] }
        var soonest: [String: TransitAPIArrival] = [:]
        for row in rows where row.label == "PROVIDER_ESTIMATE" {
            guard row.providerEstimateSeconds.isFinite, row.providerEstimateSeconds >= 0,
                  row.providerEstimateSeconds <= maxSeconds, row.stopsAway >= 0 else { continue }
            if let kept = soonest[row.routeId], kept.providerEstimateSeconds <= row.providerEstimateSeconds { continue }
            soonest[row.routeId] = row
        }
        var result: [String: TripArrivalEstimate] = [:]
        for trip in trips {
            guard let row = soonest[trip.route.routeId] else { continue }
            result[trip.id] = TripArrivalEstimate(minutes: minutes(row.providerEstimateSeconds), stopsAway: row.stopsAway)
        }
        return result
    }

    /// Whole minutes rounded to the nearest, never 0: under a minute is `nil`.
    static func minutes(_ seconds: Double) -> Int? {
        seconds < 60 ? nil : max(1, Int((seconds / 60).rounded()))
    }
}
