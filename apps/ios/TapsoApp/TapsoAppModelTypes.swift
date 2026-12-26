import Foundation
import TapsoTransit

// Value types the app model holds and the views read. Kept apart from `TapsoAppModel`
// so the model file holds behaviour only (`TAPSO_V6_CLARITY.md`, O1).

enum DemoSpeed: String, CaseIterable, Identifiable, Codable {
    case one = "1×"
    case five = "5×"
    case manual = "Step"

    var id: Self { self }

    var interval: Duration? {
        switch self {
        case .one: .seconds(4)
        case .five: .milliseconds(800)
        case .manual: nil
        }
    }
}

/// A step of destination-first setup, pushed onto Home's navigation stack.
enum SetupStep: Hashable {
    case search
    case routes(destinationName: String)
    case boarding(routeID: RouteID, destinationStopID: StopID)
    case mapImport
    case vehicleCheck
    /// Live: the route number, then its official variants.
    case liveRoutes
    /// Live: boarding and destination on one variant's real stop list.
    case liveStops(routeID: String)
    /// Boarding-first on the canonical catalog: "어디서 타요?" for a destination place.
    case catalogBoarding(placeName: String)
    /// The buses from a boarding place to the destination, soonest first.
    case catalogTrips(placeName: String, boardingName: String)
    /// Rides with one change from a boarding place no single bus leaves for the destination.
    case catalogTransfers(placeName: String, boardingName: String)
    /// "자동으로 시작하기": Shortcuts automation recipes (`AUTO_START.md`, M2).
    case autoStart
    /// "집 근처 정류장": register or change the rider's home stop place.
    case homeSetup
    /// Settings and information: favourites, home, permissions, sources, version.
    case settings
}

/// The second half of a journey with one change: where the rider gets off the first bus,
/// and where they are going. Stop names only; nothing about the rider.
struct PendingTransfer: Codable, Equatable {
    let transferName: String
    let destinationName: String
    /// The bus the plan proposed for the second ride. A suggestion: at the transfer stop the
    /// rider sees every bus that goes on from there.
    let secondRouteNumber: String
    let createdAt: Date

    /// A plan older than this is about another day's journey.
    static let lifetime: TimeInterval = 6 * 60 * 60

    func isCurrent(now: Date = Date()) -> Bool { now.timeIntervalSince(createdAt) < Self.lifetime }
}

/// The transfer screen's search, which reads the whole catalog and runs off the main actor.
enum TransferSearch: Equatable {
    case searching
    case found([TransferTrip])
}

/// A destination chosen from the canonical catalog. The live stop list opens with it fixed,
/// once the server's current list confirms the same stop at the same provider sequence.
struct CatalogDestination: Equatable {
    let routeID: String
    let sequence: Int
    let stopID: String
    let placeName: String
}

/// One route number's official timetables, as last read this session.
enum TimetableLoad: Equatable {
    case loading
    case loaded(TransitAPITimetable)
    case failed(TransitAPIFailure)
}

/// The ride being set up: where to get off, which bus, where to board.
///
/// A demo draft looks its route up in the synthetic `DemoCatalog`. A live draft
/// carries the route as TAPSO's API returned it, its TAGO city code, and the
/// provider sequences of both stops (stop ids repeat round a loop; sequences do not).
struct RideDraft: Codable, Hashable {
    let routeID: RouteID
    let boardingStopID: StopID
    let destinationStopID: StopID
    let liveRoute: TransitRoute?
    let cityCode: String?
    let boardingSequence: Int?
    let destinationSequence: Int?
    /// Whether stop coordinates are real (TAGO) rather than synthetic.
    let coordinatesAreSurveyed: Bool?
    /// The place the rider shared from a map app, when the ride was set up from one:
    /// the end-of-ride walk goes there (`MapHandoff.walkingRequest`).
    var finalPlace: SharedPlace?

