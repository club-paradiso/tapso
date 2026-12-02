import ActivityKit
import Foundation
import TapsoTransit

public struct TapsoActivityAttributes: ActivityAttributes, Sendable {
    public struct ContentState: Codable, Hashable, Sendable {
        public let phase: JourneyState
        public let currentStopName: String
        public let nextStopName: String?
        public let remainingStops: Int
        public let freshness: DataFreshness
        public let updatedAt: Date
        /// The bus was last seen beyond the destination. Optional so older payloads still decode.
        public let destinationPassed: Bool?
        /// The phone has no connection. Optional so older payloads still decode.
        public let isOffline: Bool?
        public let isEstimated: Bool?
        public let trackingValidUntil: Date?
        /// 0…0.9 of the way to the next stop (`RideBetweenStops`), for the marker only.
        /// Optional so older payloads and server pushes without it still decode.
        public let towardNextStop: Double?

        public init(
            phase: JourneyState,
            currentStopName: String,
            nextStopName: String?,
            remainingStops: Int,
            freshness: DataFreshness,
            updatedAt: Date,
            destinationPassed: Bool = false,
            isOffline: Bool = false,
            isEstimated: Bool = false,
            trackingValidUntil: Date? = nil,
            towardNextStop: Double? = nil
        ) {
            self.phase = phase
            self.currentStopName = currentStopName
            self.nextStopName = nextStopName
            self.remainingStops = remainingStops
            self.freshness = freshness
            self.updatedAt = updatedAt
            self.destinationPassed = destinationPassed
            self.isOffline = isOffline
            self.isEstimated = isEstimated
            self.trackingValidUntil = trackingValidUntil
            self.towardNextStop = towardNextStop
        }

        /// The same facts every other surface reads.
        public var signal: RideSignal {
            RideSignal(
                phase: phase,
                remainingStops: remainingStops,
                freshness: freshness,
                destinationPassed: destinationPassed ?? false,
                isOffline: isOffline ?? false,
                isEstimated: isEstimated ?? false
            )
        }

        /// Guidance for a ride of `rideLength` stops (`TapsoActivityAttributes.totalStops`).
        /// There is deliberately no variant without the ride length: without it a bus still
        /// on its way to the boarding stop would read as a ride under way.
        public func guidance(rideLength: Int) -> RideGuidance {
            RideGuidancePolicy.guidance(for: signal, rideLength: rideLength)
        }
    }

    public let routeNumber: String
    public let routeID: String
    public let boardingStopName: String
    public let destinationName: String
    public let totalStops: Int
    /// The masked plate of the rider-confirmed bus, e.g. `••0001`.
    public let vehiclePlate: String?
    /// The journey language (`JourneyLanguage.rawValue`), fixed at ride start so the Lock
    /// Screen and Dynamic Island speak the app's language. Optional so older activities decode.
    public let language: String?

    public init(
        routeNumber: String,
        routeID: String,
        boardingStopName: String,
        destinationName: String,
        totalStops: Int,
        vehiclePlate: String? = nil,
        language: JourneyLanguage? = nil
    ) {
        self.routeNumber = routeNumber
        self.routeID = routeID
        self.boardingStopName = boardingStopName
        self.destinationName = destinationName
        self.totalStops = totalStops
        self.vehiclePlate = vehiclePlate
        self.language = language?.rawValue
    }

    /// The locale the activity's strings render in; the extension's own when unset.
    public var journeyLocale: Locale? {
        language.flatMap(JourneyLanguage.init(rawValue:))?.locale
    }
}
