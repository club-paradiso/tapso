import Foundation
import MapKit
import Observation
import TapsoTransit
import UIKit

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

@Observable
@MainActor
final class TapsoAppModel {
    var path: [SetupStep] = []
    var scenario: DemoRideScenario = .smooth
    var speed: DemoSpeed = .one
    var isDemoPanelPresented = false
    /// The beta feedback sheet (`FeedbackView`), from Home or the ride menu in Debug and Beta builds.
    var isFeedbackPresented = false

    private(set) var library: JourneyLibrary
    private(set) var draft: RideDraft?
    private(set) var vehicleCheck = VehicleCheck.evaluate(proposals: [], hasSearched: false)
    private(set) var activeRide: ActiveRide?
    private(set) var outcome: RideOutcome?
    private(set) var resumedAfterRelaunch = false
    private(set) var liveActivityUnavailable = false
    private(set) var mapHandoffFailed: MapApp?
    /// Live setup: the route number search.
    private(set) var liveRouteSearch: LiveRouteSearch = .idle
    /// Live setup: one variant's real stop list.
    private(set) var liveStops: LiveStops = .idle
    /// The last live request that did not answer, shown as a calm notice. `nil` once one succeeds.
    private(set) var liveFailure: TransitAPIFailure?
    /// A saved live journey no longer matched the route's current stop list.
    private(set) var liveSavedJourneyChanged = false
    /// A place the rider brought from a map app: pasted, or left by the share extension.
    /// Read on the device only; it reaches a ride only through a setup that started from it.
    private(set) var sharedPlace: SharedPlace?
    /// The last paste held nothing TAPSO could read as a place.
    private(set) var sharedPlaceUnreadable = false
    private(set) var appleMapsFailed = false
    /// Screenshot route import (`docs/product/SCREENSHOT_IMPORT_V1.md`): what the last picked screenshot came to.
    private(set) var screenshotImport: ScreenshotImportState = .idle
    /// A stop the screenshot showed as the place to get off, while the rider chooses where to board.
    private(set) var screenshotDestination: RouteStop?
    /// Whether the original of the picked screenshot can be deleted from Photos, and how that went.
    private(set) var originalDeletion: OriginalDeletionState = .unavailable
    /// The picked photo's Photos identifier. Only the rider's own "delete" uses it.
    @ObservationIgnored private var screenshotAssetID: String?
    /// The route that stop belongs to: the suggestion is offered on no other route.
    private(set) var screenshotDestinationRoute: RouteID?
    /// After a live ride: today's last buses of the route number, for the way back.
    private(set) var returnService: ReturnService = .idle
    /// The server accepted this ride's Live Activity push token: the Lock Screen can update while TAPSO is closed.
    private(set) var liveActivityPushRegistered = false
    /// "앱을 닫아도 계속 갱신" (`RideKeepAlive`): the rider's choice, and whether iOS refused it.
    private(set) var keepAliveEnabled = false
    private(set) var keepAliveDenied = false
    @ObservationIgnored private let rideKeepAlive = RideKeepAlive()
    /// The canonical Jeju catalog on this phone, searched locally.
    private(set) var catalogIndex: DestinationSearchIndex?
    private(set) var catalogStatus: CatalogStatus = .idle
    /// A destination chosen from the catalog, while its route's stop list is set up.
    private(set) var catalogDestination: CatalogDestination?
    /// The boarding stop of a boarding-first trip; consumed once the live stop list confirms it.
    private(set) var catalogBoarding: CatalogDestination?
    /// "내 근처" on the boarding screen.
    private(set) var nearbyBoarding: NearbyBoarding = .idle
    /// The provider's arrival estimates for the trip list's boarding stops, with when the
    /// server read them. Shown beside observed positions, never instead (`ArrivalEstimates`).
    private(set) var tripEstimateRows: [TransitAPIArrival] = []
    private(set) var tripEstimatesReceivedAt: Date?
    /// Rides with one change for the transfer screen now open.
    private(set) var transferSearch: TransferSearch = .searching
    /// The second ride still to come after the one under way.
    private(set) var pendingTransfer: PendingTransfer?
    /// Every place a bus leaves from, for the catalog version it was built from.
    @ObservationIgnored private var originPlacesCache: (version: String, places: [BoardingPlace])?
    /// Straight-line metres from the last "내 근처" fix to each listed boarding place, by
    /// name. In memory only, for this screen and the trip list after it; the fix itself is
    /// not kept. Cleared with `nearbyBoarding`.
    private(set) var nearbyWalkMeters: [String: Int] = [:]
    /// Trip id → where its nearest bus is.
    private(set) var tripArrivals: [String: TripArrival] = [:]
    /// When the last trips-screen read finished (phone clock). Positions are only as
    /// current as this, plus the server's 20 s cache; the screen shows the age.
    private(set) var tripArrivalsReadAt: Date?
    /// The trip IDs of the trips-screen read in flight (a refresh of the same screen never
    /// overlaps it), and a counter that tells a superseded read from the current one.
    private var tripArrivalsInFlight: Set<String>?
    private var tripArrivalsGeneration = 0
    /// Official timetables per route number (`GET /v1/timetables`), never live.
    private(set) var timetables: [String: TimetableLoad] = [:]
    /// Tonight's timetable reading per route number (`GET /v1/night-guard`), with when it was read.
    /// Absent when it failed: the timetable card then shows only the dated tables.
    private(set) var nightGuards: [String: (view: TransitAPINightGuard, readAt: Date)] = [:]
    /// The way back pinned to the Lock Screen as a countdown, if one is running.
    private(set) var pinnedReturn: PinnedReturn?
    /// The countdown could not start: Live Activities are off for TAPSO.
    private(set) var returnReminderUnavailable = false

    /// The rider's home stop place (`HomeReturn`): on the phone only.
    private(set) var home: SavedHome?
    /// The last-bus warning scheduled on this phone, if any.
    private(set) var homeWarning: HomeWarning?
    /// The rider asked for a warning and notifications are not allowed.
    private(set) var homeWarningDenied = false
    /// Route numbers whose timetable read has finished (answered or failed) this session.
    private var homeLastBusAttempted: Set<String> = []
    @ObservationIgnored private let homeWarnings: any HomeWarningScheduling
    /// The vehicle check's polling has ended on a failure; only the rider's retry reads again.
    private(set) var liveCheckStopped = false
    /// The saved journey whose stop list is being read for "다시 타기", so its row can say so.
    private(set) var openingRideAgainID: String?
    @ObservationIgnored private let store: JourneyStore
    @ObservationIgnored private let liveActivity: LiveActivityClient?
    @ObservationIgnored private let returnReminders: ReturnReminderClient?
    @ObservationIgnored private let api: TapsoAPIClient
    @ObservationIgnored private let routeCatalog: LiveRouteImportCatalog
    @ObservationIgnored private let catalogFile: TransitCatalogFile
    @ObservationIgnored private var catalogETag: String?
    @ObservationIgnored private var catalogRefreshInFlight = false
    @ObservationIgnored private let screenshotImporter: ScreenshotRouteImporter
    @ObservationIgnored private let originalEraser: any ScreenshotOriginalEraser
    @ObservationIgnored private var screenshotTask: Task<Void, Never>?
    @ObservationIgnored private var searchTask: Task<Void, Never>?
    /// The demo ride's scripted playback. Never the live ride's tracking.
    @ObservationIgnored private var demoPlaybackTask: Task<Void, Never>?
    /// The live ride's one polling loop (`RideReadScheduler`). Owned by nothing else.
    @ObservationIgnored private var livePollingTask: Task<Void, Never>?
    /// Identifies the running loop, so a loop that ended can be told from one that was replaced.
    @ObservationIgnored private var livePollingLoopID = 0
    @ObservationIgnored private var livePollingRunning = false
    @ObservationIgnored private var readScheduler = RideReadScheduler()
    @ObservationIgnored private let pollWaker = RidePollWaker()
    @ObservationIgnored private let networkMonitor = RideNetworkMonitor()
    /// Riders waiting on a refresh they asked for; answered when the next read to begin ends.
    @ObservationIgnored private var refreshWaiters: [UUID: (generation: Int, completion: CheckedContinuation<Void, Never>)] = [:]
    /// The evidence on screen, so an older answer never replaces it (`RideEvidenceOrder`).
    @ObservationIgnored private var appliedEvidence: RideEvidenceOrder.Stamp?
    @ObservationIgnored private var consecutiveReadFailures = 0
    /// Reads in a row that failed with no connection (`RideConnectionPolicy.showsOffline`).
    @ObservationIgnored private var consecutiveOfflineFailures = 0
    /// When the vehicle check last got an answer (`RideConnectionPolicy.keepsVehicleList`).
    @ObservationIgnored private var vehicleCheckReadAt: Date?
    /// Registers the live ride's Live Activity push tokens with the server.
    @ObservationIgnored private var pushTokenTask: Task<Void, Never>?
    @ObservationIgnored private var rejectedVehicles: Set<VehicleIdentifier> = []
    @ObservationIgnored private var lastMoment: RideMoment?
    /// The live session being set up, before a bus is confirmed.
    @ObservationIgnored private var confirmingSetupID: String?
    @ObservationIgnored private var liveSetupSession: JourneySessionSnapshot?
    /// The live setup's route number has never been seen with a bus (`LiveSessionInterpreter.liveNeverObserved`).
    private(set) var liveRouteNeverObserved = false
    /// The language `liveSetupSession` was created in; the ride keeps it (`ActiveRide.language`).
    @ObservationIgnored private var liveSetupLanguage: JourneyLanguage = .current
    /// The development opt-in; no debug surfaces in release builds.
    private let hybridLaunchArgument = ProcessInfo.processInfo.arguments.contains("-tapsoHybridTracking")
    /// Whether this ride fuses device evidence: the launch argument, or the server's rollout switch
    /// read when the ride started (`/health` → `hybridTracking.enabled`, off by default). Fixed for
    /// the ride's lifetime, relaunches included, so authority never flips mid-ride.
    private(set) var hybridTrackingEnabled = ProcessInfo.processInfo.arguments.contains("-tapsoHybridTracking")
    private(set) var isRecheckingPosition = false
    private(set) var hybridDiagnosticLines: [String] = []
    #if DEBUG || TAPSO_FIELD_TOOLS
    /// The live ride's field trace (`RideTrace`): recorded automatically, exported from the ride screen.
    private(set) var rideTrace = RideTrace()
    #endif
    @ObservationIgnored private let locationSampler: RideLocationSampler
    /// Tests only: stands in for `RideKeepAlive.isRunning`, which a test host cannot start.
    @ObservationIgnored private let readsInBackgroundOverride: (@MainActor () -> Bool)?
    /// Whether the loop may read while the ride is off screen: only while `RideKeepAlive` keeps TAPSO running.
    private var readsInBackground: Bool { readsInBackgroundOverride?() ?? rideKeepAlive.isRunning }
    @ObservationIgnored private var hybridEngine: HybridPositionEngine?
    @ObservationIgnored private var hybridSessionID: String?
    @ObservationIgnored private var readInFlight = false
    @ObservationIgnored private var rideInForeground = true
    @ObservationIgnored private var retainedDeviceSample: DevicePositionSample?
    @ObservationIgnored private var hybridPermissionRequested = false
    /// Location permission as last seen by a ride sample. Reduced accuracy is shown honestly on
    /// the ride screen: the ride continues on official progress alone.
    private(set) var ridePrecision: LocationPermission = .notDetermined
    /// The official reservation page could not be opened.
    private(set) var accessibilityHandoffFailed = false

    /// Seconds between session reads while the rider waits at the stop. Each read costs one
    /// bus-feed request on the server. During the ride the cadence comes from
    /// `LivePollingPolicy`: 15 s far out, 10 s near the destination or while rechecking (bounded).
    static let liveCheckInterval: Duration = .seconds(10)
    static let liveRideInterval: Duration = LivePollingPolicy.farInterval
    /// When the ride entered rechecking without a break; `nil` while it is trusted.
    @ObservationIgnored private var recoveryStartedAt: Date?

    init(
        store: JourneyStore = JourneyStore(),
        liveActivity: LiveActivityClient? = LiveActivityClient(),
        returnReminders: ReturnReminderClient? = ReturnReminderClient(),
        api: TapsoAPIClient = TapsoAPIClient(),
        routeCatalog: LiveRouteImportCatalog? = nil,
        screenshotImporter: ScreenshotRouteImporter? = nil,
        originalEraser: (any ScreenshotOriginalEraser)? = nil,
        catalogFile: TransitCatalogFile? = nil,
        locationSampler: RideLocationSampler? = nil,
        readsInBackground: (@MainActor () -> Bool)? = nil,
        homeWarnings: (any HomeWarningScheduling)? = nil
    ) {
        self.store = store
        self.homeWarnings = homeWarnings ?? SystemHomeWarningScheduler()
        self.home = store.loadHome()
        // A warning whose moment has passed has nothing left to say.
        self.homeWarning = store.loadHomeWarning().flatMap { $0.fireAt > Date() ? $0 : nil }
        self.locationSampler = locationSampler ?? RideLocationSampler()
        self.readsInBackgroundOverride = readsInBackground
        self.catalogFile = catalogFile ?? .standard
        self.liveActivity = liveActivity
        self.returnReminders = returnReminders
        self.api = api
        let catalog = routeCatalog ?? LiveRouteImportCatalog(api: api)
        self.routeCatalog = catalog
        // `nil` rather than a default argument: Xcode 16.4's SILGen crashes on an existential default here.
        self.originalEraser = originalEraser ?? PhotoLibraryScreenshotEraser()
        self.screenshotImporter = screenshotImporter ?? ScreenshotRouteImporter(
            interpreter: LocalVisionRouteInterpreter(recognizer: VisionScreenshotTextRecognizer()),
            source: catalog
        )
        library = store.loadLibrary()
        pendingTransfer = store.loadPendingTransfer().flatMap { $0.isCurrent() ? $0 : nil }
        keepAliveEnabled = rideKeepAlive.isEnabled
        let restored = store.loadActiveRide()
        let now = Date()
        let expiry = restored.flatMap { ride in
            ride.live.map { $0.expiresAt ?? ride.session.startedAt.addingTimeInterval(4 * 3_600) }
        }
        if var saved = restored, expiry.map({ $0 > now }) ?? true, now.timeIntervalSince(saved.lastUpdateAt) < 8 * 3_600 {
            hybridTrackingEnabled = hybridLaunchArgument || (saved.live?.hybridTracking ?? false)
            // Re-age restored data against the wall clock: a ride saved at the next stop and
            // reopened later is shown as delayed (or checking), never as a fresh milestone.
            let age = RideConnectionPolicy.freshness.classify(observedAt: saved.lastObservedAt, relativeTo: Date())
            if age != .fresh {
                saved.freshnessOverride = age
            }
            if saved.hybridPosition != nil {
                // A recent evaluation is not a recent official observation. Device continuity
                // is memory-only and must be re-established after process termination.
                saved.freshnessOverride = .unknown
            }
            saved.hybridPosition = nil
            activeRide = saved
            resumedAfterRelaunch = true
            lastMoment = saved.guidance.moment
        } else {
            store.saveActiveRide(nil)
            if let id = restored?.live?.sessionID {
                Task { try? await api.endSession(id: id) }
            }
        }
    }