    init(routeID: RouteID, boardingStopID: StopID, destinationStopID: StopID) {
        self.routeID = routeID
        self.boardingStopID = boardingStopID
        self.destinationStopID = destinationStopID
        liveRoute = nil
        cityCode = nil
        boardingSequence = nil
        destinationSequence = nil
        coordinatesAreSurveyed = false
    }

    init(_ journey: SavedJourney) {
        self.init(routeID: journey.routeID, boardingStopID: journey.boardingStopID, destinationStopID: journey.destinationStopID)
    }

    init(live route: TransitRoute, cityCode: String, boarding: RouteStop, destination: RouteStop, coordinatesAreSurveyed: Bool) {
        routeID = route.id
        boardingStopID = boarding.stop.id
        destinationStopID = destination.stop.id
        liveRoute = route
        self.cityCode = cityCode
        boardingSequence = boarding.sequence
        destinationSequence = destination.sequence
        self.coordinatesAreSurveyed = coordinatesAreSurveyed
    }

    /// Live data from TAPSO's API, as opposed to the synthetic demo.
    var isLive: Bool { cityCode != nil }

    var route: TransitRoute? { liveRoute ?? DemoCatalog.route(id: routeID) }

    var boardingRouteStop: RouteStop? {
        if let boardingSequence, let stop = route?.routeStop(sequence: boardingSequence) { return stop }
        return route?.routeStop(id: boardingStopID)
    }

    var destinationRouteStop: RouteStop? {
        if let destinationSequence, let stop = route?.routeStop(sequence: destinationSequence) { return stop }
        return route?.routeStop(id: destinationStopID)
    }

    var boarding: Stop? { boardingRouteStop?.stop }
    var destination: Stop? { destinationRouteStop?.stop }

    var plan: RidePlan {
        RidePlan(
            routeID: routeID,
            direction: route?.direction ?? .unknown,
            boardingStopID: boardingStopID,
            destinationStopID: destinationStopID
        )
    }

    /// Stops from boarding to destination.
    var totalStops: Int {
        guard
            let from = boardingRouteStop?.sequence,
            let to = destinationRouteStop?.sequence
        else { return 1 }
        return max(1, to - from)
    }
}

/// What the server last said about a live ride.
struct LiveRideState: Codable, Hashable {
    let sessionID: String
    let vehicleID: String
    /// The server's reading, translated by `LiveSessionInterpreter`.
    var signal: RideSignal
    var currentStopSequence: Int?
    /// Where the bus was last observed between two stops. Optional so rides saved before it decode.
    var betweenStops: RideBetweenStops?
    /// Set when the server ended or lost the session; the ride stops polling.
    var endedByServer: Bool
    /// The server's hybrid rollout switch as read when this ride started, so a relaunch keeps the
    /// same authority for the whole ride. Absent on rides saved before the switch existed.
    var hybridTracking: Bool?
    var expiresAt: Date?
}

/// A ride in progress. Persisted so a relaunch resumes it instead of losing it.
struct ActiveRide: Codable, Hashable {
    var session: RideSession
    let draft: RideDraft
    let plate: String
    let scenario: DemoRideScenario
    var beatIndex: Int
    /// The demo's own clock. Observations are stamped with it.
    var clock: Date
    var isOffline: Bool
    /// Freshness re-read after silence, until the next observation.
    var freshnessOverride: DataFreshness?
    /// Wall-clock time the last observation reached the app. The Live Activity's
    /// stale date and relaunch ageing use it; the demo clock runs faster than real time.
    var lastObservedAt: Date?
    /// Milestones already signalled this ride, so each alerts and buzzes at most once,
    /// across relaunches and through delayed/lost/offline interruptions.
    var alertedMilestones: Set<RideMilestone>?
    /// Present for a live ride; `nil` for the demo.
    var live: LiveRideState?

    var hybridPosition: HybridRidePosition?

    /// The journey language the server session was created in. Changing TAPSO's language
    /// mid-ride relaunches the app; a recreated Live Activity keeps this language so it
    /// matches the server's alerts. Absent on rides saved before it existed.
    var language: JourneyLanguage?

    var isLive: Bool { live != nil }

    /// When the ride's data last reached the app, in real time.
    var lastUpdateAt: Date { lastObservedAt ?? session.startedAt }

    var beats: [DemoRideBeat] {
        guard live == nil, let route = draft.route else { return [] }
        return DemoRideScript.beats(
            route: route,
            boarding: draft.boardingStopID,
            destination: draft.destinationStopID,
            scenario: scenario
        )
    }

    var hasMoreBeats: Bool { beatIndex + 1 < beats.count }

    var signal: RideSignal {
        guard let live else {
            return RideSignal(session: session, freshness: freshnessOverride, isOffline: isOffline)
        }
        // A finished or cancelled ride reads as ended on every surface, whatever the server said last.
        if session.state == .completed || session.state == .cancelled {
            return RideSignal(phase: session.state, remainingStops: 0, freshness: .fresh)
        }
        if !live.endedByServer, let hybridPosition { return hybridPosition.signal(at: Date()) }
        // Silence since the server last answered can only make the data older, never fresher.
        let server = live.signal
        return RideSignal(
            phase: live.endedByServer ? .vehicleRecovery : server.phase,
            remainingStops: live.endedByServer ? -1 : server.remainingStops,
            freshness: Self.older(server.freshness, freshnessOverride),
            destinationPassed: server.destinationPassed,
            isOffline: isOffline || server.isOffline
        )
    }

    private static func older(_ server: DataFreshness, _ local: DataFreshness?) -> DataFreshness {
        func rank(_ value: DataFreshness) -> Int {
            switch value {
            case .fresh: 0
            case .aging: 1
            case .stale: 2
            case .unknown: 3
            }
        }
        guard let local else { return server }
        return rank(local) > rank(server) ? local : server
    }

    /// A bus confirmed before it reached the boarding stop reads as coming, not riding,
    /// and never raises a get-off alert (`RideGuidancePolicy.guidance(for:rideLength:)`).
    var guidance: RideGuidance { RideGuidancePolicy.guidance(for: signal, rideLength: draft.totalStops) }
}

/// How the last ride ended, for the end screen.
struct RideOutcome: Hashable {
    let moment: RideMoment
    let routeNumber: String
    let destination: Stop
    /// The shared place the walk after the bus goes to, if the ride started from one.
    var place: SharedPlace? = nil
    /// Live rides only: TAGO's city code and the variant ridden, for reading the way back.
    var cityCode: String? = nil
    var routeID: RouteID? = nil
}

/// The way back after a live ride: each official variant of the route number with
/// today's last bus (`LastBus`), as TAPSO's API publishes it.
enum ReturnService: Equatable {
    case idle
    case loading
    case loaded([ReturnServiceRow])
    case failed(TransitAPIFailure)

    var isFailed: Bool {
        switch self {
        case .failed: true
        default: false
        }
    }
}

struct ReturnServiceRow: Equatable, Identifiable {
    let route: TransitAPIRoute
    let advice: LastBusAdvice
    /// The variant the rider just rode.
    let ridden: Bool

    var id: String { route.routeId }
}

/// Live setup: the route number search.
enum LiveRouteSearch: Equatable {
    case idle
    case loading(String)
    case results(String, [TransitAPIRoute])
    case failed(String, TransitAPIFailure)
}

/// Live setup: one variant's stop list, as the API returned it.
enum LiveStops: Equatable {
    case idle
    case loading(TransitAPIRoute)
    case loaded(LiveRouteStops)
    case failed(TransitAPIRoute, TransitAPIFailure)
}

/// "내 근처" on the boarding screen.
enum SetupNearby<Candidate: Equatable>: Equatable {
    case idle
    case locating
    /// No permission or no fix: the screen says to search by name.
    case unavailable
    /// Only Approximate Location is allowed: nearby poles cannot be told apart.
    case approximateOnly
    /// Permission denied/restricted: manual entry is still usable, no repeated prompt.
    case manualOnly
    case found([Candidate])
}

typealias NearbyBoarding = SetupNearby<BoardingPlace>

struct NearbyRouteStop: Equatable {
    let stop: RouteStop
    let meters: Int
}