    // MARK: Derived ride state

    var hasActiveRide: Bool { activeRide != nil }
    var guidance: RideGuidance? { activeRide?.guidance }
    var remainingStops: Int { max(0, activeRide?.signal.remainingStops ?? 0) }
    var totalStops: Int { activeRide?.draft.totalStops ?? 1 }
    /// The live ride's observed share toward the next stop; surfaces decide whether to draw it.
    var towardNextStop: Double? { activeRide?.live?.betweenStops?.share }
    var routeNumber: String { activeRide?.draft.route?.number ?? draft?.route?.number ?? "" }
    var destinationName: String { (activeRide?.draft ?? draft)?.destination?.name ?? "" }
    var vehiclePlate: String? { activeRide?.plate }
    var canAdvanceDemo: Bool { activeRide?.hasMoreBeats ?? false }

    var currentStopName: String {
        if let ride = activeRide, ride.isLive {
            let sequence = Self.liveStopSequence(of: ride)
            return sequence.flatMap { ride.draft.route?.routeStop(sequence: $0)?.stop.name } ?? ride.draft.boarding?.name ?? ""
        }
        return activeRide?.session.latestProgress?.currentStop.stop.name ?? activeRide?.draft.boarding?.name ?? ""
    }

    /// The stop a live ride's surfaces may name. With a hybrid result only what the engine accepted
    /// (`usableStopSequence`), else the boarding pole: `live.currentStopSequence` is the latest read,
    /// written before the engine judges it, so it may be the very read the engine refused.
    private static func liveStopSequence(of ride: ActiveRide) -> Int? {
        if let hybrid = ride.hybridPosition { return hybrid.usableStopSequence ?? ride.draft.boardingRouteStop?.sequence }
        return ride.live?.currentStopSequence
    }

    var isLiveRide: Bool { activeRide?.isLive ?? false }
    /// The server ended or lost the live session; the rider can only finish the ride.
    var liveRideEndedByServer: Bool { activeRide?.live?.endedByServer ?? false }

    /// Stops still ahead, next first, ending at the destination.
    var upcomingStopNames: [String] {
        guard
            let ride = activeRide,
            let route = ride.draft.route,
            let destination = ride.draft.destinationRouteStop?.sequence
        else { return [] }
        let current = Self.liveStopSequence(of: ride)
            ?? ride.session.latestProgress?.currentStop.sequence
            ?? ride.draft.boardingRouteStop?.sequence
            ?? destination
        return route.stops
            .filter { $0.sequence > current && $0.sequence <= destination }
            .map(\.stop.name)
    }

    /// Past the stop: where to get off and the way back, from the Rescue engine (`PassedStopRescue`).
    var passedStopAdvice: PassedStopAdvice? {
        guard
            let ride = activeRide,
            ride.guidance.moment == .passedDestination,
            let route = ride.draft.route,
            let destination = ride.draft.destinationRouteStop?.sequence
        else { return nil }
        let bus = ride.isLive ? ride.live?.currentStopSequence : ride.session.latestProgress?.currentStop.sequence
        return PassedStopRescue.advice(
            route: route,
            destinationSequence: destination,
            busSequence: bus,
            coordinatesAreSurveyed: ride.draft.coordinatesAreSurveyed ?? false
        )
    }

    // MARK: Destination-first setup

    func openSearch() {
        catalogDestination = nil
        catalogBoarding = nil
        path = [.search]
    }

    func openMapImport() {
        path = [.mapImport]
    }

    // MARK: Map hand-off in (`docs/product/MAP_HANDOFF_V3.md`)

    /// Reads pasted map-app text on the device. Nothing is fetched or sent.
    func importSharedText(_ text: String) {
        cancelScreenshotImport()
        let place = SharedPlaceParser.parse(text: text)
        sharedPlace = place
        sharedPlaceUnreadable = place == nil
    }

    /// Picks up a place, or a screenshot's reading, TAPSO's share extension left in the App Group, once.
    func collectHandoff(from inbox: HandoffInbox? = HandoffInbox.shared(), now: Date = Date()) {
        if let place = inbox?.take(now: now) {
            receiveSharedPlace(place)
        } else if let reading = inbox?.takeReading(now: now) {
            receiveScreenshotReading(reading)
        }
    }

    /// A shared place opens the map-import screen from Home. During a ride, or in
    /// another setup, it waits on Home's map card instead of interrupting.
    func receiveSharedPlace(_ place: SharedPlace) {
        cancelScreenshotImport()
        sharedPlace = place
        sharedPlaceUnreadable = false
        guard activeRide == nil, outcome == nil, path.isEmpty || path.first == .mapImport else { return }
        path = [.mapImport]
    }

    func dismissSharedPlace() {
        sharedPlace = nil
        sharedPlaceUnreadable = false
    }

    // MARK: Screenshot route import (`docs/product/SCREENSHOT_IMPORT_V1.md`)

    /// Reads a screenshot the rider picked: text on the device, then TAPSO's own routes for the bus
    /// numbers read. The picture is never stored or sent, and nothing starts until the rider confirms.
    /// - Parameter assetID: the photo's Photos identifier, when the picker gave one. It lets the rider
    ///   delete the original afterwards; it is never used otherwise.
    func importScreenshot(_ imageData: Data, assetID: String? = nil) {
        beginScreenshotImport { importer in await importer.importRoute(from: imageData) }
        screenshotAssetID = assetID
        originalDeletion = assetID == nil ? .unavailable : .available
    }

    /// The rider asked to delete the original screenshot from Photos. Photo access is requested now, the
    /// first time, and iOS confirms the deletion itself.
    func deleteOriginalScreenshot() async {
        guard let assetID = screenshotAssetID else { return }
        switch originalDeletion {
        case .available, .failed: break
        case .unavailable, .deleting, .deleted: return
        }
        originalDeletion = .deleting
        let outcome = await originalEraser.erase(assetIdentifier: assetID)
        switch outcome {
        case .deleted:
            screenshotAssetID = nil
            originalDeletion = .deleted
        case .cancelled:
            originalDeletion = .available
        case .denied:
            originalDeletion = .failed(.denied)
        case .notFound, .failed:
            originalDeletion = .failed(.other)
        }
    }

    /// A screenshot shared to TAPSO from the Photos share sheet: the extension read it on the device and
    /// left only its reading. It is checked against TAPSO's route data exactly like a picked one. The
    /// import screen opens when nothing else is going on; during a ride the result waits there.
    func receiveScreenshotReading(_ reading: ScreenshotReading) {
        if activeRide == nil, outcome == nil, path.isEmpty || path.first == .mapImport {
            path = [.mapImport]
        }
        beginScreenshotImport { importer in await importer.importRoute(from: reading) }
    }

    private func beginScreenshotImport(_ work: @escaping @Sendable (ScreenshotRouteImporter) async -> RouteImportResult) {
        screenshotTask?.cancel()
        sharedPlace = nil
        sharedPlaceUnreadable = false
        screenshotDestination = nil
        screenshotDestinationRoute = nil
        screenshotAssetID = nil
        originalDeletion = .unavailable
        screenshotImport = .reading
        let importer = screenshotImporter
        screenshotTask = Task { [weak self] in
            let result = await work(importer)
            guard !Task.isCancelled else { return }
            self?.finishScreenshotImport(result)
        }
    }

    /// The photo could not be loaded from the picker.
    func screenshotCouldNotLoad() {
        screenshotTask?.cancel()
        screenshotImport = .failed(.unreadableImage)
    }

    /// Stops reading and returns to the start of the screen. Picking nothing leaves it there too.
    func cancelScreenshotImport() {
        screenshotTask?.cancel()
        screenshotTask = nil
        screenshotAssetID = nil
        originalDeletion = .unavailable
        screenshotImport = .idle
    }

    private func finishScreenshotImport(_ result: RouteImportResult) {
        screenshotTask = nil
        switch result {
        case let .confirmed(proposal):
            screenshotImport = .confirm(proposal)
        case let .choose(proposals):
            screenshotImport = .choose(proposals)
        case .notFound(.interrupted):
            screenshotImport = .idle
        case let .notFound(failure):
            screenshotImport = .failed(failure)
        }
    }

    /// The rider confirmed a route TAPSO verified. With both stops the vehicle check starts, exactly as
    /// after choosing them by hand; with only a destination the rider picks where to board first.
    func startScreenshotRoute(_ proposal: RouteImportProposal) async {
        guard let stops = await routeCatalog.liveStops(for: proposal.route.id.rawValue) else {
            screenshotImport = .failed(.routeDataUnavailable)
            return
        }
        screenshotImport = .idle
        if let boarding = proposal.boarding {
            chooseLiveStops(boarding: boarding, destination: proposal.destination, on: stops)
        } else {
            screenshotDestination = proposal.destination
            screenshotDestinationRoute = proposal.route.id
            liveStops = .loaded(stops)
            path.append(.liveStops(routeID: stops.apiRoute.routeId))
        }
    }

    /// "Not this route": the bus number's own variants, to choose from by hand.
    func chooseAnotherRoute(like proposal: RouteImportProposal) {
        let number = proposal.route.number
        screenshotImport = .idle
        openLiveSearch()
        Task { await searchLiveRoutes(number: number) }
    }

    /// Live: the rider names the bus that goes there; the stop list then suggests where to get off.
    func continueWithLiveRoute() {
        screenshotDestination = nil
        screenshotDestinationRoute = nil
        searchTask?.cancel()
        liveRouteSearch = .idle
        liveFailure = nil
        liveSavedJourneyChanged = false
        path.append(.liveRoutes)
    }

    /// The shared place, while the setup on screen started from it.
    var handoffPlace: SharedPlace? {
        path.first == .mapImport ? sharedPlace : nil
    }

    /// Hands the setup's shared place to the draft being created, and only then.
    private func attachHandoffPlace(to draft: inout RideDraft) {
        guard let place = handoffPlace, !place.isLinkOnly, place.isInJeju != false else { return }
        draft.finalPlace = place
    }

    func chooseDestination(named name: String) {
        let options = DemoCatalog.routeOptions(toDestinationNamed: name)
        if options.count == 1, let only = options.first {
            path.append(.boarding(routeID: only.route.id, destinationStopID: only.destination.id))
        } else if !options.isEmpty {
            path.append(.routes(destinationName: name))
        }
    }

    func chooseRoute(_ option: DemoCatalog.RouteOption) {
        path.append(.boarding(routeID: option.route.id, destinationStopID: option.destination.id))
    }

    func chooseBoarding(_ stop: Stop, routeID: RouteID, destinationStopID: StopID) {
        var chosen = RideDraft(routeID: routeID, boardingStopID: stop.id, destinationStopID: destinationStopID)
        attachHandoffPlace(to: &chosen)
        draft = chosen
        path.append(.vehicleCheck)
        beginVehicleCheck()
    }

    /// Repeat rider: one tap from Home to the vehicle check.
    func rideAgain(_ journey: SavedJourney) {
        if journey.isLive {
            Task { await self.rideAgainLive(journey) }
            return
        }
        // A journey from the synthetic demo replays only in a demo build.
        guard TapsoBuild.showsDemo else {
            openSearch()
            return
        }
        guard RideDraft(journey).route != nil else { return }
        draft = RideDraft(journey)
        path = [.vehicleCheck]
        beginVehicleCheck()
    }

    /// From the "다시 타기" App Shortcut, control or automation: the journey it
    /// named, else the last ride, else search.
    func rideAgainFromShortcut() {
        guard !hasActiveRide else { return }
        outcome = nil
        let requested = ShortcutInbox.shared.requestedJourneyID.flatMap { library.journey(id: $0) }
        ShortcutInbox.shared.requestedJourneyID = nil
        if let journey = requested ?? library.lastRide {
            rideAgain(journey)
        } else {
            openSearch()
        }
    }

    func openAutoStartGuide() {
        path = [.autoStart]
    }

    func toggleFavorite(_ journey: SavedJourney) {
        library.toggleFavorite(id: journey.id)
        store.saveLibrary(library)
    }

    /// Stop names found in a shared place's text: real catalog places once the catalog is on the
    /// phone (at least three letters, at most five, longest first); the demo's only in a demo build.
    func stopNames(inSharedText text: String) -> [String] {
        if let index = catalogIndex {
            let names = index.places.map(\.name).filter { StopNameMatcher.normalized($0).count >= 3 }
            return Array(StopNameMatcher.matches(in: text, among: names).prefix(5))
        }
        return TapsoBuild.showsDemo ? StopNameMatcher.matches(in: text, among: DemoCatalog.destinationNames) : []
    }

    /// The catalog in use is the phone's copy: the last update did not arrive.
    var catalogUpdateFailed: Bool {
        if case let .ready(_, _, refreshFailed) = catalogStatus { return refreshFailed }
        return false
    }

    /// Whether `stopNames(inSharedText:)` came from the synthetic demo.
    var sharedTextMatchesAreSynthetic: Bool { catalogIndex == nil }

    // MARK: Canonical catalog (`GET /v1/catalog`)

    /// Loads the copy on the phone, then asks the server for a newer one. A copy that
    /// does not decode and check is never used; the one in hand stays.
    func refreshCatalog() async {
        guard !catalogRefreshInFlight else { return }
        catalogRefreshInFlight = true
        defer { catalogRefreshInFlight = false }
        if catalogIndex == nil, let cached = catalogFile.load(), let index = await Self.searchIndex(from: cached.data) {
            catalogETag = cached.etag
            installCatalog(index, refreshFailed: false)
        }
        if catalogIndex == nil { catalogStatus = .loading }
        do {
            switch try await api.catalog(ifNoneMatch: catalogIndex == nil ? nil : catalogETag) {
            case .notModified:
                if let index = catalogIndex { installCatalog(index, refreshFailed: false) }
            case let .updated(data, etag):
                guard let index = await Self.searchIndex(from: data) else {
                    catalogRefreshFailed(.unexpectedResponse)
                    return
                }
                catalogFile.save(data, etag: etag)
                catalogETag = etag
                installCatalog(index, refreshFailed: false)
            }
        } catch is CancellationError {
            if catalogIndex == nil { catalogStatus = .idle }
        } catch {
            catalogRefreshFailed(Self.failure(error))
        }
    }

    private func installCatalog(_ index: DestinationSearchIndex, refreshFailed: Bool) {
        catalogIndex = index
        catalogStatus = .ready(version: index.catalog.catalogVersion, generatedAt: index.catalog.generatedAt, refreshFailed: refreshFailed)
    }

    private func catalogRefreshFailed(_ failure: TransitAPIFailure) {
        if let index = catalogIndex {
            installCatalog(index, refreshFailed: true)
        } else {
            catalogStatus = .failed(failure)
        }
    }

    private nonisolated static func searchIndex(from data: Data) async -> DestinationSearchIndex? {
        await Task.detached(priority: .userInitiated) { () -> DestinationSearchIndex? in
            guard let catalog = try? JejuTransitCatalog.decode(data) else { return nil }
            return DestinationSearchIndex(catalog: catalog)
        }.value
    }

    func catalogPlace(named name: String) -> DestinationPlace? {
        let key = DestinationSearchIndex.placeName(name)
        return catalogIndex?.places.first { $0.name == key }
    }

    /// A place chosen in search: a single way there opens its stop list, several are listed.
    /// A destination from the catalog: next, where the rider boards.
    func chooseCatalogPlace(_ place: DestinationPlace) {
        guard let index = catalogIndex, !index.boardingPlaces(toward: place).isEmpty else { return }
        // A new journey from search replaces a transfer that was planned and not finished.
        setPendingTransfer(nil)
        nearbyBoarding = .idle
        nearbyWalkMeters = [:]
        path.append(.catalogBoarding(placeName: place.name))
    }

    /// Where the rider boards: next, only the buses from there to the destination.
    func chooseBoardingPlace(_ boarding: BoardingPlace, destinationName: String) {
        guard let index = catalogIndex, let destination = catalogPlace(named: destinationName) else { return }
        let trips = index.trips(from: boarding, to: destination)
        guard !trips.isEmpty else { return }
        path.append(.catalogTrips(placeName: destinationName, boardingName: boarding.name))
        // Answers from an earlier trips screen are not about these buses now.
        tripArrivals = [:]
        tripArrivalsReadAt = nil
        tripEstimateRows = []
        tripEstimatesReceivedAt = nil
        Task { await loadTripArrivals(trips) }
    }

    /// The boarding places toward a destination, for the screen.
    // MARK: One change

    /// Every place a bus leaves from (`originPlaces`), built once per catalog.
    private func originPlaces() -> [BoardingPlace] {
        guard let index = catalogIndex else { return [] }
        if let cached = originPlacesCache, cached.version == index.catalog.catalogVersion { return cached.places }
        let places = index.originPlaces()
        originPlacesCache = (index.catalog.catalogVersion, places)
        return places
    }

    /// Places matching `query` that no single bus leaves for the destination: where a
    /// ride with one change can start. Empty for an empty query.
    func transferOrigins(towardPlaceNamed name: String, query: String, limit: Int = 5) -> [BoardingPlace] {
        guard let destination = catalogPlace(named: name) else { return [] }
        let direct = Set(boardingPlaces(towardPlaceNamed: name).map(\.name))
        return DestinationSearchIndex.filter(originPlaces(), query: query, limit: limit + direct.count + 1)
            .filter { !direct.contains($0.name) && $0.name != destination.name }
            .prefix(limit)
            .map { $0 }
    }

    /// A boarding place with no direct bus: search rides with one change and show them.
    func chooseTransferOrigin(_ boarding: BoardingPlace, destinationName: String) {
        guard let index = catalogIndex, let destination = catalogPlace(named: destinationName) else { return }
        transferSearch = .searching
        path.append(.catalogTransfers(placeName: destinationName, boardingName: boarding.name))
        Task {
            // The search walks every variant (about 0.2 s on the Jeju catalog): not on the main actor.
            let found = await Task.detached(priority: .userInitiated) { index.transferTrips(from: boarding, to: destination) }.value
            transferSearch = .found(found)
        }
    }

    /// Start the first ride of a journey with one change; the second waits in `pendingTransfer`.
    func chooseTransfer(_ trip: TransferTrip, placeName: String, now: Date = Date()) async {
        setPendingTransfer(PendingTransfer(
            transferName: trip.transferName, destinationName: placeName,
            secondRouteNumber: trip.second.route.routeNo, createdAt: now
        ))
        await chooseTrip(trip.first, placeName: trip.transferName)
    }

    /// The change still to make after a ride that ended at `stopName`, if that is where the plan changes.
    func transferToContinue(afterArrivingAt stopName: String, now: Date = Date()) -> PendingTransfer? {
        guard let pending = pendingTransfer, pending.isCurrent(now: now),
              DestinationSearchIndex.placeName(stopName) == pending.transferName else { return nil }
        return pending
    }

    /// Off the first bus: the buses from the transfer stop to the destination, read live like any trip list.
    func continueTransfer(_ pending: PendingTransfer) {
        guard let index = catalogIndex, let destination = catalogPlace(named: pending.destinationName),
              let boarding = index.boardingPlaces(toward: destination).first(where: { $0.name == pending.transferName }) else { return }
        setPendingTransfer(nil)
        dismissOutcome()
        let trips = index.trips(from: boarding, to: destination)
        guard !trips.isEmpty else { return }
        path = [.catalogTrips(placeName: pending.destinationName, boardingName: boarding.name)]
        tripArrivals = [:]
        tripArrivalsReadAt = nil
        Task { await loadTripArrivals(trips) }
    }

    private func setPendingTransfer(_ transfer: PendingTransfer?) {
        pendingTransfer = transfer
        store.savePendingTransfer(transfer)
    }

    func boardingPlaces(towardPlaceNamed name: String) -> [BoardingPlace] {
        guard let index = catalogIndex, let place = catalogPlace(named: name) else { return [] }
        return index.boardingPlaces(toward: place)
    }

    /// The trips from a boarding place to a destination, soonest bus first.
    func trips(fromBoardingNamed boardingName: String, toPlaceNamed placeName: String) -> [TripOption] {
        guard let index = catalogIndex, let destination = catalogPlace(named: placeName),
              let boarding = index.boardingPlaces(toward: destination).first(where: { $0.name == boardingName })
        else { return [] }
        // Catalog order; the screen ranks it against the positions' age (`TripRanking`).
        return index.trips(from: boarding, to: destination)
    }

    /// What tells same-number trips apart on the trips screen, by trip id.
    func tripDistinctions(_ trips: [TripOption]) -> [String: TripDistinction] {
        guard let index = catalogIndex else { return [:] }
        var out: [String: TripDistinction] = [:]
        for trip in trips {
            if let distinction = index.tripDistinction(trip, among: trips) { out[trip.id] = distinction }
        }
        return out
    }

    /// The official 제주버스 "교통약자 승차예약" page for the exact pole being set up, only when that
    /// pole's station id is verified (`JejuStopCrosswalk.shipped`, VERIFIED_EXACT rows only).
    /// `nil` otherwise, and then no card appears: an unverified id is never shown or opened.
    var accessibilityBoardingHandoff: JejuAccessibilityBoardingHandoff? {
        guard let draft, draft.isLive, let route = draft.route, let boarding = draft.boardingRouteStop else { return nil }
        let anchor = BoardingAnchor(
            tagoStopID: boarding.stop.id.rawValue, routeID: route.id.rawValue, routeNumber: route.number,
            sequence: boarding.sequence, stopName: boarding.stop.name,
            coordinate: draft.coordinatesAreSurveyed == true ? boarding.stop.coordinate : nil,
            provenance: .liveStopList, crosswalk: .shipped
        )
        return JejuAccessibilityBoardingHandoff(anchor: anchor)
    }

    /// Opens the official page. TAPSO makes no reservation and records no outcome.
    func openAccessibilityBoarding(_ handoff: JejuAccessibilityBoardingHandoff) async {
        accessibilityHandoffFailed = false
        let opened = await UIApplication.shared.open(handoff.url)
        if !opened { accessibilityHandoffFailed = true }
    }

    /// "내 근처": one bounded foreground location sample, never kept or sent.
    func findNearbyBoarding(towardPlaceNamed name: String) async {
        nearbyBoarding = .locating
        let outcome = await locationSampler.sample(.nearbyStops, requestPermission: true)
        guard let sample = outcome.sample else {
            // Approximate Location cannot single out a pole a few hundred metres away; never pretend it can.
            nearbyBoarding = outcome == .unavailable(.reducedAccuracy) ? .approximateOnly : .unavailable
            return
        }
        let places = boardingPlaces(towardPlaceNamed: name)
        let found = DestinationSearchIndex.nearest(places, latitude: sample.coordinate.latitude, longitude: sample.coordinate.longitude)
        nearbyWalkMeters = Dictionary(uniqueKeysWithValues: found.compactMap { place in
            DestinationSearchIndex.straightLineMeters(to: place, latitude: sample.coordinate.latitude, longitude: sample.coordinate.longitude)
                .map { (place.name, Int($0.rounded())) }
        })
        nearbyBoarding = .found(found)
    }

    /// Metres each trip rides along its own route, by trip ID; a trip with an unlocated stop is left out.
    func rideMeters(_ trips: [TripOption]) -> [String: Int] {
        guard let index = catalogIndex else { return [:] }
        return Dictionary(uniqueKeysWithValues: trips.compactMap { trip in index.rideMeters(of: trip).map { (trip.id, $0) } })
    }

    /// `/v1/vehicles` reads per trips screen: at least one per route number, never
    /// fewer than the floor nor more than the ceiling. The API allows 120 requests a
    /// minute per rider (shared with everything else); one place pair has 75
    /// variants, and another 40 route numbers (2026-10-03 catalog).
    static let tripArrivalBudgetFloor = 24
    static let tripArrivalBudgetCeiling = 48

    static func tripArrivalBudget(for trips: [TripOption]) -> Int {
        let numbers = Set(trips.map(\.route.routeNo)).count
        return min(tripArrivalBudgetCeiling, max(tripArrivalBudgetFloor, numbers))
    }
    /// Reads in flight at once.
    static let tripArrivalConcurrency = 4
    /// A boarding place is one or two poles; a name shared by more is cut here.
    static let tripEstimatePoleLimit = 3
    /// While the trips screen is visible it re-reads this often. A full read is at
    /// most `tripArrivalBudgetCeiling` requests, so a minute keeps one screen under
    /// half of the API's 120-a-minute allowance.
    static let tripArrivalRefreshSeconds: UInt64 = 60
    // When positions count as stale: `TripPositionFreshness` in transit-core.

    /// Where each trip's nearest bus is now. Reads `/v1/vehicles` per variant, one
    /// variant of every route number before a second of any, up to the budget; the
    /// rest are marked not checked rather than left loading.
    ///
    /// One read per screen at a time: a refresh of the same trips while a read is in
    /// flight is dropped, but a read for a different screen supersedes the old one,
    /// whose late answers are then discarded instead of blocking the new screen.
    func loadTripArrivals(_ trips: [TripOption]) async {
        guard let index = catalogIndex else { return }
        let screen = Set(trips.map(\.id))
        if tripArrivalsInFlight == screen { return }
        tripArrivalsGeneration += 1
        let generation = tripArrivalsGeneration
        tripArrivalsInFlight = screen
        defer {
            if tripArrivalsGeneration == generation {
                tripArrivalsInFlight = nil
                tripArrivalsReadAt = Date()
            }
        }
        // The provider's estimates for the stops these trips board at: one read per pole, beside
        // the position reads and never blocking them. A failure shows nothing rather than an old value.
        let poles = Array(Set(trips.map(\.boardingStopID))).sorted().prefix(Self.tripEstimatePoleLimit)
        let estimatesAPI = self.api
        Task {
            var rows: [TransitAPIArrival] = []
            var received: Date?
            for pole in poles {
                guard let list = try? await estimatesAPI.arrivals(stopID: pole) else { continue }
                rows += list.items
                let read = list.meta.receivedAt.flatMap { ISO8601DateFormatter.tapsoEvidence.date(from: $0) }
                // The oldest read bounds the age of the whole set.
                if let read { received = received.map { min($0, read) } ?? read }
            }
            guard tripArrivalsGeneration == generation else { return }
            tripEstimateRows = rows
            tripEstimatesReceivedAt = received
        }
        let wanted = DestinationSearchIndex.arrivalCheckOrder(trips, budget: Self.tripArrivalBudget(for: trips))
        let wantedIDs = Set(wanted.map(\.id))
        for trip in trips where !wantedIDs.contains(trip.id) { tripArrivals[trip.id] = .notChecked }
        // A refresh keeps the last answer on screen (labelled by its age) instead of a spinner.
        for trip in wanted where tripArrivals[trip.id] == nil || tripArrivals[trip.id] == .notChecked { tripArrivals[trip.id] = .loading }
        let api = self.api
        await withTaskGroup(of: (String, TripArrival).self) { group in
            var pending = wanted[...]
            func start(_ trip: TripOption) {
                group.addTask {
                    do {
                        let sequences = try await api.vehicleStopSequences(routeID: trip.route.routeId)
                        return (trip.id, index.approach(of: trip, vehicleSequences: sequences).map(TripArrival.approaching) ?? .noneNearby)
                    } catch {
                        return (trip.id, .unavailable)
                    }
                }
            }
            for _ in 0..<Self.tripArrivalConcurrency {
                guard let next = pending.popFirst() else { break }
                start(next)
            }
            for await (id, arrival) in group {
                guard tripArrivalsGeneration == generation else {
                    // Superseded by another screen's read: stop, and write nothing more.
                    group.cancelAll()
                    break
                }
                tripArrivals[id] = arrival
                if let next = pending.popFirst() { start(next) }
            }
        }
    }