/// The same stop-order rules drive both the manual and nearby lists.
enum SetupStopSelection {
    static func eligible(_ all: [RouteStop], boarding: RouteStop?, fixedDestination: RouteStop?) -> [RouteStop] {
        if let boarding { return all.filter { $0.sequence > boarding.sequence } }
        if let fixedDestination { return all.filter { $0.sequence < fixedDestination.sequence } }
        return Array(all.dropLast())
    }

    static func nearby(_ stops: [RouteStop], coordinate: Coordinate, surveyed: Bool) -> [NearbyRouteStop] {
        guard surveyed, NearbyStops.isInJeju(latitude: coordinate.latitude, longitude: coordinate.longitude) else { return [] }
        let ranked = stops.compactMap { stop -> NearbyRouteStop? in
            let point = stop.stop.coordinate
            guard NearbyStops.isInJeju(latitude: point.latitude, longitude: point.longitude) else { return nil }
            let meters = NearbyStops.distanceMeters(coordinate.latitude, coordinate.longitude, point.latitude, point.longitude)
            guard meters <= NearbyStops.defaultRadiusMeters else { return nil }
            return NearbyRouteStop(stop: stop, meters: Int(meters.rounded()))
        }.sorted { left, right in
            left.meters == right.meters ? left.stop.sequence < right.stop.sequence : left.meters < right.meters
        }
        return Array(ranked.prefix(5))
    }
}

/// Where a trip's nearest bus is, from `/v1/vehicles`.
enum TripArrival: Equatable {
    case loading
    /// The nearest bus coming to the boarding stop: stops and distance along its route.
    case approaching(TripApproach)
    /// No bus of this variant within `StopNudge.horizonStops` before the stop.
    case noneNearby
    case unavailable
    /// Not asked: beyond the per-screen read budget (`TapsoAppModel.tripArrivalBudget(for:)`).
    case notChecked

    var approach: TripApproach? {
        if case let .approaching(approach) = self { return approach }
        return nil
    }

    var stops: Int? { approach?.stopsAway }
}

struct LiveRouteStops: Equatable {
    let apiRoute: TransitAPIRoute
    let route: TransitRoute
    let coordinatesAreSurveyed: Bool
    /// `linear`, `loop` or `repeating` (`classifyTopology` on the server).
    let topology: String
}

/// Screenshot import: what the screen shows. A result is never a started ride.
enum ScreenshotImportState: Equatable {
    case idle
    /// Reading the picture and looking up the routes of the bus numbers in it.
    case reading
    /// One route and direction strongly supported: the rider confirms.
    case confirm(RouteImportProposal)
    /// Several candidates, or one that is not certain enough to confirm outright.
    case choose([RouteImportProposal])
    case failed(RouteImportFailure)
}

extension ISO8601DateFormatter {
    /// The evidence timestamp format (fractional seconds), shared by the model's trace lines.
    static var tapsoEvidence: ISO8601DateFormatter {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter
    }
}

/// Deleting the original screenshot from Photos, which only the rider can ask for.
enum OriginalDeletionState: Equatable {
    /// No original to delete: not picked from Photos (a shared screenshot has no identifier), or already deleted.
    case unavailable
    case available
    case deleting
    case deleted
    case failed(OriginalDeletionFailure)
}

enum OriginalDeletionFailure: Equatable {
    /// Photo access was refused.
    case denied
    /// Photos did not show the photo to TAPSO, or the change failed.
    case other
}

/// What the catalog answered for the setup screens, until the catalog is replaced.
/// Pure lookups: the answers depend on the catalog and the names alone.
struct CatalogAnswerCache {
    var boarding: [String: [BoardingPlace]] = [:]
    var trips: [String: [TripOption]] = [:]
    var distinctions: [String: [String: TripDistinction]] = [:]
    var rideMeters: [String: [String: Int]] = [:]

    static func key(_ trips: [TripOption]) -> String {
        trips.map(\.id).joined(separator: "\u{1F}")
    }
}