    /// A trip chosen: the server's current stop list opens with both ends fixed,
    /// and goes straight on to the vehicle check when it confirms them.
    func chooseTrip(_ trip: TripOption, placeName: String) async {
        guard let index = catalogIndex else { return }
        screenshotDestination = nil
        screenshotDestinationRoute = nil
        catalogDestination = CatalogDestination(
            routeID: trip.route.routeId,
            sequence: trip.destinationSequence,
            stopID: trip.destinationStopID,
            placeName: placeName
        )
        catalogBoarding = CatalogDestination(
            routeID: trip.route.routeId,
            sequence: trip.boardingSequence,
            stopID: trip.boardingStopID,
            placeName: trip.boardingName
        )
        await chooseLiveRoute(index.catalog.apiRoute(trip.route))
    }

    /// The catalog's destination on the server's current list: the same stop at the same sequence, or nothing.
    func fixedDestination(on stops: LiveRouteStops) -> RouteStop? {
        guard let destination = catalogDestination, destination.routeID == stops.apiRoute.routeId else { return nil }
        guard let stop = stops.route.routeStop(sequence: destination.sequence), stop.stop.id.rawValue == destination.stopID else { return nil }
        return stop
    }

    /// The catalog's boarding stop on the server's current list, like `fixedDestination`.
    func fixedBoarding(on stops: LiveRouteStops) -> RouteStop? {
        guard let boarding = catalogBoarding, boarding.routeID == stops.apiRoute.routeId else { return nil }
        guard let stop = stops.route.routeStop(sequence: boarding.sequence), stop.stop.id.rawValue == boarding.stopID else { return nil }
        return stop
    }

    /// The route changed since the catalog was built: the rider chooses the destination again.
    func catalogDestinationMoved(on stops: LiveRouteStops) -> Bool {
        catalogDestination?.routeID == stops.apiRoute.routeId && fixedDestination(on: stops) == nil
    }

    /// A recent destination from Home: the catalog's place, the demo's in a demo build, or search.
    func chooseRecentDestination(named name: String) {
        if let place = catalogPlace(named: name) {
            path = [.search]
            chooseCatalogPlace(place)
        } else if TapsoBuild.showsDemo, !DemoCatalog.routeOptions(toDestinationNamed: name).isEmpty {
            path = [.search]
            chooseDestination(named: name)
        } else {
            openSearch()
        }
    }

    // MARK: Official timetables (`GET /v1/timetables`)

    func loadTimetable(routeNumber: String) async {
        Task { await loadNightGuard(routeNumber: routeNumber) }
        if case .loaded = timetables[routeNumber] { return }
        if timetables[routeNumber] == .loading { return }
        timetables[routeNumber] = .loading
        do {
            timetables[routeNumber] = .loaded(try await api.timetable(routeNumber: routeNumber))
        } catch is CancellationError {
            timetables[routeNumber] = nil
        } catch {
            timetables[routeNumber] = .failed(Self.failure(error))
        }
    }

    /// NightGuard changes with the clock: re-read when the held answer is past its
    /// `validUntil` or a minute old (`TransitAPINightGuard.refreshDate`).
    /// A failure removes the old answer rather than leaving it on screen.
    func loadNightGuard(routeNumber: String) async {
        if let held = nightGuards[routeNumber], Date() < held.view.refreshDate(readAt: held.readAt) { return }
        do {
            nightGuards[routeNumber] = (try await api.nightGuard(routeNumber: routeNumber), Date())
        } catch {
            nightGuards[routeNumber] = nil
        }
    }

    /// The sample ride: 365 from 제주버스터미널 to 제주시청(아라방면), synthetic data.
    /// The demo-only Swift engine ranks the demo fixture; the rider still confirms the bus.
    func startDemo() {
        let now = DemoFixtures.referenceDate
        let ranking = VehicleMatchingEngine().match(
            VehicleMatchingInput(
                plan: DemoFixtures.plan,
                route: DemoFixtures.route,
                boarding: BoardingContext(tappedAt: now),
                candidates: [DemoFixtures.obviousCandidate()],
                now: now
            )
        )
        let proposals = ranking.selectedVehicle.map {
            [VehicleProposal(vehicleID: $0.vehicleID, plate: DemoCatalog.plate(for: $0.vehicleID), stopsAway: 0)]
        } ?? []
        draft = RideDraft(
            routeID: DemoFixtures.route.id,
            boardingStopID: DemoFixtures.plan.boardingStopID,
            destinationStopID: DemoFixtures.plan.destinationStopID
        )
        searchTask?.cancel()
        rejectedVehicles = []
        vehicleCheck = VehicleCheck.evaluate(proposals: proposals, hasSearched: true)
        path = [.vehicleCheck]
    }

    // MARK: Vehicle check

    private func beginVehicleCheck() {
        searchTask?.cancel()
        rejectedVehicles = []
        vehicleCheck = VehicleCheck.evaluate(proposals: [], hasSearched: false)
        guard let route = draft?.route else { return }
        let proposals = DemoCatalog.proposals(for: scenario, route: route)
        searchTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(1.5))
            guard !Task.isCancelled, let self else { return }
            self.vehicleCheck = VehicleCheck.evaluate(proposals: proposals, hasSearched: true)
            guard proposals.isEmpty else { return }
            try? await Task.sleep(for: .seconds(4))
            guard !Task.isCancelled else { return }
            self.vehicleCheck = VehicleCheck.evaluate(
                proposals: DemoCatalog.proposals(for: .smooth, route: route),
                hasSearched: true
            )
        }
    }

    /// "다른 버스예요": drop the proposal and keep watching. Never switches silently.
    func rejectProposal(_ proposal: VehicleProposal) {
        rejectedVehicles.insert(proposal.vehicleID)
        if draft?.isLive == true {
            // The server keeps reporting every bus; the next read shows the next one.
            if let snapshot = liveSetupSession {
                vehicleCheck = LiveSessionInterpreter.vehicleCheck(for: snapshot, excluding: rejectedVehicles)
            }
            return
        }
        let remaining = vehicleCheck.proposals.filter { !rejectedVehicles.contains($0.vehicleID) }
        vehicleCheck = VehicleCheck.evaluate(proposals: remaining, hasSearched: true)
        guard remaining.isEmpty, let route = draft?.route else { return }
        let followers = ["B", "C", "D"].map { VehicleIdentifier(rawValue: "demo-bus-\(route.number)-\($0)") }
        guard let follower = followers.first(where: { !rejectedVehicles.contains($0) }) else { return }
        searchTask?.cancel()
        searchTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(3))
            guard !Task.isCancelled, let self else { return }
            self.vehicleCheck = VehicleCheck.evaluate(
                proposals: [VehicleProposal(vehicleID: follower, plate: DemoCatalog.plate(for: follower), stopsAway: 2)],
                hasSearched: true
            )
        }
    }

    func cancelSetup() {
        searchTask?.cancel()
        endLiveSetupSession()
        path = []
        draft = nil
        liveFailure = nil
    }

    /// The rider's tap is what selects a bus; nothing is selected without it.
    func confirmVehicle(_ proposal: VehicleProposal) async {
        if draft?.isLive == true {
            await confirmLiveVehicle(proposal)
            return
        }
        guard
            activeRide == nil,
            let draft,
            let route = draft.route,
            let boarding = draft.boarding,
            let destination = draft.destination
        else { return }
        searchTask?.cancel()
        vehicleCheck = VehicleCheck.evaluate(
            proposals: vehicleCheck.proposals,
            hasSearched: true,
            confirmed: proposal.vehicleID
        )

        let now = Date()
        var session = RideSession(plan: draft.plan, startedAt: now, state: .vehicleConfirmationRequired)
        session.confirm(vehicleID: proposal.vehicleID)
        activeRide = ActiveRide(
            session: session,
            draft: draft,
            plate: proposal.maskedPlate,
            scenario: scenario,
            beatIndex: -1,
            clock: now,
            isOffline: false,
            freshnessOverride: nil,
            lastObservedAt: nil,
            alertedMilestones: []
        )
        outcome = nil
        resumedAfterRelaunch = false
        lastMoment = nil
        applyNextBeat()
        lastMoment = activeRide?.guidance.moment
        // A short ride can open at a milestone; the rider is looking at it, so it counts as signalled.
        if let milestone = activeRide?.guidance.milestone {
            activeRide?.alertedMilestones = [milestone]
            store.saveActiveRide(activeRide)
        }

        library.recordRide(SavedJourney(route: route, boarding: boarding, destination: destination, at: now), at: now)
        store.saveLibrary(library)
        if draft.finalPlace != nil { sharedPlace = nil }
        path = []

        await startLiveActivity()
        // The rider may have cancelled while the activity was being requested.
        guard activeRide != nil else {
            await liveActivity?.endAll()
            return
        }
        beginPlayback()
    }

    // MARK: Ride

    func advanceDemo() async {
        guard applyNextBeat() else { return }
        await rideDidChange()
    }

    func speedChanged() {
        guard !isLiveRide else { return }
        beginPlayback()
    }

    /// Resumes a ride restored at launch.
    func resumeIfNeeded() async {
        guard activeRide != nil else {
            await liveActivity?.endAll()
            return
        }
        if hybridTrackingEnabled, isLiveRide {
            // A restored old activity may have an APNs token. End it before local authority begins.
            await liveActivity?.endAll()
        }
        if let state = contentState() {
            if liveActivity?.activityID == nil {
                await startLiveActivity()
            } else {
                await liveActivity?.update(state: state, alerting: nil)
                registerPushTokens()
            }
        }
        if isLiveRide {
            // A restored ride reads at once: what it shows is from before the relaunch. The
            // scene's first `active` may already have started the loop; then this joins it.
            requestRideRefresh(.resume)
        } else {
            beginPlayback()
        }
    }

    func finishRide() async {
        resetHybridTracking()
        stopLivePolling()
        demoPlaybackTask?.cancel()
        pushTokenTask?.cancel()
        guard var ride = activeRide, let destination = ride.draft.destination else { return }
        endLiveRideSession(ride)
        let finalMoment = ride.guidance.moment
        // The activity's last minute on screen reads "ride ended", not the last milestone.
        ride.session.complete()
        activeRide = ride
        if let final = contentState() {
            await liveActivity?.end(state: final)
        }
        outcome = RideOutcome(
            moment: finalMoment,
            routeNumber: ride.draft.route?.number ?? "",
            destination: destination,
            place: ride.draft.finalPlace,
            cityCode: ride.draft.cityCode,
            routeID: ride.draft.routeID
        )
        returnService = .idle
        activeRide = nil
        rideKeepAlive.stop()
        store.saveActiveRide(nil)
    }

    func cancelRide() async {
        resetHybridTracking()
        stopLivePolling()
        demoPlaybackTask?.cancel()
        pushTokenTask?.cancel()
        guard var ride = activeRide else { return }
        endLiveRideSession(ride)
        ride.session.cancel()
        activeRide = ride
        if let state = contentState() {
            await liveActivity?.end(state: state, immediately: true)
        }
        activeRide = nil
        rideKeepAlive.stop()
        outcome = nil
        store.saveActiveRide(nil)
    }

    func dismissOutcome() {
        outcome = nil
        draft = nil
        returnService = .idle
    }

    /// Live rides: the route number's variants and today's last bus of each. A
    /// variant without a published service day reads `unknown`, never safe.
    func loadReturnService(for outcome: RideOutcome, now: Date = Date()) async {
        guard let cityCode = outcome.cityCode, returnService == .idle || returnService.isFailed else { return }
        returnService = .loading
        do {
            // The provider's number search can list other numbers too (7 rows for 800, 5 of them 800: data-source probe, 2026-10-01).
            let variants = try await api.routes(number: outcome.routeNumber, cityCode: cityCode)
                .filter { $0.routeNumber == outcome.routeNumber }
            var rows: [ReturnServiceRow] = []
            for variant in variants.prefix(Self.returnVariantLimit) {
                let hours = try? await api.routeInfo(routeID: variant.routeId, cityCode: cityCode)
                rows.append(ReturnServiceRow(
                    route: variant,
                    advice: LastBus.advice(for: hours, now: now),
                    ridden: variant.routeId == outcome.routeID?.rawValue
                ))
            }
            returnService = .loaded(rows)
        } catch {
            returnService = .failed(Self.failure(error))
        }
    }

    /// Each variant costs one cached route-info read; a route number has a handful.
    static let returnVariantLimit = 6

    // MARK: The way back on the Lock Screen

    struct PinnedReturn: Equatable {
        let routeID: String
        let beAtStopBy: Date
    }

    enum ReturnPinAvailability: Equatable {
        /// The countdown for this variant is on the Lock Screen.
        case pinned
        case available
        /// More than a Live Activity's eight hours away.
        case tooEarly
        /// Nothing to count down to: gone, unknown, or a matter of minutes.
        case notOffered
    }

    func pinAvailability(for row: ReturnServiceRow, now: Date = Date()) -> ReturnPinAvailability {
        if pinnedReturn?.routeID == row.route.routeId { return .pinned }
        if Self.returnReminder(for: row, now: now) != nil { return .available }
        if let date = row.advice.beAtStopByDate, date.timeIntervalSince(now) > Self.returnReminderMaximumLead { return .tooEarly }
        return .notOffered
    }

    /// Starts the countdown for one variant, replacing any other.
    func pinReturnReminder(_ row: ReturnServiceRow, now: Date = Date()) async {
        guard let reminder = Self.returnReminder(for: row, now: now), let returnReminders else { return }
        do {
            try await returnReminders.start(attributes: reminder.attributes, state: reminder.state)
            pinnedReturn = PinnedReturn(routeID: row.route.routeId, beAtStopBy: reminder.state.beAtStopBy)
            returnReminderUnavailable = false
        } catch {
            returnReminderUnavailable = true
        }
    }

    func unpinReturnReminder() async {
        await returnReminders?.end()
        pinnedReturn = nil
    }

    /// When the app comes to the front: picks up a countdown started before a relaunch, and
    /// clears one whose time to be at the stop is long past.
    func refreshReturnReminder(now: Date = Date()) async {
        guard let current = returnReminders?.current else {
            pinnedReturn = nil
            return
        }
        if now.timeIntervalSince(current.state.beAtStopBy) > Self.returnReminderGrace {
            await unpinReturnReminder()
        } else {
            pinnedReturn = PinnedReturn(routeID: current.attributes.routeID, beAtStopBy: current.state.beAtStopBy)
        }
    }

    /// What the countdown for `row` would show, or `nil` when there is nothing worth counting down to.
    static func returnReminder(
        for row: ReturnServiceRow,
        now: Date
    ) -> (attributes: TapsoReturnAttributes, state: TapsoReturnAttributes.ContentState)? {
        let advice = row.advice
        guard
            [.comfortable, .leaveBy, .tight].contains(advice.level),
            let date = advice.beAtStopByDate,
            let text = advice.beAtStopBy,
            let last = advice.lastDeparture
        else { return nil }
        let lead = date.timeIntervalSince(now)
        guard lead >= returnReminderMinimumLead, lead <= returnReminderMaximumLead else { return nil }
        let attributes = TapsoReturnAttributes(
            routeID: row.route.routeId,
            routeNumber: row.route.routeNumber,
            startStopName: row.route.startStopName ?? "—",
            endStopName: row.route.endStopName ?? "—",
            beAtStopByText: text,
            lastDeparture: last,
            language: JourneyLanguage.current.rawValue
        )
        return (attributes, TapsoReturnAttributes.ContentState(startedAt: now, beAtStopBy: date))
    }

    /// The system ends a Live Activity after eight hours (ActivityKit, "Displaying live data with
    /// Live Activities", read 2026-10-01): a longer countdown is not offered.
    static let returnReminderMaximumLead: TimeInterval = 8 * 3_600
    /// `ASSUMED`: with less than five minutes left there is no time to watch a countdown; the card's own line is enough.
    static let returnReminderMinimumLead: TimeInterval = 5 * 60
    /// `ASSUMED`: half an hour after the time to be at the stop, the countdown has nothing left to say.
    static let returnReminderGrace: TimeInterval = 30 * 60

    // MARK: Home and the last bus home (`HomeReturn`)

    func openHomeSetup() {
        path.append(.homeSetup)
    }

    func saveHome(_ place: DestinationPlace) {
        let saved = SavedHome(placeName: place.name, savedAt: Date())
        home = saved
        store.saveHome(saved)
        if path.last == .homeSetup { path.removeLast() }
    }

    func removeHome() async {
        home = nil
        store.saveHome(nil)
        await cancelHomeWarning()
        if path.last == .homeSetup { path.removeLast() }
    }

    func isHome(_ placeName: String) -> Bool {
        guard let home else { return false }
        return DestinationSearchIndex.placeName(home.placeName) == DestinationSearchIndex.placeName(placeName)
    }

    /// "집으로 가기": home as the destination, then where the rider boards.
    func goHome() {
        guard let home else { return openHomeSetup() }
        nearbyBoarding = .idle
        path.append(.catalogBoarding(placeName: home.placeName))
    }

    /// Route numbers whose timetable is read for one trips screen: each is one request.
    static let homeLastBusRouteBudget = 6

    private static func homeRoutes(_ trips: [TripOption]) -> [(routeNo: String, terminus: String?)] {
        var order: [String] = []
        var termini: [String: Set<String>] = [:]
        for trip in trips {
            if termini[trip.route.routeNo] == nil { order.append(trip.route.routeNo) }
            termini[trip.route.routeNo, default: []].insert(trip.terminus)
        }
        // One terminus per number tells the timetable's directions apart; several do not.
        return order.prefix(homeLastBusRouteBudget).map { ($0, termini[$0]?.count == 1 ? termini[$0]?.first : nil) }
    }

    func loadHomeLastBus(for trips: [TripOption]) async {
        for route in Self.homeRoutes(trips) {
            await loadNightGuard(routeNumber: route.routeNo)
            homeLastBusAttempted.insert(route.routeNo)
        }
    }

    /// The timetable's reading per route number on the trips screen, in screen order.
    func homeLastBusRows(for trips: [TripOption], now: Date = Date()) -> [HomeLastBus] {
        Self.homeRoutes(trips).map { route in
            HomeReturn.lastBus(routeNo: route.routeNo, terminus: route.terminus, view: nightGuards[route.routeNo]?.view, now: now)
        }
    }

    func homeLastBusLoading(for trips: [TripOption]) -> Bool {
        Self.homeRoutes(trips).contains { !homeLastBusAttempted.contains($0.routeNo) }
    }

    func scheduleHomeWarning(_ row: HomeLastBus, leadMinutes: Int = HomeReturn.defaultLeadMinutes, now: Date = Date()) async {
        guard case let .scheduled(departure) = row.advice,
              let fireAt = HomeReturn.warningDate(for: row, leadMinutes: leadMinutes, now: now)
        else { return }
        let clock = RideText.clock(departure.table)
        let scheduled = await homeWarnings.schedule(
            at: fireAt,
            title: String(format: RideText.string("home.lastBus.notify.title"), leadMinutes),
            body: String(format: RideText.string("home.lastBus.notify.body"), row.routeNo, clock)
        )
        homeWarningDenied = !scheduled
        guard scheduled else { return }
        let warning = HomeWarning(routeNo: row.routeNo, table: departure.table, fireAt: fireAt, leadMinutes: leadMinutes)
        homeWarning = warning
        store.saveHomeWarning(warning)
    }

    func cancelHomeWarning() async {
        await homeWarnings.cancel()
        homeWarning = nil
        store.saveHomeWarning(nil)
    }

    /// Whether the Lock Screen countdown can start for this row: the moment to be at the stop
    /// (the table's last departure less the safe-return margin) is 5 minutes to 8 hours away.
    func homeCountdown(for row: HomeLastBus, boardingName: String, now: Date = Date())
        -> (attributes: TapsoReturnAttributes, state: TapsoReturnAttributes.ContentState)? {
        guard case let .scheduled(departure) = row.advice, let home else { return nil }
        let beAtStopBy = departure.date.addingTimeInterval(-SafeReturnPolicy.standard.safetyMarginMinutes * 60)
        let lead = beAtStopBy.timeIntervalSince(now)
        guard lead >= Self.returnReminderMinimumLead, lead <= Self.returnReminderMaximumLead else { return nil }
        let attributes = TapsoReturnAttributes(
            routeID: "home:" + row.routeNo,
            routeNumber: row.routeNo,
            startStopName: boardingName,
            endStopName: home.placeName,
            beAtStopByText: HomeLastBusCard.clock(beAtStopBy),
            lastDeparture: departure.table
        )
        return (attributes, TapsoReturnAttributes.ContentState(startedAt: now, beAtStopBy: beAtStopBy))
    }

    func pinHomeCountdown(_ row: HomeLastBus, boardingName: String, now: Date = Date()) async {
        guard let reminder = homeCountdown(for: row, boardingName: boardingName, now: now), let returnReminders else { return }
        do {
            try await returnReminders.start(attributes: reminder.attributes, state: reminder.state)
            pinnedReturn = PinnedReturn(routeID: reminder.attributes.routeID, beAtStopBy: reminder.state.beAtStopBy)
            returnReminderUnavailable = false
        } catch {
            returnReminderUnavailable = true
        }
    }

    func dismissResumeNotice() {
        resumedAfterRelaunch = false
    }

    // MARK: Map hand-off

    func mapRequest(for app: MapApp, to stop: Stop) -> MapHandoffRequest? {
        // Demo stop coordinates are synthetic: only a name search is honest there.
        // Live stops carry TAGO's surveyed coordinates when every stop had them.
        let surveyed = (activeRide?.draft ?? draft)?.coordinatesAreSurveyed ?? false
        return MapHandoff.walkingRequest(to: stop, in: app, coordinatesAreSurveyed: surveyed)
    }

    /// The walk after the ride: to the shared place when the ride started from one
    /// (and only through apps that can take it there), otherwise to the stop.
    func mapRequest(for app: MapApp, outcome: RideOutcome) -> MapHandoffRequest? {
        if let place = outcome.place {
            return MapHandoff.walkingRequest(to: place, in: app)
        }
        return mapRequest(for: app, to: outcome.destination)
    }

    /// The way back from a passed stop: toward the shared place when the ride started
    /// from one (through apps that can take it there), otherwise to the stop.
    func rescueMapRequest(for app: MapApp) -> MapHandoffRequest? {
        guard let draft = activeRide?.draft else { return nil }
        if let place = draft.finalPlace {
            return MapHandoff.walkingRequest(to: place, in: app)
        }
        guard let destination = draft.destination else { return nil }
        return mapRequest(for: app, to: destination)
    }

    /// Where Apple Maps can show the rider: a real coordinate only, never a synthetic stop.
    func appleMapsTarget(for outcome: RideOutcome) -> (coordinate: Coordinate, name: String)? {
        if let place = outcome.place {
            guard let coordinate = place.coordinate, place.isInJeju == true else { return nil }
            return (coordinate, place.name ?? place.address ?? outcome.destination.name)
        }
        let surveyed = (activeRide?.draft ?? draft)?.coordinatesAreSurveyed ?? false
        guard surveyed else { return nil }
        return (outcome.destination.coordinate, outcome.destination.name)
    }

    func openMapApp(_ request: MapHandoffRequest) async {
        mapHandoffFailed = nil
        appleMapsFailed = false
        guard let url = URL(string: request.urlString) else { return }
        let opened = await UIApplication.shared.open(url)
        if !opened { mapHandoffFailed = request.app }
    }

    /// Shows the place in Apple Maps through MapKit's own API (`MKMapItem.openInMaps`), so no URL
    /// shape is assumed. It asks for no directions mode: walking directions in Korea are UNVERIFIED
    /// (`docs/product/MAP_HANDOFF_V3.md`), and the rider can ask Apple Maps for them there.
    func openAppleMaps(for outcome: RideOutcome) {
        mapHandoffFailed = nil
        guard let target = appleMapsTarget(for: outcome) else { return }
        let location = CLLocationCoordinate2D(latitude: target.coordinate.latitude, longitude: target.coordinate.longitude)
        let item = MKMapItem(placemark: MKPlacemark(coordinate: location))
        item.name = target.name
        appleMapsFailed = !item.openInMaps(launchOptions: nil)
    }

    // MARK: Live rides (TAPSO API)

    /// Live setup from a route number. Destination-first setup runs on the catalog
    /// (`chooseCatalogPlace`) and joins this flow at the variant's stop list.
    func openLiveSearch() {
        catalogDestination = nil
        catalogBoarding = nil
        screenshotDestination = nil
        screenshotDestinationRoute = nil
        searchTask?.cancel()
        liveRouteSearch = .idle
        liveFailure = nil
        liveSavedJourneyChanged = false
        path = [.liveRoutes]
    }

    /// Every official variant of a route number.
    func searchLiveRoutes(number raw: String) async {
        let number = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !number.isEmpty, number.count <= 16 else {
            liveRouteSearch = .idle
            return
        }
        liveRouteSearch = .loading(number)
        do {
            let routes = try await api.routes(number: number)
            guard case let .loading(current) = liveRouteSearch, current == number else { return }
            liveRouteSearch = .results(number, routes)
        } catch {
            guard case let .loading(current) = liveRouteSearch, current == number else { return }
            liveRouteSearch = .failed(number, Self.failure(error))
        }
    }

    /// Opens one variant's real stop list.
    func chooseLiveRoute(_ route: TransitAPIRoute) async {
        liveStops = .loading(route)
        path.append(.liveStops(routeID: route.routeId))
        await loadLiveStops(route)
    }

    func loadLiveStops(_ route: TransitAPIRoute) async {
        liveStops = .loading(route)
        do {
            let list = try await api.stops(routeID: route.routeId)
            guard case let .loading(current) = liveStops, current.routeId == route.routeId else { return }
            let built = TransitRoute.live(route, stops: list.items)
            let loaded = LiveRouteStops(
                apiRoute: route,
                route: built.route,
                coordinatesAreSurveyed: built.coordinatesAreSurveyed,
                topology: list.meta?.topology?.kind ?? "linear"
            )
            liveStops = .loaded(loaded)
            // Boarding-first: both ends already chosen and confirmed on the live list, so go on.
            if let boarding = fixedBoarding(on: loaded), let destination = fixedDestination(on: loaded) {
                catalogBoarding = nil
                chooseLiveStops(boarding: boarding, destination: destination, on: loaded)
            } else {
                catalogBoarding = nil
            }
        } catch {
            guard case let .loading(current) = liveStops, current.routeId == route.routeId else { return }
            liveStops = .failed(route, Self.failure(error))
        }
    }

    /// Boarding and destination chosen on a real stop list: the server session starts here.
    func chooseLiveStops(boarding: RouteStop, destination: RouteStop, on stops: LiveRouteStops) {
        guard boarding.sequence < destination.sequence else { return }
        var chosen = RideDraft(
            live: stops.route,
            cityCode: TapsoAPIClient.jejuCityCode,
            boarding: boarding,
            destination: destination,
            coordinatesAreSurveyed: stops.coordinatesAreSurveyed
        )
        attachHandoffPlace(to: &chosen)
        draft = chosen
        path.append(.vehicleCheck)
        beginLiveVehicleCheck()
    }

    /// Leaving the vehicle check by any route (back, cancel, a new search) stops its polling.
    func pathDidChange(_ newPath: [SetupStep]) {
        if !newPath.contains(.mapImport), screenshotImport != .idle { cancelScreenshotImport() }
        if newPath.isEmpty { screenshotDestination = nil; screenshotDestinationRoute = nil; catalogDestination = nil }
        guard !newPath.contains(.vehicleCheck), activeRide == nil else { return }
        searchTask?.cancel()
        endLiveSetupSession()
    }

    /// A saved live journey starts from the server's current stop list, never a stored one.
    private func rideAgainLive(_ journey: SavedJourney) async {
        guard
            let cityCode = journey.cityCode,
            let boardingSequence = journey.boardingSequence,
            let destinationSequence = journey.destinationSequence
        else { return }
        let apiRoute = TransitAPIRoute(
            routeId: journey.routeID.rawValue,
            routeNumber: journey.routeNumber,
            startStopName: nil,
            endStopName: journey.headsign
        )
        liveFailure = nil
        openingRideAgainID = journey.id
        defer { openingRideAgainID = nil }
        do {
            let list = try await api.stops(routeID: apiRoute.routeId, cityCode: cityCode)
            let built = TransitRoute.live(apiRoute, stops: list.items)
            guard
                let boarding = built.route.routeStop(sequence: boardingSequence),
                let destination = built.route.routeStop(sequence: destinationSequence),
                boarding.stop.id == journey.boardingStopID,
                destination.stop.id == journey.destinationStopID
            else {
                // The route changed since this journey was saved: choose again.
                openLiveSearch()
                liveSavedJourneyChanged = true
                await searchLiveRoutes(number: journey.routeNumber)
                return
            }
            draft = RideDraft(
                live: built.route,
                cityCode: cityCode,
                boarding: boarding,
                destination: destination,
                coordinatesAreSurveyed: built.coordinatesAreSurveyed
            )
            path = [.vehicleCheck]
            beginLiveVehicleCheck()
        } catch {
            openLiveSearch()
            liveFailure = Self.failure(error)
        }
    }

    private func beginLiveVehicleCheck() {
        liveCheckStopped = false
        vehicleCheckReadAt = nil
        searchTask?.cancel()
        endLiveSetupSession()
        rejectedVehicles = []
        liveFailure = nil
        vehicleCheck = VehicleCheck.evaluate(proposals: [], hasSearched: false)
        resumeLiveVehicleCheck()
    }

    /// After polling stopped on a non-transient failure: read the same session again.
    func retryLiveVehicleCheck() {
        liveFailure = nil
        liveCheckStopped = false
        resumeLiveVehicleCheck()
    }

    /// Polls the setup session, creating it first if needed. The server ranks the
    /// buses; the rider confirms one. Nothing is selected here.
    private func resumeLiveVehicleCheck() {
        searchTask?.cancel()
        guard let draft, draft.isLive else { return }
        searchTask = Task { [weak self] in
            await self?.runLiveVehicleCheck(draft)
        }
    }

    private func runLiveVehicleCheck(_ draft: RideDraft) async {
        guard
            let cityCode = draft.cityCode,
            let boarding = draft.boardingSequence,
            let destination = draft.destinationSequence
        else { return }
        var failures = 0
        while !Task.isCancelled {
            let creating = liveSetupSession == nil
            var delay = Self.liveCheckInterval.timeInterval
            do {
                let snapshot: JourneySessionSnapshot
                if let existing = liveSetupSession {
                    snapshot = try await api.session(id: existing.id)
                } else {
                    let language = JourneyLanguage.current
                    snapshot = try await api.createSession(
                        routeID: draft.routeID.rawValue,
                        cityCode: cityCode,
                        boardingSequence: boarding,
                        destinationSequence: destination,
                        language: language
                    )
                    if !Task.isCancelled { liveSetupLanguage = language }
                }
                if Task.isCancelled {
                    // The rider left while this was in flight; a session nobody reads must not linger.
                    if liveSetupSession?.id != snapshot.id { endSessionInBackground(snapshot.id) }
                    return
                }
                failures = 0
                liveSetupSession = snapshot
                liveRouteNeverObserved = LiveSessionInterpreter.liveNeverObserved(snapshot)
                liveFailure = nil
                vehicleCheckReadAt = Date()
                // Cards stay where the rider last saw them; only their positions change (U-12).
                vehicleCheck = LiveSessionInterpreter.vehicleCheck(for: snapshot, excluding: rejectedVehicles).keepingOrder(of: vehicleCheck)
                liveCheckStopped = false
            } catch is CancellationError {
                return
            } catch {
                guard !Task.isCancelled else { return }
                let failure = Self.failure(error)
                // A passing failure right after a good read keeps the list the rider is reading;
                // an older list is withdrawn so nobody confirms a bus from it.
                let keepsList = !creating && RideConnectionPolicy.keepsVehicleList(
                    lastReadAt: vehicleCheckReadAt, now: Date(), failureIsTransient: failure.isTransient
                )
                if !keepsList {
                    liveFailure = failure
                    vehicleCheck = VehicleCheck.evaluate(proposals: [], hasSearched: false)
                }
                if failure == .sessionExpired || failure == .sessionNotFound {
                    liveSetupSession = nil
                    liveRouteNeverObserved = false
                }
                // A lost create response may still have created a ride. Only a rider retries it.
                if creating || !failure.isTransient {
                    // Polling ends here; the screen offers the retry and stops saying it is looking.
                    liveCheckStopped = true
                    return
                }
                failures += 1
                delay = max(delay, RideReadScheduler.backoff(failures: failures, jitter: .random(in: 0...1)),
                            (error as? TransitRetryHint)?.seconds ?? 0)
            }
            try? await Task.sleep(for: .seconds(delay))
        }
    }

    private func confirmLiveVehicle(_ proposal: VehicleProposal) async {
        guard
            activeRide == nil,
            let draft,
            let route = draft.route,
            let boarding = draft.boardingRouteStop,
            let destination = draft.destinationRouteStop,
            let cityCode = draft.cityCode,
            let setup = liveSetupSession, confirmingSetupID != setup.id
        else { return }
        confirmingSetupID = setup.id
        defer { if confirmingSetupID == setup.id { confirmingSetupID = nil } }
        searchTask?.cancel()
        liveFailure = nil
        let snapshot: JourneySessionSnapshot
        do {
            snapshot = try await api.confirm(sessionID: setup.id, vehicleID: proposal.vehicleID.rawValue)
        } catch {
            guard !Task.isCancelled, liveSetupSession?.id == setup.id, activeRide == nil else { return }
            // The bus may have left the feed, or the network dropped: say so and keep checking.
            liveFailure = Self.failure(error)
            resumeLiveVehicleCheck()
            return
        }
        guard !Task.isCancelled, liveSetupSession?.id == setup.id, activeRide == nil else { return }
        guard snapshot.id == setup.id, snapshot.routeId == draft.routeID.rawValue,
              snapshot.cityCode == cityCode, snapshot.boardingStop.sequence == boarding.sequence,
              snapshot.destinationStop.sequence == destination.sequence,
              snapshot.selectedVehicleId == proposal.vehicleID.rawValue else {
            liveFailure = .unexpectedResponse
            vehicleCheck = VehicleCheck.evaluate(proposals: [], hasSearched: false)
            return
        }
        let formatter = ISO8601DateFormatter.tapsoEvidence
        let expiresAt = snapshot.expiresAt.flatMap { formatter.date(from: $0) }.flatMap { end in
            snapshot.updatedAt.flatMap { formatter.date(from: $0) }.map { Date().addingTimeInterval(end.timeIntervalSince($0)) }
        }
        let capabilities = await api.rideCapabilities()
        guard !Task.isCancelled, liveSetupSession?.id == setup.id, activeRide == nil else { return }
        // The setup session is now the ride's session; it must not be ended as setup.
        liveSetupSession = nil
        liveRouteNeverObserved = false
        vehicleCheck = VehicleCheck.evaluate(proposals: vehicleCheck.proposals, hasSearched: true, confirmed: proposal.vehicleID)

        // The hybrid rollout switch is read once, here, and travels with the ride.
        let hybridForThisRide = hybridLaunchArgument || capabilities.hybrid
        hybridTrackingEnabled = hybridForThisRide

        let now = Date()
        var session = RideSession(plan: draft.plan, startedAt: now, state: .vehicleConfirmationRequired)
        session.confirm(vehicleID: proposal.vehicleID)
        activeRide = ActiveRide(
            session: session,
            draft: draft,
            plate: proposal.maskedPlate,
            scenario: .smooth,
            beatIndex: -1,
            clock: now,
            isOffline: false,
            freshnessOverride: nil,
            lastObservedAt: now,
            alertedMilestones: [],
            live: LiveRideState(
                sessionID: snapshot.id,
                vehicleID: proposal.vehicleID.rawValue,
                signal: LiveSessionInterpreter.rideSignal(for: snapshot),
                currentStopSequence: LiveSessionInterpreter.currentStopSequence(for: snapshot),
                endedByServer: false,
                hybridTracking: hybridForThisRide,
                expiresAt: expiresAt
            ),
            language: liveSetupLanguage
        )
        outcome = nil
        resumedAfterRelaunch = false
        lastMoment = activeRide?.guidance.moment
        // A short ride can open at a milestone; the rider is looking at it, so it counts as signalled.
        if let milestone = activeRide?.guidance.milestone {
            activeRide?.alertedMilestones = [milestone]
        }
        store.saveActiveRide(activeRide)

        library.recordRide(
            SavedJourney(liveRoute: route, cityCode: cityCode, boarding: boarding, destination: destination, at: now),
            at: now
        )
        store.saveLibrary(library)
        if draft.finalPlace != nil { sharedPlace = nil }
        path = []

        appliedEvidence = nil
        consecutiveReadFailures = 0
        consecutiveOfflineFailures = 0
        await startLiveActivity(resolvedPush: capabilities.push)
        guard activeRide?.live?.sessionID == setup.id else { return }
        // The confirmation answered with a fresh session; a Hybrid ride still reads now to take its first device sample.
        beginLivePolling(readNow: hybridTrackingEnabled)
    }

    /// Starts the ride's one polling loop, replacing any earlier one. Reads run at
    /// `LivePollingPolicy`'s interval measured start to start (`RideReadScheduler`), one at a
    /// time; a refresh asked for meanwhile runs right after. In the background the loop reads
    /// only while `RideKeepAlive` keeps TAPSO running; otherwise iOS suspends it and the Live
    /// Activity goes stale at its stale date, and the return to the app reads at once.
    private func beginLivePolling(readNow: Bool) {
        let previous = livePollingTask
        previous?.cancel()
        guard let live = activeRide?.live, !live.endedByServer else { return }
        let sessionID = live.sessionID
        recoveryStartedAt = nil
        readScheduler = RideReadScheduler(continuingFrom: readScheduler.generation)
        if readNow {
            readScheduler.request(.resume)
        } else {
            // The answer that started the ride is the first read.
            _ = readScheduler.begin(now: RideMonotonicClock.now)
            readScheduler.finish()
        }
        networkMonitor.onRestored = { [weak self] in self?.requestRideRefresh(.networkRestored) }
        networkMonitor.start()
        livePollingLoopID += 1
        let loopID = livePollingLoopID
        livePollingRunning = true
        livePollingTask = Task { [weak self] in
            await previous?.value
            defer {
                if self?.livePollingLoopID == loopID {
                    self?.livePollingRunning = false
                    self?.answerRefreshWaiters()
                }
            }
            while !Task.isCancelled {
                guard let self else { return }
                self.ageSilentRide()
                let interval = self.livePollingInterval().timeInterval
                let delay = self.readScheduler.delay(now: RideMonotonicClock.now, interval: interval)
                if delay > 0 {
                    await self.pollWaker.sleep(seconds: min(delay, 10))
                    // Woken early by a refresh request, or the delay passed: decide again.
                    continue
                }
                guard !Task.isCancelled else { return }
                // In the background only while the rider asked TAPSO to keep going (`RideKeepAlive`).
                guard self.rideInForeground || self.readsInBackground else {
                    await self.pollWaker.sleep(seconds: interval)
                    continue
                }
                let (trigger, generation) = self.readScheduler.begin(now: RideMonotonicClock.now)
                self.trace("poll_start", detail: "trigger=\(trigger.rawValue) gen=\(generation) net=\(self.networkMonitor.context.rawValue)")
                let keepGoing: Bool
                if self.hybridTrackingEnabled {
                    await self.reconcileRidePosition(manual: trigger == .manual, generation: generation)
                    keepGoing = self.activeRide?.live?.endedByServer == false
                } else {
                    keepGoing = await self.refreshLiveRide(sessionID: sessionID, generation: generation)
                }
                guard !Task.isCancelled, self.livePollingLoopID == loopID else { return }
                self.readScheduler.finish()
                self.answerRefreshWaiters(through: generation)
                if !keepGoing { break }
            }
        }
    }

    private func stopLivePolling() {
        livePollingTask?.cancel()
        livePollingLoopID += 1
        livePollingRunning = false
        networkMonitor.stop()
        networkMonitor.onRestored = nil
        pollWaker.wake()
        answerRefreshWaiters()
    }

    private func finishWaiter(_ id: UUID) {
        refreshWaiters.removeValue(forKey: id)?.completion.resume()
        isRecheckingPosition = !refreshWaiters.isEmpty
    }

    private func answerRefreshWaiters(through generation: Int = .max) {
        let ready = refreshWaiters.filter { $0.value.generation <= generation }
        for id in ready.keys { finishWaiter(id) }
    }

    /// Asks the polling loop for a read now (or right after the one in flight), restarting
    /// the loop if it has ended while the ride is still tracked.
    @discardableResult
    private func requestRideRefresh(_ trigger: RideReadScheduler.Trigger) -> RideReadScheduler.RequestOutcome? {
        guard let live = activeRide?.live, !live.endedByServer else { return nil }
        let outcome = readScheduler.request(trigger)
        trace("refresh_requested", detail: "trigger=\(trigger.rawValue) outcome=\(outcome.rawValue)")
        if livePollingRunning {
            pollWaker.wake()
        } else {
            beginLivePolling(readNow: true)
        }
        return outcome
    }

    /// The product watchdog: silence ages what the ride shows, whatever stopped the answers.
    /// A ride whose last evidence is older than `RideConnectionPolicy.freshness` allows is
    /// never drawn as current, even when no read has failed (a read that never ran fails nothing).
    private func ageSilentRide(now: Date = Date()) {
        guard var ride = activeRide, let live = ride.live, !live.endedByServer, ride.hybridPosition == nil else { return }
        let aged = RideConnectionPolicy.freshness.classify(observedAt: ride.lastObservedAt, relativeTo: now)
        guard aged != .fresh, aged != ride.freshnessOverride else { return }
        let before = ride.guidance
        ride.freshnessOverride = aged
        activeRide = ride
        trace("stale_transition", detail: "freshness=\(aged.rawValue)")
        if ride.guidance != before {
            Task { await self.rideDidChange() }
        }
    }

    /// The next read's interval from the ride's trust and count (`LivePollingPolicy`).
    private func livePollingInterval() -> Duration {
        guard let guidance = activeRide?.guidance else { return LivePollingPolicy.farInterval }
        let now = Date()
        if guidance.trust == .rechecking {
            if recoveryStartedAt == nil { recoveryStartedAt = now }
        } else {
            recoveryStartedAt = nil
        }
        let elapsed = recoveryStartedAt.map { Duration.seconds(now.timeIntervalSince($0)) }
        return LivePollingPolicy.interval(trust: guidance.trust, remainingStops: activeRide?.signal.remainingStops ?? -1, recoveryElapsed: elapsed)
    }

    func rideSceneChanged(isActive: Bool) async {
        rideInForeground = isActive
        trace("lifecycle", detail: isActive ? "active" : "inactive")
        guard isLiveRide else { return }
        if isActive {
            // Back in the app: read now instead of waiting out the rest of an old sleep.
            requestRideRefresh(.foreground)
        } else if hybridTrackingEnabled {
            locationSampler.stop()
            retainedDeviceSample = nil
        }
    }

    /// The rider's refresh. Never dropped: with a read in flight it is queued and runs right
    /// after; repeated taps join the same queued read. Returns when a read that began after
    /// the tap has ended, so a pull-to-refresh spinner means what it shows.
    func recheckRidePosition() async {
        guard let outcome = requestRideRefresh(.manual) else { return }
        isRecheckingPosition = true
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        trace("recheck", detail: outcome.rawValue)
        let id = UUID()
        let deadline = Task {
            do { try await Task.sleep(for: .seconds(25)) } catch { return }
            finishWaiter(id)
        }
        defer { deadline.cancel() }
        await withTaskCancellationHandler {
            await withCheckedContinuation { completion in
                if Task.isCancelled {
                    completion.resume()
                    isRecheckingPosition = !refreshWaiters.isEmpty
                } else {
                    refreshWaiters[id] = (readScheduler.generation + 1, completion)
                }
            }
        } onCancel: {
            Task { @MainActor in self.finishWaiter(id) }
        }
    }

    #if DEBUG || TAPSO_FIELD_TOOLS
    /// Field validation in Debug and Beta builds (`LIVE_RIDE_RELIABILITY_HOME_V3.md` §9): the tester marks the
    /// moment the bus physically passes a stop, so the trace can separate provider, server,
    /// app and Live Activity lateness.
    func markPhysicalStopPassage() {
        trace("ground_truth_stop", detail: "remainingShown=\(activeRide?.signal.remainingStops ?? -1)")
        UIImpactFeedbackGenerator(style: .rigid).impactOccurred()
    }
    #endif

    private func resetHybridTracking() {
        locationSampler.stop()
        hybridEngine = nil
        hybridSessionID = nil
        retainedDeviceSample = nil
        hybridDiagnosticLines = []
        #if DEBUG || TAPSO_FIELD_TOOLS
        rideTrace.reset()
        #endif
        hybridPermissionRequested = false
        appliedEvidence = nil
        consecutiveReadFailures = 0
        consecutiveOfflineFailures = 0
    }

    /// One official read, evaluated by the hybrid engine. Only device sampling needs the ride on
    /// screen: in the background (`RideKeepAlive`) the read still happens and the engine sees no
    /// device evidence, so the Live Activity keeps following official progress. `generation` is the
    /// poll loop's read generation; an answer older than the one the ride shows is not applied.
    private func reconcileRidePosition(manual: Bool, generation: Int) async {
        guard !readInFlight, let ride = activeRide, let live = ride.live,
              !live.endedByServer, let route = ride.draft.route,
              let destination = ride.draft.destinationRouteStop?.sequence else { return }
        readInFlight = true
        defer { readInFlight = false }
        let sessionID = live.sessionID
        let boardingSequence = ride.draft.boardingRouteStop?.sequence
        if hybridSessionID != sessionID {
            // The boarding anchor is the draft's exact pole on this variant, read from the same route.
            hybridEngine = HybridPositionEngine(vehicleID: live.vehicleID, route: route,
                destinationSequence: destination, surveyed: ride.draft.coordinatesAreSurveyed == true,
                boardingSequence: boardingSequence)
            hybridSessionID = sessionID
            retainedDeviceSample = nil
            locationSampler.resetThrottle()
        }
        let samplingMode = LocationSamplingPolicy.rideMode(
            remainingStops: ride.signal.remainingStops, hybridState: ride.hybridPosition?.state, manual: manual,
            officialSequence: live.currentStopSequence, boardingSequence: boardingSequence)
        let sampling = RideDeviceEvidencePolicy.maySample(foreground: rideInForeground)
        let requestPermission = sampling && !hybridPermissionRequested
        if sampling { hybridPermissionRequested = true }
        async let sample = rideSample(samplingMode, requestPermission: requestPermission, enabled: sampling)
        var snapshot: JourneySessionSnapshot?
        var failure: TransitAPIFailure?
        let requestedAt = Date()
        do { snapshot = try await api.session(id: sessionID) }
        catch is CancellationError {
            // End the window now rather than wait it out with `readInFlight` held.
            if sampling { locationSampler.stop() }
            return
        }
        catch {
            guard !Task.isCancelled, activeRide?.live?.sessionID == sessionID else { return }
            failure = Self.failure(error)
            applyRetryFloor(error)
        }
        let receivedAt = Date()
        let sampleOutcome = await sample
        guard !Task.isCancelled else { return }
        ridePrecision = locationSampler.permission
        guard var current = activeRide, current.live?.sessionID == sessionID else { return }
        // Decided after the awaits: a scene that went inactive meanwhile keeps no fix, and without
        // Precise Location no earlier precise fix may linger as evidence either.
        retainedDeviceSample = RideDeviceEvidencePolicy.retained(
            previous: retainedDeviceSample, outcome: sampleOutcome,
            permission: ridePrecision, foreground: rideInForeground)
        var evidenceAt: Date?
        if let answered = snapshot, !Self.matches(answered, ride: current, verifyVehicle: false) {
            snapshot = nil
            failure = .unexpectedResponse
            applyRetryFloor(TransitAPIFailure.unexpectedResponse)
        }
        if let answered = snapshot {
            readScheduler.clearRetry()
            evidenceAt = Self.evidenceAt(of: answered, receivedAt: receivedAt)
            let stamp = Self.stamp(for: answered, generation: generation, evidenceAt: evidenceAt)
            if RideEvidenceOrder.accepts(stamp, over: appliedEvidence) {
                appliedEvidence = RideEvidenceOrder.watermark(stamp, over: appliedEvidence)
                if evidenceAt != nil { evidenceAt = appliedEvidence?.evidenceAt }
            } else {
                // Older than what the ride shows: the engine sees no official answer this round.
                trace("poll_out_of_order", snapshot: answered, detail: "gen=\(generation)")
                snapshot = nil
                evidenceAt = nil
            }
        }
        if let failure {
            consecutiveReadFailures += 1
            if RideReadFailurePolicy.action(for: failure, consecutiveFailures: consecutiveReadFailures) == .endSession {
                current.live?.endedByServer = true
            }
        } else {
            consecutiveReadFailures = 0
        consecutiveOfflineFailures = 0
        }
        if let snapshot {
            current.live?.signal = LiveSessionInterpreter.rideSignal(for: snapshot)
            let placedBefore = current.live?.betweenStops
            current.live?.betweenStops = RideBetweenStops.after(snapshot.progress, previous: placedBefore)
            if let sequence = snapshot.progress?.currentStopSequence { current.live?.currentStopSequence = sequence }
        }
        let usableOfficial = snapshot?.progress?.source != "retained_last_known" ? snapshot.map { LiveSessionInterpreter.rideSignal(for: $0) } : nil
        let snapshotMatchesRide = snapshot.map {
            $0.id == sessionID && $0.routeId == current.draft.routeID.rawValue
                && $0.destinationStop.sequence == destination
                && $0.cityCode == current.draft.cityCode
        } ?? true
        let result = hybridEngine?.evaluate(official: usableOfficial, sequence: snapshot?.progress?.currentStopSequence,
            evidenceAt: evidenceAt, selectedVehicleID: !snapshotMatchesRide || (snapshot != nil && snapshot?.progress == nil) || snapshot?.trackingIntegrity != nil ? nil : (snapshot == nil ? live.vehicleID : snapshot?.selectedVehicleId),
            device: retainedDeviceSample, now: Date())
        current.hybridPosition = result
        current.isOffline = false // Connectivity alone is not passenger reliability.
        current.freshnessOverride = nil
        // The time the bus was last observed, not when the engine re-evaluated it: a failed or
        // out-of-order read leaves it where it was.
        if let evidenceAt { current.lastObservedAt = evidenceAt }
        activeRide = current
        liveFailure = current.live?.endedByServer == true ? failure : nil
        traceReadTiming(requestedAt: requestedAt, receivedAt: receivedAt, evidenceAt: evidenceAt, failure: failure)
        #if DEBUG || TAPSO_FIELD_TOOLS
        if let result {
            let deviceAge = retainedDeviceSample.map { Int(Date().timeIntervalSince($0.timestamp) / 5) * 5 } ?? -1
            let accuracy = retainedDeviceSample.map { Int($0.accuracy / 10) * 10 } ?? -1
            let officialAge = evidenceAt.map { Int(Date().timeIntervalSince($0) / 5) * 5 } ?? -1
            let sampled: String = switch sampleOutcome {
            case .fix: "fix"
            case .unavailable(let reason): reason.rawValue
            case nil: "background"
            }
            let line = "\(Int(result.evaluatedAt.timeIntervalSince1970)) mode=\(samplingMode.rawValue) sample=\(sampled) route=\(route.number) variant=\(route.id.rawValue) direction=\(route.direction.rawValue) vehicle=\(current.plate) state=\(result.state.rawValue) source=\(result.source) category=\(result.confidenceCategory) confidence=\(Int(result.confidence * 100)) reason=\(result.reason) route100m=\(result.routeDistanceBucket ?? -1) stop=\(result.currentStopSequence ?? -1) remaining=\(result.remainingStops) officialAge5s=\(officialAge) gpsAge5s=\(deviceAge) accuracy10m=\(accuracy) legacy=\(current.live?.signal.freshness.rawValue ?? "unknown") legacyRemaining=\(current.live?.signal.remainingStops ?? -1) officialSequence=\(snapshot?.progress?.currentStopSequence ?? -1)"
            hybridDiagnosticLines.append(line)
            if hybridDiagnosticLines.count > 200 { hybridDiagnosticLines.removeFirst(hybridDiagnosticLines.count - 200) }
        }
        trace(failure == nil ? "hybrid" : "poll_failed", snapshot: snapshot, detail: failure?.name ?? "\(result?.source ?? "-") \(result?.reason ?? "-") mode=\(samplingMode.rawValue)")
        #endif
        store.saveActiveRide(activeRide)
        await rideDidChange()
    }

    /// A ride sample, or none while the ride is in the background.
    private func rideSample(_ mode: LocationSamplingMode, requestPermission: Bool, enabled: Bool) async -> LocationSampleOutcome? {
        guard enabled else { return nil }
        return await locationSampler.sample(mode, requestPermission: requestPermission)
    }

    /// Records one trace event for the active live ride (Debug and Beta builds; a no-op in Release).
    private func trace(_ event: String, snapshot: JourneySessionSnapshot? = nil, milestone: RideMilestone? = nil, detail: String? = nil) {
        #if DEBUG || TAPSO_FIELD_TOOLS
        guard let ride = activeRide, let live = ride.live, let route = ride.draft.route else { return }
        let guidance = ride.guidance
        rideTrace.record(RideTraceEvent(
            at: Date(),
            build: TapsoBuild.identity().line,
            event: event,
            route: route.number,
            variant: route.id.rawValue,
            vehicle: ride.plate,
            providerSequence: snapshot?.progress?.currentStopSequence ?? live.currentStopSequence,
            sessionState: snapshot?.state,
            serverTrust: snapshot?.reliability?.trust,
            moment: guidance.moment.rawValue,
            trust: guidance.trust.rawValue,
            remainingStops: ride.signal.remainingStops,
            hybridState: ride.hybridPosition?.state.rawValue,
            gpsAccuracyBucket: retainedDeviceSample.map { Int($0.accuracy / 10) * 10 },
            lifecycle: rideInForeground ? "foreground" : "background",
            milestone: milestone?.rawValue,
            detail: detail
        ))
        #endif
    }

    /// One session read during the ride. False when polling should stop.
    private func refreshLiveRide(sessionID: String, generation: Int) async -> Bool {
        guard !readInFlight else { return true }
        readInFlight = true
        defer { readInFlight = false }
        let requestedAt = Date()
        do {
            let snapshot = try await api.session(id: sessionID)
            let receivedAt = Date()
            guard !Task.isCancelled, var ride = activeRide, ride.live?.sessionID == sessionID else { return false }
            guard Self.matches(snapshot, ride: ride) else { throw TransitAPIFailure.unexpectedResponse }
            readScheduler.clearRetry()
            consecutiveOfflineFailures = 0
            let evidenceAt = Self.evidenceAt(of: snapshot, receivedAt: receivedAt)
            let stamp = Self.stamp(for: snapshot, generation: generation, evidenceAt: evidenceAt)
            consecutiveReadFailures = 0
        consecutiveOfflineFailures = 0
            guard RideEvidenceOrder.accepts(stamp, over: appliedEvidence) else {
                // An answer older than what the ride shows never rolls it back.
                trace("poll_out_of_order", snapshot: snapshot, detail: "gen=\(generation)")
                return true
            }
            appliedEvidence = RideEvidenceOrder.watermark(stamp, over: appliedEvidence)
            ride.live?.signal = LiveSessionInterpreter.rideSignal(for: snapshot)
            if let sequence = LiveSessionInterpreter.currentStopSequence(for: snapshot) {
                ride.live?.currentStopSequence = sequence
            }
            ride.isOffline = false
            if evidenceAt != nil { ride.lastObservedAt = appliedEvidence?.evidenceAt }
            // Retained evidence keeps its age: a re-read does not make an old row fresh.
            let age = RideConnectionPolicy.freshness.classify(observedAt: ride.lastObservedAt, relativeTo: receivedAt)
            ride.freshnessOverride = age == .fresh ? nil : age
            activeRide = ride
            liveFailure = nil
            trace("poll", snapshot: snapshot)
            traceReadTiming(requestedAt: requestedAt, receivedAt: receivedAt, evidenceAt: evidenceAt, failure: nil)
        } catch is CancellationError {
            return false
        } catch {
            guard !Task.isCancelled, var ride = activeRide, ride.live?.sessionID == sessionID else { return false }
            let failure = Self.failure(error)
            applyRetryFloor(error)
            consecutiveReadFailures += 1
            let action = RideReadFailurePolicy.action(for: failure, consecutiveFailures: consecutiveReadFailures)
            // A store hiccup being retried mid-ride reads as a passing server problem ("잠시 후 다시
            // 확인할게요"), not as setup copy that asks the rider to start again. The trace keeps the real one.
            liveFailure = action == .retry && !failure.isTransient ? .server : failure
            trace("poll_failed", detail: "\(failure.name) consecutive=\(consecutiveReadFailures) action=\(action.rawValue) net=\(networkMonitor.context.rawValue)")
            traceReadTiming(requestedAt: requestedAt, receivedAt: Date(), evidenceAt: nil, failure: failure)
            if action == .endSession {
                ride.live?.endedByServer = true
            } else {
                // Keep the last confirmed progress; silence ages it and never makes it fresher.
                // One dropped request on a moving bus is not "연결 끊김": the phone says so itself,
                // or a second read fails the same way, before the ride does.
                consecutiveOfflineFailures = failure == .offline ? consecutiveOfflineFailures + 1 : 0
                if RideConnectionPolicy.showsOffline(
                    consecutiveOfflineFailures: consecutiveOfflineFailures,
                    pathUnsatisfied: networkMonitor.context == .unsatisfied
                ) { ride.isOffline = true }
                ride.freshnessOverride = RideConnectionPolicy.freshness.classify(
                    observedAt: ride.lastObservedAt,
                    relativeTo: Date()
                )
            }
            activeRide = ride
        }
        store.saveActiveRide(activeRide)
        await rideDidChange()
        return !(activeRide?.live?.endedByServer ?? true)
    }

    private func applyRetryFloor(_ error: Error) {
        readScheduler.deferRetry(now: RideMonotonicClock.now, consecutiveFailures: consecutiveReadFailures + 1,
                                 retryAfter: (error as? TransitRetryHint)?.seconds, jitter: .random(in: 0...1))
    }

    private static func matches(_ snapshot: JourneySessionSnapshot, ride: ActiveRide, verifyVehicle: Bool = true) -> Bool {
        guard let live = ride.live else { return false }
        return snapshot.id == live.sessionID && snapshot.routeId == ride.draft.routeID.rawValue
            && snapshot.cityCode == ride.draft.cityCode
            && snapshot.boardingStop.sequence == ride.draft.boardingSequence
            && snapshot.destinationStop.sequence == ride.draft.destinationSequence
            && (!verifyVehicle || snapshot.selectedVehicleId == live.vehicleID || (snapshot.selectedVehicleId == nil && snapshot.progress == nil))
    }

    /// The answer's evidence time on the phone's clock (`RideEvidenceClock`).
    private static func stamp(for snapshot: JourneySessionSnapshot, generation: Int, evidenceAt: Date?) -> RideEvidenceOrder.Stamp {
        let instant = evidenceAt == nil ? nil : snapshot.progress?.evidenceAt.flatMap { ISO8601DateFormatter.tapsoEvidence.date(from: $0) }
        return .init(generation: generation, evidenceAt: evidenceAt, serverEvidenceAt: instant)
    }

    private static func evidenceAt(of snapshot: JourneySessionSnapshot, receivedAt: Date) -> Date? {
        let formatter = ISO8601DateFormatter.tapsoEvidence
        return RideEvidenceClock.evidenceAt(
            serverEvidenceAt: snapshot.progress?.evidenceAt.flatMap { formatter.date(from: $0) },
            serverEvaluatedAt: snapshot.updatedAt.flatMap { formatter.date(from: $0) },
            receivedAt: receivedAt
        )
    }

    /// Request duration and evidence age, bucketed (`RideTrace`): which part of the chain was late.
    private func traceReadTiming(requestedAt: Date, receivedAt: Date, evidenceAt: Date?, failure: TransitAPIFailure?) {
        #if DEBUG || TAPSO_FIELD_TOOLS
        let durationMs = Int(receivedAt.timeIntervalSince(requestedAt) * 1000) / 250 * 250
        let evidenceAge = evidenceAt.map { String(Int(receivedAt.timeIntervalSince($0)) / 5 * 5) } ?? "-"
        trace("read_timing", detail: "request250ms=\(durationMs) evidenceAge5s=\(evidenceAge) failure=\(failure?.name ?? "-") net=\(networkMonitor.context.rawValue)")
        #endif
    }

    private func endLiveSetupSession() {
        if let id = liveSetupSession?.id { endSessionInBackground(id) }
        liveSetupSession = nil
        liveRouteNeverObserved = false
    }

    private func endLiveRideSession(_ ride: ActiveRide) {
        guard let live = ride.live, !live.endedByServer else { return }
        let api = self.api
        let id = live.sessionID
        Task {
            try? await api.endSession(id: id)
        }
    }

    /// Best effort: a session nobody ends expires on the server after four hours without polling.
    /// A setup session that became the ride's session is never ended from setup.
    private func endSessionInBackground(_ id: String) {
        guard activeRide?.live?.sessionID != id else { return }
        let api = self.api
        Task {
            try? await api.endSession(id: id)
        }
    }

    private static func failure(_ error: Error) -> TransitAPIFailure {
        (error as? TransitRetryHint)?.failure ?? (error as? TransitAPIFailure) ?? .server
    }

    // MARK: Private

    @discardableResult
    private func applyNextBeat() -> Bool {
        guard var ride = activeRide, let route = ride.draft.route, ride.hasMoreBeats else { return false }
        ride.beatIndex += 1
        switch ride.beats[ride.beatIndex] {
        case let .observe(sequence):
            ride.clock = ride.clock.addingTimeInterval(20)
            ride.freshnessOverride = nil
            ride.lastObservedAt = Date()
            if let vehicle = ride.session.matchedVehicleID,
               let observation = DemoCatalog.observation(route: route, vehicleID: vehicle, stopSequence: sequence, at: ride.clock) {
                _ = ride.session.apply(observation: observation, route: route, now: ride.clock)
            }
        case let .silence(seconds):
            ride.clock = ride.clock.addingTimeInterval(seconds)
            ride.freshnessOverride = FreshnessPolicy.conservativeDefault.classify(
                observedAt: ride.session.latestObservation?.timestamp,
                relativeTo: ride.clock
            )
        case .vehicleMissing:
            ride.session.markVehicleLost()
        case let .connectivity(online):
            ride.isOffline = !online
        }
        activeRide = ride
        store.saveActiveRide(ride)
        return true
    }

    private func rideDidChange() async {
        guard var ride = activeRide else { return }
        let guidance = ride.guidance
        // A milestone signals once per ride: nextStop → delayed → nextStop does not buzz or alert twice.
        var newMilestone: RideMilestone?
        if let milestone = guidance.milestone, !(ride.alertedMilestones ?? []).contains(milestone) {
            newMilestone = milestone
            ride.alertedMilestones = (ride.alertedMilestones ?? []).union([milestone])
            activeRide = ride
            store.saveActiveRide(ride)
        }
        if guidance.moment != lastMoment {
            lastMoment = guidance.moment
            if guidance.milestone == nil || newMilestone != nil {
                RideFeedback.play(guidance.haptic)
            }
            RideFeedback.announce(guidance, exitStopName: passedStopAdvice?.exitStop?.stop.name)
            trace(newMilestone == nil ? "guidance" : "milestone", milestone: newMilestone)
        }
        if let state = contentState() {
            await liveActivity?.update(state: state, alerting: newMilestone)
            trace("live_activity", milestone: newMilestone, detail: "freshness=\(state.freshness.rawValue) phase=\(state.phase.rawValue)")
        }
    }

    private func beginPlayback() {
        demoPlaybackTask?.cancel()
        guard let interval = speed.interval else { return }
        demoPlaybackTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: interval)
                guard !Task.isCancelled, let self, self.canAdvanceDemo else { return }
                await self.advanceDemo()
            }
        }
    }

    // MARK: Beta feedback

    /// What a tester may attach, with consent: the build identity and the ride's privacy-scrubbed
    /// trace (`RideTrace`, Debug and Beta builds only). Never a location history.
    func feedbackDiagnostics() -> String {
        var parts = [TapsoBuild.identity().line]
        #if DEBUG || TAPSO_FIELD_TOOLS
        if !rideTrace.events.isEmpty { parts.append(rideTrace.text) }
        #endif
        return parts.joined(separator: "\n")
    }

    /// The server's receipt, or `nil` when the report was not confirmed as kept.
    func sendFeedback(_ report: FeedbackReport) async -> FeedbackReceipt? {
        do {
            return try await api.sendFeedback(report)
        } catch {
            return nil
        }
    }

    private func startLiveActivity(resolvedPush: Bool? = nil) async {
        guard let liveActivity, let ride = activeRide, let route = ride.draft.route, let state = contentState() else { return }
        let attributes = TapsoActivityAttributes(
            routeNumber: route.number,
            routeID: route.id.rawValue,
            boardingStopName: ride.draft.boarding?.name ?? "",
            destinationName: ride.draft.destination?.name ?? "",
            totalStops: ride.draft.totalStops,
            vehiclePlate: ride.plate,
            language: ride.language ?? .current
        )
        // Only a live ride has a server session to push to; a demo ride never asks for a token.
        var push = false
        if ride.live != nil && !hybridTrackingEnabled {
            if let resolvedPush { push = resolvedPush } else { push = await api.liveActivityPushEnabled() }
        }
        guard activeRide?.live?.sessionID == ride.live?.sessionID, activeRide != nil else { return }
        do {
            try await liveActivity.start(attributes: attributes, state: state, push: push)
            liveActivityUnavailable = false
        } catch {
            liveActivityUnavailable = true
            return
        }
        registerPushTokens()
        updateKeepAlive()
    }

    /// Runs `RideKeepAlive` when the rider asked for it and nothing better keeps
    /// the Lock Screen current: a live ride, still on, with no push token and a
    /// Live Activity on screen. Called from the foreground (a start must be).
    func updateKeepAlive() {
        let wanted = rideKeepAlive.isEnabled && isLiveRide && activeRide?.live?.endedByServer == false
            && !liveActivityPushRegistered && !liveActivityUnavailable
        if wanted { rideKeepAlive.start() } else { rideKeepAlive.stop() }
    }

    func setRideKeepAlive(_ on: Bool) {
        rideKeepAlive.isEnabled = on
        keepAliveEnabled = on
        keepAliveDenied = false
        rideKeepAlive.onDenied = { [weak self] in
            guard let self else { return }
            self.rideKeepAlive.isEnabled = false
            self.keepAliveEnabled = false
            self.keepAliveDenied = true
        }
        updateKeepAlive()
    }

    /// Sends each push token of the live ride's activity to the server, rotations included. The
    /// server clears the token when the session ends; a failed registration leaves the activity
    /// updating from the app, as it does without push.
    private func registerPushTokens() {
        pushTokenTask?.cancel()
        liveActivityPushRegistered = false
        guard !hybridTrackingEnabled, let sessionID = activeRide?.live?.sessionID, let tokens = liveActivity?.pushTokens() else { return }
        let api = self.api
        pushTokenTask = Task {
            for await token in tokens {
                guard !Task.isCancelled else { return }
                let accepted = (try? await api.registerLiveActivityToken(sessionID: sessionID, token: token)) != nil
                if accepted {
                    self.liveActivityPushRegistered = true
                    // The server pushes now; the location service is no longer needed.
                    self.updateKeepAlive()
                }
            }
        }
    }

    func contentState() -> TapsoActivityAttributes.ContentState? {
        guard let ride = activeRide else { return nil }
        let signal = ride.signal
        // Past the stop, "next" is where to get off (`PassedStopRescue`), not a stop before the destination.
        let next = ride.guidance.moment == .passedDestination
            ? passedStopAdvice?.exitStop?.stop.name
            : upcomingStopNames.first
        return TapsoActivityAttributes.ContentState(
            phase: signal.phase,
            currentStopName: currentStopName,
            nextStopName: next,
            remainingStops: signal.remainingStops,
            freshness: signal.freshness,
            updatedAt: ride.lastUpdateAt,
            destinationPassed: signal.destinationPassed,
            isOffline: signal.isOffline,
            isEstimated: signal.isEstimated ?? false,
            trackingValidUntil: ride.hybridPosition?.validUntil,
            towardNextStop: ride.live?.betweenStops?.share
        )
    }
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
enum NearbyBoarding: Equatable {
    case idle
    case locating
    /// No permission or no fix: the screen says to search by name.
    case unavailable
    /// Only Approximate Location is allowed: nearby poles cannot be told apart.
    case approximateOnly
    case found([BoardingPlace])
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

private extension ISO8601DateFormatter {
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
