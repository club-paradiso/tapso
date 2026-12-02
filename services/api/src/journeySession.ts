import { createHash, randomUUID } from "node:crypto";
import type { MatchResult, PassageMemory, RankedCandidate, RiderState, RouteRequest, StopOnRoute, VehicleObservation } from "./domain.ts";
import { distanceMeters } from "./geo.ts";
import {
  DIRECTED_MATCHER_POLICY_V1,
  classifyRouteProgress,
  matchVehicleWithSourceFreshness,
  routeTopologyFacts,
  type PositionFacts,
} from "./matching.ts";
import {
  CONFIRMED_PROGRESSION_POLICY_V1,
  evaluateConfirmedProgression,
  type ConfirmedProgressionPolicy,
  type PendingPassage,
} from "./confirmedRideProgression.ts";
import {
  appendCadenceObservation,
  classifyTagoCadenceFreshness,
  evidenceTimeMs,
  recentlySeenVehicles,
  type SourceFreshnessEvidence,
  type SourceFreshnessState,
} from "./sourceFreshness.ts";
import { tokenFingerprint } from "./apns.ts";
import type { LiveActivityDelivery } from "./liveActivityContent.ts";
import { readinessRank, type ReadinessLevel } from "./matcherSafetyGate.ts";
import { DEMONSTRATED_MATCHING_READINESS } from "./matchingReadiness.ts";
import type { TransitProvider } from "./provider.ts";
import { shareTowardNextStop } from "./segmentPosition.ts";
import {
  JOURNEY_SESSION_SCHEMA_VERSION,
  MemoryJourneySessionStore,
  SessionStoreError,
  type JourneySessionStore,
  type LiveActivityPushToken,
  type StoredJourneySession,
  type VersionedJourneySession,
} from "./sessionStore.ts";

const DEFAULT_SESSION_TTL_MS = 4 * 60 * 60 * 1_000;
const DEFAULT_MAX_OBSERVATION_AGE_MS = 90_000;
const DEFAULT_MISSING_GRACE_MS = 75_000;
const DEFAULT_NEAR_STOP_RADIUS_METERS = 120;
/**
 * A single failed TAGO read is an ordinary event — the provider intermittently
 * answers without a `body` object, and `/operator/snapshot` has returned 502 in
 * production because of it. A session absorbs a bounded run of them as
 * `degraded` while keeping its last accepted progress, and then stops
 * absorbing: past this count the failure is reported to the caller rather than
 * dressed up as a healthy session. Persistent failure is never success.
 */
const DEFAULT_MAX_CONSECUTIVE_PROVIDER_FAILURES = 3;
/** The client's fresh window (`FreshnessPolicy.conservativeDefault`). */
const DEFAULT_PROVIDER_FAILURE_GRACE_MS = 30_000;

/**
 * What shows that a bus other than the selected one reached the boarding stop:
 * it was seen at the stop, seen crossing it, or seen for the first time already
 * past it when it could have been at it since the rider began waiting. These
 * are the matcher's session-memory reasons that a sighting raises. What memory
 * merely allows (a bus out of sight that could by now have reached the stop)
 * withholds a selection but never withdraws one: every short dropout of the
 * bus behind would otherwise undo it (finding F20).
 */
const ANOTHER_BUS_REACHED_THE_STOP: ReadonlySet<string> = new Set([
  "boarding_stop_reached_during_session",
  "vehicle_first_seen_past_boarding_stop",
]);

/** The standing reason a withdrawn selection leaves in the session's memory. */
const SELECTION_WITHDRAWN = "another_vehicle_reached_boarding_stop_first";

type MatchConfidence = "high" | "medium" | "low" | "unknown";

export type JourneySessionState =
  | "awaiting_match"
  | "confirmation_required"
  | "tracking"
  | "degraded"
  | "arrived"
  | "passed_destination"
  | "lost";

export type JourneyProgressPhase = "active" | "approaching" | "next_stop" | "arrived" | "passed_destination";
export type JourneyProgressSource = "provider_stop_sequence" | "near_stop_estimate" | "retained_last_known";

/**
 * What the `evidenceAt` instant actually is.
 *
 * `tapso_server_receipt` means the value is `receivedAt`: the moment TAPSO's
 * own server finished reading the provider snapshot. It is not, and must never
 * be presented as, the moment the provider observed the vehicle. TAGO publishes
 * no provider observation time at all, so every TAGO session reports this
 * value.
 */
export type EvidenceTimeKind = "provider_observation_timestamp" | "tapso_server_receipt";

export interface JourneyProgressView {
  currentStopSequence: number;
  currentStopId?: string;
  remainingStops: number;
  phase: JourneyProgressPhase;
  source: JourneyProgressSource;
  /**
   * Echoed straight from the provider record. For TAGO this is the epoch
   * sentinel `1970-01-01T00:00:00.000Z`, because TAGO exposes no observation
   * time. Read `evidenceAtIs` before attributing any meaning to a time here.
   */
  observedAt: string;
  /** The instant TAPSO ordered this evidence by. See `evidenceAtIs`. */
  evidenceAt?: string;
  evidenceAtIs?: EvidenceTimeKind;
  /**
   * Share (0…0.9, tenths) of the way from the current stop to the next that the
   * confirmed bus's GPS point had covered when TAPSO received it. Present only on a
   * confirmed ride, from the provider's stop order, when the point sits on the line
   * between the two stops (`segmentPosition.ts`). It places the marker between two
   * counts and never changes `remainingStops`.
   */
  towardNextStop?: number;
}

/**
 * The ranking the matcher would have acted on, published without acting on it.
 *
 * `shadow` is the default and the production posture: candidates are ranked and
 * cadence evidence is published, but `selectedVehicleId` is only ever set by an
 * explicit rider confirmation. Release gate `matcher-passive-safety-v4`
 * (`docs/validation/MATCHER_SAFETY_EVIDENCE_V4.md`) keeps it that way: the
 * configuration refuses automatic matching below `READY_FOR_BOUNDED_AUTOMATION`.
 */
export interface ShadowSelectionView {
  /** What the matcher concluded, had it been allowed to select. */
  status: "matched" | "ambiguous" | "unavailable";
  /** The vehicle automatic mode would have chosen. Never acted on in shadow. */
  wouldSelectVehicleId?: string;
  confidence: MatchConfidence;
  explanation: string;
}

/**
 * How the rider is asked which bus is theirs, decided by the readiness the
 * release gate has demonstrated and by nothing else (issue #80).
 *
 * `rider_identifies` (below `READY_FOR_CONFIRMATION_ASSISTED`): the rider is
 * shown the buses of this route variant the latest provider read placed where
 * they could still be boarded, nearest the stop first by stop count, and picks
 * the one whose plate they see. Nothing the matcher concluded reaches the list:
 * not its ranking, score, cadence verdict, passage memory or approach window.
 * The app never preselects or labels one of them as the likely bus.
 *
 * `matcher_suggestion` (`READY_FOR_CONFIRMATION_ASSISTED` and above): the
 * matcher's confirmation candidates (`candidates`) may be presented as a
 * suggestion. Only the rider's tap commits it.
 */
export type VehicleChoicePresentation = "rider_identifies" | "matcher_suggestion";

export interface RiderVisibleVehicle {
  vehicleId: string;
  /** Stops still to travel to the boarding stop by the provider's stop sequence; `0` is at the stop. Absent when unknown. */
  stopsAway?: number;
  /** Stops past the boarding stop, for a bus the rider may already be on. */
  stopsPast?: number;
}

export interface VehicleChoiceView {
  presentation: VehicleChoicePresentation;
  /** The demonstrated readiness the presentation was derived from. */
  readiness: ReadinessLevel;
  /** Raw positions from the latest provider read; see `riderVisibleVehicles`. */
  vehicles: RiderVisibleVehicle[];
}

/** The one rule the app and the server share: a suggestion needs confirmation-assisted readiness. */
export function vehicleChoicePresentation(level: ReadinessLevel): VehicleChoicePresentation {
  return readinessRank(level) >= readinessRank("READY_FOR_CONFIRMATION_ASSISTED") ? "matcher_suggestion" : "rider_identifies";
}

/** Enough for a busy variant; a longer list is a list nobody reads at a bus stop. */
export const RIDER_VISIBLE_VEHICLE_LIMIT = 8;

export type TrackingIntegrity =
  | "route_conflict"
  | "direction_conflict"
  | "backward_conflict"
  | "corrupt_sequence"
  | "topology_conflict"
  | "implausible_jump"
  | "destination_passage_unconfirmed";

/**
 * The ride's reliability, one dimension at a time, so that a client never has
 * to collapse them into a single "delayed" flag. The network dimension is the
 * client's own and is absent here.
 *
 * - `provider`: whether the provider read behind this view succeeded.
 * - `observation`: what the confirmed bus's latest row showed relative to the
 *   last accepted step. `unchanged` is a bus held at a stop, not a fault.
 * - `position`: whether `progress` is this read's position, the last accepted
 *   one, or nothing usable.
 * - `vehicle`: whether the identified bus is still being followed.
 * - `matcherCadence`: the automatic matcher's cadence verdict for the selected
 *   bus, published for diagnostics. On a rider-confirmed ride it is not the gate.
 * - `trust`: the rider-facing summary every surface may show without
 *   further interpretation.
 */
export interface RideReliabilityView {
  provider: "responding" | "temporarily_unavailable";
  observation: "changing" | "unchanged" | "unknown_timestamp" | "stale" | "conflicted";
  position: "official" | "last_known" | "unavailable";
  vehicle: "confirmed" | "rechecking" | "lost";
  matcherCadence?: SourceFreshnessState;
  trust: "live" | "rechecking" | "unavailable";
}

export interface JourneySessionView {
  trackingIntegrity?: TrackingIntegrity;
  id: string;
  routeId: string;
  cityCode: string;
  boardingStop: StopOnRoute;
  destinationStop: StopOnRoute;
  directionCode?: string;
  /** What the rider declared at session start; `waiting_at_stop` when they did not say. */
  riderState: RiderState;
  /** The journey language server-sent alerts use; `ko` when the client did not say. */
  language: JourneyLanguage;
  selectedVehicleId?: string;
  selectionMode?: "automatic" | "explicit";
  matchConfidence: MatchConfidence;
  state: JourneySessionState;
  progress?: JourneyProgressView;
  candidates?: RankedCandidate[];
  /**
   * Present before a bus is selected, whenever a provider read arrived: what
   * the rider may be shown, and how (`VehicleChoicePresentation`). Clients
   * build the vehicle step from this, never from `candidates` directly.
   */
  vehicleChoice?: VehicleChoiceView;
  explanation: string;
  /**
   * `shadow` until release gate `matcher-passive-safety-v4` demonstrates
   * `READY_FOR_BOUNDED_AUTOMATION` and an operator sets
   * `TRANSIT_AUTOMATIC_MATCHING_ENABLED=true`.
   */
  matchingMode: "shadow" | "automatic";
  /** Present in shadow mode whenever a ranking was computed but not acted on. */
  shadowSelection?: ShadowSelectionView;
  /**
   * Per-candidate server-observed cadence evidence, keyed by vehicle id. This
   * is a liveness surrogate built from repeated TAPSO receipts of changing
   * provider content. It carries no claim about provider observation time.
   */
  sourceFreshness?: Record<string, SourceFreshnessEvidence>;
  /**
   * Set when the most recent provider read failed. The session keeps its last
   * accepted progress and its cadence history; nothing is inferred from the
   * failure itself.
   */
  providerRead?: { state: "failed"; consecutiveFailures: number };
  /** Present once a bus is selected: the ride's reliability by dimension. See `RideReliabilityView`. */
  reliability?: RideReliabilityView;
  createdAt: string;
  updatedAt: string;
  expiresAt: string;
}

/**
 * A scheduler tick leaves alone a session read this recently: the app, or the
 * previous tick, is already keeping it current (`LIVE_ACTIVITY_PUSH.md`
 * milestone 5). Below the collector's 20 s cadence, so a suspended app's ride is
 * read on every tick.
 */
export const LIVE_ACTIVITY_TICK_MIN_AGE_MS = 15_000;

/** What one scheduler tick did with one indexed session. */
export type LiveActivityTickOutcome =
  | { kind: "refreshed"; view: JourneySessionView }
  | { kind: "recent" }
  | { kind: "removed"; reason: "gone" | "expired" | "no_token" };

/** What `liveActivityTarget` returns. The token is a capability: never log it, never return it. */
export interface LiveActivityTarget {
  token: string;
  fingerprint: string;
  delivery?: LiveActivityDelivery;
  stops: StopOnRoute[];
  boardingStop: StopOnRoute;
  lastProgressStopName?: string;
}

export interface JourneySessionCoordinatorOptions {
  now?: () => Date;
  idFactory?: () => string;
  sessionTtlMs?: number;
  maxObservationAgeMs?: number;
  missingGraceMs?: number;
  nearStopRadiusMeters?: number;
  /**
   * Defaults to false. Omitting it is a request for shadow mode, so a caller
   * that forgets the flag gets the safe behaviour rather than the fast one.
   */
  automaticMatchingEnabled?: boolean;
  /** How many consecutive failed provider reads a session tolerates. */
  maxConsecutiveProviderFailures?: number;
  /**
   * How old a confirmed ride's last accepted evidence may be for a failed provider read to leave
   * the ride tracking. Defaults to the 30 s the client also calls fresh (`FreshnessPolicy`).
   */
  providerFailureGraceMs?: number;
  /** The confirmed-ride progression policy (`confirmedRideProgression.ts`). */
  confirmedProgressionPolicy?: ConfirmedProgressionPolicy;
  /** Defaults to an in-process store. See `sessionStore.ts`. */
  store?: JourneySessionStore;
  /**
   * Defaults to `DEMONSTRATED_MATCHING_READINESS`. Only tests pass another
   * level: in a deployment the readiness is the committed gate result.
   */
  matchingReadiness?: ReadinessLevel;
}

/**
 * The languages a journey's server-sent text (Live Activity alerts) can speak.
 * The rider's choice travels with the session and nothing else about them does.
 */
export const JOURNEY_LANGUAGES = ["ko", "en", "zh-Hans", "ja"] as const;
export type JourneyLanguage = (typeof JOURNEY_LANGUAGES)[number];

/** Same shapes the GET routes accept (`apiRouter.ts`); a session stores what it is given. */
const SESSION_ROUTE_ID_PATTERN = /^[A-Za-z0-9_-]{1,64}$/;
const SESSION_CITY_CODE_PATTERN = /^[0-9]{1,6}$/;
const SESSION_TEXT_MAX_LENGTH = 64;

type SessionInput = {
  routeId: string;
  cityCode: string;
  boardingStopSequence: number;
  destinationStopSequence: number;
  directionCode?: string;
  /** Absent means `waiting_at_stop`, the rule whose failure mode is abstaining. */
  riderState?: RiderState;
  /** Absent means Korean (`JOURNEY_LANGUAGES`). */
  language?: JourneyLanguage;
};

/**
 * A session loaded into memory for the length of one request, together with
 * the store version it was read at. The version travels with it so the save at
 * the end of the request can prove nothing else wrote in between.
 */
type LoadedSession = { record: SessionRecord; version: number };

/**
 * An automatic selection for a waiting rider predicts the bus they will board;
 * the margin it needs is counted in stops, and a faster bus behind can still
 * reach the stop first. Until the selected bus is seen at the stop, the session
 * keeps two passage memories from the moment of selection: one of every other
 * bus of the route, one of the selected bus alone. Kept apart, a sighting at
 * the stop is known to be the selected bus's arrival or another bus's
 * (finding F20).
 *
 * Only a sighting shows the selected bus's arrival: at one place on this
 * route, at the stop or one past it, or further past it no faster since its
 * last such sighting before the stop than the matcher's motion model allows
 * and, round a loop, where a reading up to two stops back would not explain it
 * (findings R31, R42). What memory raises about the selected bus never ends
 * the watch: round a loop a bus read a stop back may also have gone round, a
 * bus listed twice may be listed at the stop, and a bus out of sight only may
 * have reached it (finding R31). Nor does it withdraw for another bus: round a
 * loop, another bus read a stop or two back is only what the time allows
 * (finding R43).
 */
export interface BoardingWatch {
  others: PassageMemory;
  selected: PassageMemory;
  /**
   * The selected bus's last sighting at one place on this route before the
   * stop (the shorter way round a loop): its offset from the stop, and when.
   * A crossing is measured from it.
   */
  selectedPlace?: { offset: number; at: string };
  /** When the selected bus was seen at or past the stop. Nothing is watched from then on. */
  endedAt?: string;
}

/**
 * What one request's snapshot showed of the boarding stop, for the row of a
 * concurrent request that saved first (findings R33, R44, R50).
 */
interface WatchFinding {
  /** `withdrawal`: another bus reached the stop before the selected one. `end`: the selected bus was seen reaching it. */
  kind: "withdrawal" | "end";
  vehicleId: string;
  at: Date;
  /** This request's snapshot: an end is read against the winner's memory of the other buses before it is written. */
  vehicles: VehicleObservation[];
}

type SessionRecord = SessionInput & {
  id: string;
  stops: StopOnRoute[];
  boardingStop: StopOnRoute;
  destinationStop: StopOnRoute;
  selectedVehicleId?: string;
  selectionMode?: "automatic" | "explicit";
  matchConfidence: MatchConfidence;
  createdAtMs: number;
  updatedAtMs: number;
  expiresAtMs: number;
  lastObservation?: VehicleObservation;
  lastProgress?: JourneyProgressView;
  cadenceHistory: Map<string, VehicleObservation[]>;
  /** Reset to zero by every successful provider read. */
  consecutiveProviderFailures: number;
  /** A destination passage seen once on a confirmed ride, awaiting a second sighting. */
  pendingPassage?: PendingPassage;
  /** When the confirmed bus was first accepted at its current stop (`AcceptedStep.sinceMs`). */
  stepSinceMs?: number;
  /** What the matcher has seen pass the boarding stop during this session. */
  passage?: PassageMemory;
  /** Present from an automatic selection for a waiting rider on. */
  boardingWatch?: BoardingWatch;
  liveActivityPush?: LiveActivityPushToken;
};

export class JourneySessionCoordinator {
  private readonly provider: TransitProvider;
  private readonly now: () => Date;
  private readonly idFactory: () => string;
  private readonly sessionTtlMs: number;
  private readonly maxObservationAgeMs: number;
  private readonly missingGraceMs: number;
  private readonly nearStopRadiusMeters: number;
  private readonly automaticMatchingEnabled: boolean;
  private readonly maxConsecutiveProviderFailures: number;
  private readonly providerFailureGraceMs: number;
  private readonly confirmedProgressionPolicy: ConfirmedProgressionPolicy;
  private readonly store: JourneySessionStore;
  private readonly matchingReadiness: ReadinessLevel;

  constructor(provider: TransitProvider, options: JourneySessionCoordinatorOptions = {}) {
    this.provider = provider;
    // Memory by default, which is what the local Node server wants and what
    // every test gets for free. A deployment that needs sessions to outlive
    // one process passes a durable store instead; the coordinator cannot tell
    // the difference, because both honour the same compare-and-set contract.
    this.store = options.store ?? new MemoryJourneySessionStore({ now: options.now });
    this.now = options.now ?? (() => new Date());
    this.idFactory = options.idFactory ?? randomUUID;
    this.sessionTtlMs = positiveDuration(options.sessionTtlMs, DEFAULT_SESSION_TTL_MS, "sessionTtlMs");
    this.maxObservationAgeMs = positiveDuration(
      options.maxObservationAgeMs,
      DEFAULT_MAX_OBSERVATION_AGE_MS,
      "maxObservationAgeMs",
    );
    this.missingGraceMs = positiveDuration(options.missingGraceMs, DEFAULT_MISSING_GRACE_MS, "missingGraceMs");
    this.nearStopRadiusMeters = positiveDuration(
      options.nearStopRadiusMeters,
      DEFAULT_NEAR_STOP_RADIUS_METERS,
      "nearStopRadiusMeters",
    );
    // Fail closed: only an explicit `true` turns automatic selection on.
    this.automaticMatchingEnabled = options.automaticMatchingEnabled === true;
    this.matchingReadiness = options.matchingReadiness ?? DEMONSTRATED_MATCHING_READINESS;
    this.maxConsecutiveProviderFailures = positiveDuration(
      options.maxConsecutiveProviderFailures,
      DEFAULT_MAX_CONSECUTIVE_PROVIDER_FAILURES,
      "maxConsecutiveProviderFailures",
    );
    this.confirmedProgressionPolicy = options.confirmedProgressionPolicy ?? CONFIRMED_PROGRESSION_POLICY_V1;
    this.providerFailureGraceMs = positiveDuration(options.providerFailureGraceMs, DEFAULT_PROVIDER_FAILURE_GRACE_MS, "providerFailureGraceMs");
  }

  /** Shadow mode ranks and publishes; it never assigns `selectedVehicleId`. */
  get matchingMode(): "shadow" | "automatic" {
    return this.automaticMatchingEnabled ? "automatic" : "shadow";
  }

  async createIdempotently(value: unknown, id: string, deadline: number): Promise<{ session: JourneySessionView; replay: boolean }> {
    const input = parseSessionInput(value);
    const fingerprint = createHash("sha256").update(JSON.stringify([
      input.routeId, input.cityCode, input.boardingStopSequence, input.destinationStopSequence,
      input.directionCode ?? null, input.riderState ?? "waiting_at_stop", input.language ?? "ko",
    ])).digest("hex");
    if (!this.store.creationReceipt || !this.store.createWithReceipt) throw new SessionStoreError("creation receipts unavailable");
    const existing = await this.store.creationReceipt(id);
    if (existing === undefined) {
      try {
        return { session: await this.create(value, id, { fingerprint, deadline }), replay: false };
      } catch (error) {
        if (!(error instanceof SessionIdCollisionError)) throw error;
      }
    }
    const winner = existing ?? await this.store.creationReceipt(id);
    if (winner !== fingerprint) throw new SessionIdCollisionError();
    try {
      return { session: await this.refresh(id), replay: true };
    } catch (error) {
      if (error instanceof SessionNotFoundError) throw new SessionExpiredError();
      throw error;
    }
  }

  async create(value: unknown, issuedID?: string, attempt?: { fingerprint: string; deadline: number }): Promise<JourneySessionView> {
    const input = parseSessionInput(value);
    const request = routeRequest(input);
    const stops = (await this.provider.stops(request)).slice().sort((left, right) => left.sequence - right.sequence);
    const boardingStop = stops.find((stop) => stop.sequence === input.boardingStopSequence);
    const destinationStop = stops.find((stop) => stop.sequence === input.destinationStopSequence);
    if (!boardingStop) throw new SessionInputError("boardingStopSequence is not present on the route");
    if (!destinationStop) throw new SessionInputError("destinationStopSequence is not present on the route");
    if (boardingStop.sequence >= destinationStop.sequence) {
      throw new SessionInputError("destination must be after the boarding stop in route sequence order");
    }

    const now = this.now().getTime();
    const record: SessionRecord = {
      ...input,
      id: issuedID ?? this.idFactory(),
      stops,
      boardingStop,
      destinationStop,
      matchConfidence: "unknown",
      createdAtMs: now,
      updatedAtMs: now,
      expiresAtMs: now + this.sessionTtlMs,
      cadenceHistory: new Map(),
      consecutiveProviderFailures: 0,
    };
    // A create with no snapshot has nothing to degrade to, so a provider
    // failure here propagates rather than inventing an empty healthy session.
    // Reading before persisting also means a failed create leaves no row
    // behind for a TTL to clean up later.
    const vehicles = await this.readVehicles(record);
    const view = this.evaluateSnapshot(record, vehicles, this.now());
    if (attempt) {
      if (!this.store.createWithReceipt) throw new SessionStoreError("creation receipts unavailable");
      if (!await this.store.createWithReceipt(toStored(record), attempt.fingerprint, attempt.deadline)) throw new SessionIdCollisionError();
      return view;
    }
    const outcome = await this.store.create(toStored(record));
    // Only reachable if `idFactory` collides. Refusing is the point: the
    // alternative is overwriting a stranger's ride in progress.
    if (outcome.outcome === "conflict") throw new SessionIdCollisionError();
    return view;
  }

  async refresh(id: string): Promise<JourneySessionView> {
    const { record, version } = await this.requireSession(id);
    const now = this.now();
    let vehicles: VehicleObservation[];
    try {
      vehicles = await this.readVehicles(record);
    } catch (error) {
      // `absorbProviderFailure` throws past the bounded run. Nothing is saved
      // on that path, so the stored failure count stays at its ceiling and
      // every later read throws too — persistent failure keeps surfacing.
      const view = this.absorbProviderFailure(record, now, error);
      return this.commit(record, version, view);
    }
    const automatic = record.selectionMode === "automatic" ? record.selectedVehicleId : undefined;
    const watching = automatic !== undefined && record.boardingWatch?.endedAt === undefined;
    const view = this.evaluateSnapshot(record, vehicles, now);
    let finding: WatchFinding | undefined;
    if (automatic !== undefined) {
      if (record.selectedVehicleId === undefined && record.passage?.withheld?.reason === SELECTION_WITHDRAWN) {
        finding = { kind: "withdrawal", vehicleId: automatic, at: now, vehicles };
      } else if (watching && record.selectedVehicleId === automatic && record.boardingWatch?.endedAt !== undefined) {
        finding = { kind: "end", vehicleId: automatic, at: now, vehicles };
      }
    }
    return this.commit(record, version, view, finding);
  }

  async confirm(id: string, value: unknown): Promise<JourneySessionView> {
    const { record, version } = await this.requireSession(id);
    const vehicleId = parseVehicleConfirmation(value);
    const now = this.now();
    // A confirmation is a rider acting on what they can see out of the window.
    // It must be answered against a snapshot that actually arrived, so a
    // provider failure here propagates instead of degrading quietly.
    const vehicles = await this.readVehicles(record);
    this.recordCadenceSnapshot(record, vehicles, now);
    const observation = vehicles.find((candidate) => candidate.vehicleId === vehicleId);
    if (!observation) throw new SessionInputError("vehicleId is not present in the current route snapshot");

    // A manual switch to a different vehicle must not inherit another bus's
    // accepted stops, observation time or jump timer. Otherwise the newly
    // confirmed bus can use the previous bus's long wait to pass the jump guard.
    if (record.selectedVehicleId !== vehicleId) {
      delete record.lastObservation;
      delete record.lastProgress;
      delete record.stepSinceMs;
      delete record.pendingPassage;
    }
    record.selectedVehicleId = vehicleId;
    record.selectionMode = "explicit";
    // The rider says which bus they are on: nothing is left to watch for.
    delete record.boardingWatch;
    // Confirming a vehicle says who to follow. It says nothing about whether
    // the provider is still reporting that vehicle usefully, so the cadence
    // gate below runs unchanged and an unconfirmed-by-evidence ride degrades.
    record.matchConfidence = "low";
    const view = this.evaluateSelectedObservation(record, observation, now, this.sourceFreshness(record, vehicles, now));
    return this.commit(record, version, view);
  }

  /**
   * The rider is done: off the bus, or never boarded. The row is deleted
   * outright rather than left to its TTL, so a finished ride stops costing a
   * provider read and its stop history stops existing.
   *
   * An expired session can be ended too; only an unknown id is an error. A
   * refresh racing this delete loses its compare-and-set and answers `410`,
   * because the store never recreates a row a save cannot find.
   */
  async end(id: string): Promise<{ id: string; routeId: string; expired: boolean; selectionMode?: "automatic" | "explicit" }> {
    const stored = await this.store.load(id);
    if (!stored) throw new SessionNotFoundError();
    await this.store.delete(id);
    const { session } = stored;
    return {
      id: session.id,
      routeId: session.routeId,
      expired: session.expiresAtMs <= this.now().getTime(),
      ...(session.selectionMode === undefined ? {} : { selectionMode: session.selectionMode }),
    };
  }

  /**
   * Store the push token of the ride's Live Activity. A rotated token
   * (`Activity.pushTokenUpdates`) is registered the same way and replaces the
   * old one.
   */
  async registerLiveActivityToken(id: string, value: unknown): Promise<LiveActivityRegistration> {
    const token = parsePushToken(value);
    const registeredAtMs = this.now().getTime();
    const record = await this.writePushToken(id, (row) => {
      const delivery = row.liveActivityPush?.delivery;
      row.liveActivityPush = { token, fingerprint: tokenFingerprint(token), registeredAtMs, ...(delivery ? { delivery } : {}) };
    });
    // The store adds the session to the push index in the same write.
    return registrationView(record);
  }

  /** Up to `limit` sessions that hold a push token, for one scheduler tick. */
  async liveActivityTickCandidates(limit: number): Promise<string[]> {
    return (await this.store.pushIndex?.sample(limit)) ?? [];
  }

  /**
   * One scheduler tick for one indexed session: refresh it unless it was read
   * within `LIVE_ACTIVITY_TICK_MIN_AGE_MS`, or drop it from the index when it
   * no longer needs pushes. An expired row is left for the app to read as
   * `410`; only its index entry goes. Pushing is the caller's (`LiveActivityPusher`).
   */
  async tickLiveActivity(id: string): Promise<LiveActivityTickOutcome> {
    const stored = await this.store.load(id);
    // Conditional on the version read here: a token registered since keeps its entry.
    const removed = async (reason: "gone" | "expired" | "no_token"): Promise<LiveActivityTickOutcome> => {
      await this.store.pushIndex?.removeIfUnchanged(id, stored?.version);
      return { kind: "removed", reason };
    };
    if (!stored) return removed("gone");
    const nowMs = this.now().getTime();
    if (stored.session.expiresAtMs <= nowMs) return removed("expired");
    const record = toRecord(stored.session);
    if (!record.liveActivityPush) return removed("no_token");
    if (nowMs - record.updatedAtMs < LIVE_ACTIVITY_TICK_MIN_AGE_MS) return { kind: "recent" };
    return { kind: "refreshed", view: await this.refresh(id) };
  }

  /**
   * Where a push for this session would go: the registered token, what was
   * last pushed, and the route's stops for the content. `undefined` when no
   * token is registered. Reads the row only; never the provider.
   */
  async liveActivityTarget(id: string): Promise<LiveActivityTarget | undefined> {
    // Deliberately not `requireSession`: that deletes an expired row, and
    // `beforeEnd` runs ahead of `end`, which must still be able to end an
    // expired session. A read only; expiry stays the caller's business.
    const stored = await this.store.load(id);
    if (!stored) return undefined;
    const record = toRecord(stored.session);
    const push = record.liveActivityPush;
    if (!push) return undefined;
    const progressStop = record.lastProgress
      ? record.stops.find((stop) => stop.sequence === record.lastProgress!.currentStopSequence)?.name
      : undefined;
    return {
      token: push.token,
      fingerprint: push.fingerprint,
      ...(push.delivery ? { delivery: push.delivery } : {}),
      stops: record.stops,
      boardingStop: record.boardingStop,
      ...(progressStop ? { lastProgressStopName: progressStop } : {}),
    };
  }

  /**
   * Record an accepted push. Only onto the token it was sent to: a token that
   * rotated meanwhile keeps its own record. Never moves the record backward.
   */
  async recordLiveActivityDelivery(id: string, fingerprint: string, delivery: LiveActivityDelivery): Promise<void> {
    await this.writePushToken(id, (row) => {
      const push = row.liveActivityPush;
      if (!push || push.fingerprint !== fingerprint) return;
      if (push.delivery && push.delivery.lastTimestampMs >= delivery.lastTimestampMs) return;
      push.delivery = delivery;
    });
  }

  /** APNs rejected this token: forget it, unless it has already been replaced. */
  async dropLiveActivityToken(id: string, fingerprint: string): Promise<void> {
    await this.writePushToken(id, (row) => {
      if (row.liveActivityPush?.fingerprint === fingerprint) delete row.liveActivityPush;
    });
  }

  /** The activity ended or the rider turned updates off. Clearing an absent token is not an error. */
  async clearLiveActivityToken(id: string): Promise<void> {
    await this.writePushToken(id, (row) => {
      delete row.liveActivityPush;
    });
  }

  /**
   * Unlike `commit`, a lost compare-and-set is retried here. The write derives
   * nothing from a provider read: it sets one field on the row it just read,
   * so re-reading and re-applying it cannot move progress backward, and a
   * concurrent refresh keeps everything it wrote. A refresh that read before
   * this write loses its own compare-and-set and answers from this row, which
   * carries the token.
   */
  private async writePushToken(id: string, apply: (record: SessionRecord) => void): Promise<SessionRecord> {
    for (let attempt = 0; attempt < PUSH_TOKEN_WRITE_ATTEMPTS; attempt += 1) {
      const { record, version } = await this.requireSession(id);
      apply(record);
      const outcome = await this.store.save(toStored(record), version);
      if (outcome.outcome === "saved") return record;
      if (!outcome.stored) throw new SessionExpiredError();
    }
    throw new SessionWriteConflictError();
  }

  /**
   * Persist the work of one request, or yield to whoever beat us to it.
   *
   * A lost compare-and-set is not retried. A retry would re-read TAGO and
   * re-derive progress from a snapshot the winner has already consumed, which
   * is how a duplicate poll turns into a contradictory answer. The winner's
   * stored state is by construction at least as advanced as ours, so it is
   * what the rider gets, with one exception: what the boarding watch saw of
   * the stop (below).
   */
  private async commit(
    record: SessionRecord,
    version: number,
    view: JourneySessionView,
    finding?: WatchFinding,
  ): Promise<JourneySessionView> {
    const outcome = await this.store.save(toStored(record), version);
    if (outcome.outcome === "saved") return view;
    // The row vanished between the load and the save: it expired, or an
    // operator deleted it. Either way this session no longer exists.
    if (!outcome.stored) throw new SessionExpiredError();
    if (finding === undefined) return this.concurrentWriteView(outcome.stored);
    const merged = await this.mergeOntoWinner(outcome.stored, finding);
    // A withdrawal this request made says so in its own view.
    if (finding.kind === "withdrawal" && merged.written === "withdrawal") return view;
    // The latest row read, not the first: a merge that gave up after a conflict
    // has seen newer state than the winner's first row (finding R54). Withdrawn,
    // it is answered as a withdrawal is, from this request's snapshot: an end
    // that read as a withdrawal on the winner's memory (finding R50), or a row
    // another request withdrew meanwhile.
    const latest = toRecord(merged.row.session);
    if (latest.selectedVehicleId === undefined && latest.passage?.withheld?.reason === SELECTION_WITHDRAWN) {
      return this.evaluateSnapshot(latest, finding.vehicles, finding.at);
    }
    return this.concurrentWriteView(merged.row, merged.written === "end");
  }

  /**
   * This request's snapshot showed the boarding stop reached: by another bus
   * before the automatically selected one (a withdrawal), or by the selected
   * bus itself (an end). A request that saved first read another snapshot, and
   * its row is not "more advanced" in what it knows of that: a sighting it did
   * not see is not unseen. While the winner still holds the same automatic
   * selection, what this request saw is written onto its row (findings R33,
   * R44):
   * - a withdrawal, unless the winner saw the selected bus at the stop before
   *   this snapshot;
   * - an end, unless the winner's watch ended no later than this snapshot, and
   *   only if this snapshot, read against the winner's memory of the other
   *   buses, shows none of them reaching the stop: this request's own memory
   *   may lack a sighting the winner's holds, and an end written over it would
   *   hide that bus for good (finding R50). If one did, it is a withdrawal.
   * A few conflicts in a row are given up on, leaving the latest row read.
   */
  private async mergeOntoWinner(
    stored: VersionedJourneySession,
    finding: WatchFinding,
  ): Promise<{ row: VersionedJourneySession; written?: "withdrawal" | "end" }> {
    let current = stored;
    for (let attempt = 0; attempt < 3; attempt += 1) {
      const winner = toRecord(current.session);
      if (winner.selectedVehicleId !== finding.vehicleId || winner.selectionMode !== "automatic") return { row: current };
      const endedAt = winner.boardingWatch?.endedAt;
      let write: "withdrawal" | "end" = "withdrawal";
      if (finding.kind === "withdrawal") {
        if (endedAt !== undefined && Date.parse(endedAt) < finding.at.getTime()) return { row: current };
      } else {
        if (endedAt !== undefined && Date.parse(endedAt) <= finding.at.getTime()) return { row: current };
        write = this.anotherBusReachedTheStopOnRow(current.session, finding) ? "withdrawal" : "end";
      }
      winner.boardingWatch ??= startBoardingWatch(winner.passage, finding.vehicleId);
      if (write === "withdrawal") this.withdrawSelection(winner, finding.at);
      else winner.boardingWatch = { ...winner.boardingWatch, endedAt: finding.at.toISOString() };
      const session = toStored(winner);
      const outcome = await this.store.save(session, current.version);
      if (outcome.outcome === "saved") return { row: { session, version: outcome.version }, written: write };
      if (!outcome.stored) throw new SessionExpiredError();
      current = outcome.stored;
    }
    return { row: current };
  }

  /** The watch's look at this request's snapshot with the winner's memory instead of this request's own (finding R50). */
  private anotherBusReachedTheStopOnRow(session: StoredJourneySession, finding: WatchFinding): boolean {
    const probe = toRecord(session);
    probe.boardingWatch ??= startBoardingWatch(probe.passage, finding.vehicleId);
    return this.anotherBusReachedTheStopFirst(probe, finding.vehicles, finding.at, this.sourceFreshness(probe, finding.vehicles, finding.at));
  }

  /** Renders the winner's persisted state without touching the provider. */
  private concurrentWriteView(stored: VersionedJourneySession, merged = false): JourneySessionView {
    const record = toRecord(stored.session);
    const state: JourneySessionState = record.lastProgress
      ? stateFromProgress(record.lastProgress)
      : record.selectedVehicleId ? "degraded" : "awaiting_match";
    return this.view(record, {
      state,
      progress: retainedProgress(record.lastProgress),
      ...(record.selectedVehicleId === undefined ? {} : {
        reliability: {
          provider: "responding",
          observation: "unknown_timestamp",
          position: record.lastProgress ? "last_known" : "unavailable",
          vehicle: "confirmed",
          trust: "rechecking",
        },
      }),
      explanation: merged
        ? "A concurrent update to this session was accepted first. What this request saw of the boarding "
          + "stop was added to it, and its stored state is returned."
        : "A concurrent update to this session was accepted first. Its stored state is returned "
          + "unchanged rather than overwritten.",
    });
  }

  /** The one place a provider read happens; success is what clears the counter. */
  private async readVehicles(record: SessionRecord): Promise<VehicleObservation[]> {
    const vehicles = await this.provider.vehicles(routeRequest(record));
    record.consecutiveProviderFailures = 0;
    return vehicles;
  }

  /**
   * A failed read is not evidence of anything. Cadence history, the selected
   * vehicle and the last accepted progress are all left untouched, so a
   * transient failure can neither age the cadence surrogate forward nor move
   * the rider backward. Past the bounded run the error is handed to the caller:
   * a provider that is genuinely down must not read as a healthy session.
   */
  private absorbProviderFailure(record: SessionRecord, now: Date, error: unknown): JourneySessionView {
    record.consecutiveProviderFailures += 1;
    record.updatedAtMs = now.getTime();
    if (record.consecutiveProviderFailures > this.maxConsecutiveProviderFailures) throw error;
    // A confirmed bus seen moments ago is still where it was seen: a single failed read
    // (production 2026-10-13: 3.9 % of reads, all riders at once) must not flash the ride to
    // "checking". The ride stays on its last accepted step until that evidence is older than the
    // grace window, the same age the client stops calling fresh. Nothing advances, nothing is
    // inferred, and the response still says the read failed.
    const lastEvidenceMs = record.lastProgress ? Date.parse(record.lastProgress.evidenceAt ?? "") : Number.NaN;
    if (
      record.selectionMode === "explicit"
      && record.lastProgress
      && Number.isFinite(lastEvidenceMs)
      && now.getTime() - lastEvidenceMs <= this.providerFailureGraceMs
    ) {
      return this.view(record, {
        state: stateFromProgress(record.lastProgress),
        progress: record.lastProgress,
        explanation:
          "The provider read failed, but the confirmed bus's last accepted evidence is within the grace "
          + "window; the ride keeps its last step and nothing is advanced or inferred.",
        providerRead: { state: "failed", consecutiveFailures: record.consecutiveProviderFailures },
        reliability: {
          provider: "temporarily_unavailable",
          observation: "unknown_timestamp",
          position: "official",
          vehicle: "confirmed",
          trust: "live",
        },
      });
    }
    return this.view(record, {
      state: "degraded",
      progress: retainedProgress(record.lastProgress),
      explanation:
        "The provider read failed. The last accepted progress is retained, no freshness was inferred, "
        + "and no vehicle was rematched.",
      providerRead: { state: "failed", consecutiveFailures: record.consecutiveProviderFailures },
      ...(record.selectedVehicleId === undefined ? {} : {
        reliability: {
          provider: "temporarily_unavailable",
          observation: "unknown_timestamp",
          position: record.lastProgress ? "last_known" : "unavailable",
          vehicle: "confirmed",
          trust: "rechecking",
        },
      }),
    });
  }

  private evaluateSnapshot(
    record: SessionRecord,
    vehicles: VehicleObservation[],
    now: Date,
  ): JourneySessionView {
    this.recordCadenceSnapshot(record, vehicles, now);
    const sourceFreshness = this.sourceFreshness(record, vehicles, now);

    // Until the automatically selected bus is seen at the stop, another bus
    // seen reaching it first may be the one the rider boarded: the selection
    // is withdrawn, and no bus is selected automatically again (finding F20).
    // The watch starts from the matcher's memory as the selection left it,
    // which is also all a session stored before the watch existed has.
    if (record.selectedVehicleId !== undefined && record.selectionMode === "automatic"
      && (record.riderState ?? "waiting_at_stop") === "waiting_at_stop") {
      const watch = record.boardingWatch ??= startBoardingWatch(record.passage, record.selectedVehicleId);
      if (watch.endedAt === undefined && this.anotherBusReachedTheStopFirst(record, vehicles, now, sourceFreshness)) {
        this.withdrawSelection(record, now);
      }
    }

    if (!record.selectedVehicleId) {
      const result = matchVehicleWithSourceFreshness({
        routeId: record.routeId,
        boardingStopSequence: record.boardingStop.sequence,
        boardingLatitude: record.boardingStop.latitude,
        boardingLongitude: record.boardingStop.longitude,
        directionCode: record.directionCode,
        now: now.toISOString(),
        candidates: vehicles,
        riderState: record.riderState ?? "waiting_at_stop",
        stops: record.stops,
        // A bus that drops out of one poll has not been shown to be gone. It
        // keeps competing from the cadence history until the window expires.
        recentlySeen: recentlySeenVehicles(record.cadenceHistory, vehicles, now),
        ...(record.passage ? { passage: record.passage } : {}),
        declaredAt: new Date(record.createdAtMs).toISOString(),
      }, sourceFreshness);
      if (result.passage) record.passage = result.passage;
      record.matchConfidence = result.confidence;
      record.updatedAtMs = now.getTime();
      // What the rider is asked to confirm from: every bus of the route they
      // could be boarding or riding, closest to the stop first — including a
      // bus at the stop, which the matcher never selects on its own but which
      // is exactly the one a rider at the stop is most likely stepping onto.
      const plausible = confirmationCandidates(result.ranked, record.riderState ?? "waiting_at_stop");
      const withdrawn = record.passage?.withheld?.reason === SELECTION_WITHDRAWN;
      const vehicleChoice: VehicleChoiceView = {
        presentation: vehicleChoicePresentation(this.matchingReadiness),
        readiness: this.matchingReadiness,
        vehicles: riderVisibleVehicles(vehicles, record, { includeJustDeparted: withdrawn }),
      };

      // Withdrawn now or earlier: until the rider says which bus they are on,
      // that is the question, whatever else the snapshot shows.
      if (withdrawn) {
        return this.view(record, {
          state: "confirmation_required",
          candidates: withdrawalCandidates(result.ranked, record),
          vehicleChoice,
          explanation: "Another bus of this route was seen reaching the boarding stop before the automatically "
            + "selected one, so the rider may be aboard it. The selection is withdrawn and no bus will be selected "
            + "automatically again in this session; confirm the bus you are on.",
          sourceFreshness,
        });
      }

      // Shadow mode: the ranking is computed and published, and then not acted
      // on. `selectedVehicleId` stays unset until a rider confirms, whatever
      // the matcher concluded, because the demonstrated matching readiness is
      // below what automatic selection needs (`matchingReadiness.ts`).
      if (!this.automaticMatchingEnabled) {
        return this.view(record, {
          state: plausible.length > 0 ? "confirmation_required" : "awaiting_match",
          candidates: plausible.length > 0 ? plausible : result.ranked,
          vehicleChoice,
          explanation: plausible.length > 0
            ? "Automatic selection is withheld until the matcher's demonstrated readiness permits it. "
              + "Ranked candidates and server-observed cadence evidence are published for explicit confirmation only."
            : result.explanation,
          shadowSelection: {
            status: result.status,
            ...(result.selectedVehicleId ? { wouldSelectVehicleId: result.selectedVehicleId } : {}),
            confidence: result.confidence,
            explanation: result.explanation,
          },
          sourceFreshness,
        });
      }

      if (result.status === "ambiguous") {
        return this.view(record, {
          state: "confirmation_required",
          candidates: plausible.length > 0 ? plausible : result.ranked,
          vehicleChoice,
          explanation: result.explanation,
          sourceFreshness,
        });
      }
      if (result.status === "unavailable" || !result.selectedVehicleId) {
        return this.view(record, {
          state: plausible.length > 0 ? "confirmation_required" : "awaiting_match",
          candidates: plausible.length > 0 ? plausible : result.ranked,
          vehicleChoice,
          explanation: result.explanation,
          sourceFreshness,
        });
      }
      record.selectedVehicleId = result.selectedVehicleId;
      record.selectionMode = "automatic";
    }

    const observation = vehicles.find((candidate) => candidate.vehicleId === record.selectedVehicleId);
    if (!observation) return this.handleMissingObservation(record, now);
    return this.evaluateSelectedObservation(record, observation, now, sourceFreshness);
  }

  /**
   * Fold this snapshot into the boarding watch. True when a bus other than the
   * selected one was seen reaching the boarding stop before the selected bus
   * was, or in the same poll: either may then be the bus the rider boarded.
   * The selected bus seen reaching the stop first ends the watch.
   */
  private anotherBusReachedTheStopFirst(
    record: SessionRecord,
    vehicles: VehicleObservation[],
    now: Date,
    sourceFreshness: ReadonlyMap<string, SourceFreshnessEvidence>,
  ): boolean {
    const watch = record.boardingWatch!;
    const selectedId = record.selectedVehicleId!;
    const recentlySeen = recentlySeenVehicles(record.cadenceHistory, vehicles, now);
    // The matcher's own session memory rules, run on each half of the route's
    // buses apart: which half raised a reason says whose sighting it was.
    const look = (selected: boolean, passage: PassageMemory): MatchResult => matchVehicleWithSourceFreshness({
      routeId: record.routeId,
      boardingStopSequence: record.boardingStop.sequence,
      directionCode: record.directionCode,
      now: now.toISOString(),
      candidates: vehicles.filter((vehicle) => (vehicle.vehicleId === selectedId) === selected),
      riderState: "waiting_at_stop",
      stops: record.stops,
      recentlySeen: recentlySeen.filter((vehicle) => (vehicle.vehicleId === selectedId) === selected),
      passage,
      declaredAt: new Date(record.createdAtMs).toISOString(),
    }, sourceFreshness);
    const others = look(false, watch.others);
    const selected = look(true, watch.selected);
    if (ANOTHER_BUS_REACHED_THE_STOP.has(others.passage?.withheld?.reason ?? "")) return true;
    // The selected bus's own look keeps its memory for a withdrawal later; its
    // reasons are the matcher's caution, never evidence of an arrival.
    const place = placeOfSelected(record, vehicles, selectedId);
    const reached = place !== undefined
      && (place.zone === "boarding_stop_unresolved" || crossedTheStop(record, watch.selectedPlace, place, now));
    // A crossing is measured from the last sighting before the stop. One past
    // it, too fast to show a crossing, is no place to measure the next from:
    // nothing would be before the stop, and no crossing could end the watch
    // again (finding R42).
    const selectedPlace = place !== undefined && beforeTheStop(place)
      ? { offset: place.offset!, at: now.toISOString() }
      : watch.selectedPlace;
    record.boardingWatch = {
      // Each look reports only what this poll showed: the sightings carry
      // over, a reason does not.
      others: withoutWithheld(others.passage ?? watch.others),
      selected: withoutWithheld(selected.passage ?? watch.selected),
      ...(selectedPlace === undefined ? {} : { selectedPlace }),
      ...(reached ? { endedAt: now.toISOString() } : {}),
    };
    return false;
  }

  /**
   * The rider may be aboard another bus. The selection and the progress it
   * produced are dropped, and the session's memory now holds both halves of
   * the watch with a standing reason to withhold, so the matcher never selects
   * automatically again in this session. The rider can still confirm a bus.
   */
  private withdrawSelection(record: SessionRecord, now: Date): void {
    const watch = record.boardingWatch!;
    const unknownProgress = { ...watch.others.unknownProgress, ...watch.selected.unknownProgress };
    record.passage = {
      offsets: { ...watch.others.offsets, ...watch.selected.offsets },
      initial: record.passage?.initial ?? [],
      ...(Object.keys(unknownProgress).length > 0 ? { unknownProgress } : {}),
      withheld: { reason: SELECTION_WITHDRAWN, at: now.toISOString() },
    };
    delete record.selectedVehicleId;
    delete record.selectionMode;
    delete record.lastObservation;
    delete record.lastProgress;
    delete record.boardingWatch;
  }

  private evaluateSelectedObservation(
    record: SessionRecord,
    observation: VehicleObservation,
    now: Date,
    sourceFreshness?: ReadonlyMap<string, SourceFreshnessEvidence>,
  ): JourneySessionView {
    record.updatedAtMs = now.getTime();
    const evidence = sourceFreshness ? { sourceFreshness } : {};

    // A bus the rider identified is not a matching problem any more. Its
    // progression, conflicts included, is judged by the confirmed-ride policy;
    // the matcher's cadence verdict is published beside it, not obeyed.
    if (record.selectionMode === "explicit" && observation.timestampSource === "unavailable") {
      const cadence = classifyTagoCadenceFreshness(record.cadenceHistory.get(observation.vehicleId) ?? [], now);
      return this.evaluateConfirmedRide(record, observation, now, evidence, cadence.state);
    }

    if (observation.routeId !== record.routeId) {
      return this.view(record, { ...evidence, state: "degraded", trackingIntegrity: "route_conflict", explanation: "Selected vehicle reported the wrong route; no rematch was attempted." });
    }
    if (record.directionCode && observation.directionCode && observation.directionCode !== record.directionCode) {
      return this.view(record, { ...evidence, state: "degraded", trackingIntegrity: "direction_conflict", explanation: "Selected vehicle direction conflicts with the ride plan; no rematch was attempted." });
    }

    let evidenceAtIs: EvidenceTimeKind;
    let evidenceAtMs: number | undefined;
    if (observation.timestampSource === "unavailable") {
      // No provider observation time exists for this record, so the only thing
      // available is the server-observed cadence surrogate.
      const cadence = classifyTagoCadenceFreshness(
        record.cadenceHistory.get(observation.vehicleId) ?? [],
        now,
      );
      // An automatically selected bus has to be fresh on the matcher's own
      // terms before the receipt time may order anything.
      if (cadence.state !== "fresh") {
        return this.view(record, {
          ...evidence,
          state: "degraded",
          progress: retainedProgress(record.lastProgress),
          explanation: `Selected TAGO vehicle lacks fresh server-observed cadence evidence: ${cadence.reason}`,
        });
      }
      evidenceAtIs = "tapso_server_receipt";
      evidenceAtMs = evidenceTimeMs(observation);
    } else {
      evidenceAtIs = "provider_observation_timestamp";
      const observedAtMs = new Date(observation.observedAt).getTime();
      const ageMs = now.getTime() - observedAtMs;
      if (!Number.isFinite(observedAtMs) || ageMs < -10_000 || ageMs > this.maxObservationAgeMs) {
        return this.view(record, { ...evidence, state: "degraded", explanation: "Selected vehicle observation is stale or invalid." });
      }
      evidenceAtMs = observedAtMs;
    }

    if (evidenceAtMs === undefined) {
      return this.view(record, { ...evidence, state: "degraded", explanation: "Selected vehicle has no usable evidence timestamp." });
    }
    const previousEvidenceAt = record.lastObservation ? evidenceTimeMs(record.lastObservation) : undefined;
    if (previousEvidenceAt !== undefined && evidenceAtMs <= previousEvidenceAt) {
      return this.view(record, {
        ...evidence,
        state: record.lastProgress ? stateFromProgress(record.lastProgress) : "degraded",
        progress: retainedProgress(record.lastProgress),
        explanation: "Duplicate or out-of-order observation ignored; last accepted progress retained.",
      });
    }

    const resolved = resolveStop(observation, record.stops, this.nearStopRadiusMeters);
    record.lastObservation = { ...observation };
    if (!resolved) {
      return this.view(record, {
        ...evidence,
        state: "degraded",
        progress: retainedProgress(record.lastProgress),
        explanation: "Vehicle identity is fresh, but no conservative stop position can be resolved yet.",
      });
    }

    if (record.lastProgress && resolved.stop.sequence < record.lastProgress.currentStopSequence) {
      return this.view(record, {
        ...evidence,
        state: "degraded",
        progress: retainedProgress(record.lastProgress),
        trackingIntegrity: "backward_conflict",
        explanation: "Backward stop movement was ignored; last accepted progress retained.",
      });
    }

    const delta = record.destinationStop.sequence - resolved.stop.sequence;
    const progress: JourneyProgressView = {
      currentStopSequence: resolved.stop.sequence,
      currentStopId: resolved.stop.stopId,
      remainingStops: Math.max(delta, 0),
      phase: progressPhase(delta),
      source: resolved.source,
      observedAt: observation.observedAt,
      evidenceAt: new Date(evidenceAtMs).toISOString(),
      evidenceAtIs,
    };
    // Same waiting clock as a confirmed ride, so a later confirmation measures jumps from here.
    if (record.lastProgress?.currentStopSequence !== resolved.stop.sequence || record.stepSinceMs === undefined) {
      record.stepSinceMs = evidenceAtMs;
    }
    record.lastProgress = progress;
    return this.view(record, {
      ...evidence,
      state: stateFromProgress(progress),
      progress,
      explanation: resolved.source === "provider_stop_sequence"
        ? "Selected vehicle advanced with provider stop-sequence evidence."
        : "Selected vehicle is within the conservative near-stop radius; progress is an estimate until live semantics are validated.",
    });
  }

  /**
   * The rider-confirmed bus, judged by `evaluateConfirmedProgression`. Every
   * refusal keeps the last accepted progress and says which dimension failed;
   * an unchanged row keeps the ride `tracking`, because a bus held at a stop
   * is not a fault. The automatic matcher's cadence verdict rides along in
   * `reliability.matcherCadence` for diagnostics.
   */
  private evaluateConfirmedRide(
    record: SessionRecord,
    observation: VehicleObservation,
    now: Date,
    evidence: { sourceFreshness?: ReadonlyMap<string, SourceFreshnessEvidence> },
    matcherCadence: SourceFreshnessState,
  ): JourneySessionView {
    const evidenceAtMs = evidenceTimeMs(observation);
    const reliability = (
      observation: RideReliabilityView["observation"],
      position: RideReliabilityView["position"],
      vehicle: RideReliabilityView["vehicle"] = "confirmed",
    ): RideReliabilityView => ({
      provider: "responding",
      observation,
      position,
      vehicle,
      matcherCadence,
      trust: position === "official" ? "live" : vehicle === "lost" ? "unavailable" : "rechecking",
    });
    if (evidenceAtMs === undefined) {
      return this.view(record, {
        ...evidence,
        state: "degraded",
        progress: retainedProgress(record.lastProgress),
        reliability: reliability("unknown_timestamp", record.lastProgress ? "last_known" : "unavailable"),
        explanation: "Confirmed vehicle has no usable evidence timestamp.",
      });
    }
    const lastStep = record.lastProgress && record.lastObservation
      ? (() => {
          const at = evidenceTimeMs(record.lastObservation!);
          return at === undefined ? undefined : {
            stopSequence: record.lastProgress!.currentStopSequence,
            evidenceAtMs: at,
            ...(record.stepSinceMs === undefined ? {} : { sinceMs: record.stepSinceMs }),
          };
        })()
      : undefined;
    const verdict = evaluateConfirmedProgression({
      observation,
      evidenceAtMs,
      now,
      routeId: record.routeId,
      directionCode: record.directionCode,
      stops: record.stops,
      destinationSequence: record.destinationStop.sequence,
      lastStep,
      pendingPassage: record.pendingPassage,
      nearStopRadiusMeters: this.nearStopRadiusMeters,
      policy: this.confirmedProgressionPolicy,
    });

    switch (verdict.kind) {
      case "retain":
        return this.view(record, {
          ...evidence,
          state: record.lastProgress ? stateFromProgress(record.lastProgress) : "degraded",
          progress: retainedProgress(record.lastProgress),
          reliability: reliability("unchanged", record.lastProgress ? "official" : "unavailable"),
          explanation: verdict.explanation,
        });
      case "unresolved":
        record.lastObservation = { ...observation };
        return this.view(record, {
          ...evidence,
          state: "degraded",
          progress: retainedProgress(record.lastProgress),
          reliability: reliability("unknown_timestamp", record.lastProgress ? "last_known" : "unavailable"),
          explanation: verdict.explanation,
        });
      case "reject": {
        if (verdict.pendingPassage) record.pendingPassage = verdict.pendingPassage;
        const integrity: TrackingIntegrity | undefined = verdict.reason === "stale_evidence" ? undefined : verdict.reason;
        return this.view(record, {
          ...evidence,
          state: "degraded",
          progress: retainedProgress(record.lastProgress),
          ...(integrity ? { trackingIntegrity: integrity } : {}),
          reliability: reliability(
            verdict.reason === "stale_evidence" ? "stale" : "conflicted",
            record.lastProgress ? "last_known" : "unavailable",
            "rechecking",
          ),
          explanation: verdict.explanation,
        });
      }
      case "accept": {
        record.lastObservation = { ...observation };
        delete record.pendingPassage;
        // The waiting clock restarts only when the bus reaches a new stop.
        if (verdict.observation === "changing" || record.stepSinceMs === undefined) record.stepSinceMs = evidenceAtMs;
        const delta = record.destinationStop.sequence - verdict.stop.sequence;
        const progress: JourneyProgressView = {
          currentStopSequence: verdict.stop.sequence,
          currentStopId: verdict.stop.stopId,
          remainingStops: Math.max(delta, 0),
          phase: progressPhase(delta),
          source: verdict.source,
          observedAt: observation.observedAt,
          evidenceAt: new Date(evidenceAtMs).toISOString(),
          evidenceAtIs: "tapso_server_receipt",
        };
        // Between two counts: only from the provider's own stop order (a stop snapped from
        // GPS says nothing about which side of it the bus is on), and only short of the destination.
        if (verdict.source === "provider_stop_sequence" && delta > 0) {
          const next = record.stops.find((stop) => stop.sequence === verdict.stop.sequence + 1);
          const share = shareTowardNextStop(verdict.stop, next, observation);
          if (share !== undefined) progress.towardNextStop = share;
        }
        record.lastProgress = progress;
        return this.view(record, {
          ...evidence,
          state: stateFromProgress(progress),
          progress,
          reliability: reliability(verdict.observation, "official"),
          explanation: verdict.explanation,
        });
      }
    }
  }

  private recordCadenceSnapshot(
    record: SessionRecord,
    vehicles: VehicleObservation[],
    now: Date,
  ): void {
    for (const observation of vehicles) {
      if (observation.timestampSource !== "unavailable") continue;
      const current = record.cadenceHistory.get(observation.vehicleId) ?? [];
      record.cadenceHistory.set(
        observation.vehicleId,
        appendCadenceObservation(current, observation, now),
      );
    }
  }

  private sourceFreshness(
    record: SessionRecord,
    vehicles: VehicleObservation[],
    now: Date,
  ): ReadonlyMap<string, SourceFreshnessEvidence> {
    const result = new Map<string, SourceFreshnessEvidence>();
    for (const observation of vehicles) {
      if (observation.timestampSource !== "unavailable") continue;
      result.set(
        observation.vehicleId,
        classifyTagoCadenceFreshness(record.cadenceHistory.get(observation.vehicleId) ?? [], now),
      );
    }
    return result;
  }

  private handleMissingObservation(record: SessionRecord, now: Date): JourneySessionView {
    record.updatedAtMs = now.getTime();
    const missing = (vehicle: "rechecking" | "lost"): RideReliabilityView => ({
      provider: "responding",
      observation: "unknown_timestamp",
      position: vehicle === "lost" || !record.lastProgress ? "unavailable" : "last_known",
      vehicle,
      trust: vehicle === "lost" ? "unavailable" : "rechecking",
    });
    if (!record.lastObservation) {
      return this.view(record, { state: "degraded", reliability: missing("rechecking"), explanation: "Selected vehicle is absent from the current route snapshot." });
    }
    const lastSeen = evidenceTimeMs(record.lastObservation);
    // A bus the rider confirmed and TAPSO placed moments ago is still where it was placed when one
    // snapshot leaves its row out. Measured on the retained passive windows (2026-12-02, 209 streams,
    // 47 routes): a tracked bus is absent from 1.5 % of direct-TAGO snapshots and 2.9 % through the
    // cached path, and 489 of 501 direct absences last exactly one snapshot, none as long as 60 s
    // (`docs/validation/FEED_ABSENCE_2026-12-02.md`). Answering each of those "degraded" flipped a
    // ride to "위치가 늦어요" about once every fifty reads. The bound is the one a failed read has
    // (`absorbProviderFailure`): the ride keeps its last accepted step, its evidence time is not
    // refreshed so the client still ages it, and nothing is advanced or rematched.
    const lastEvidenceMs = record.lastProgress ? Date.parse(record.lastProgress.evidenceAt ?? "") : Number.NaN;
    if (
      record.selectionMode === "explicit"
      && record.lastProgress
      && Number.isFinite(lastEvidenceMs)
      && now.getTime() - lastEvidenceMs <= this.providerFailureGraceMs
    ) {
      return this.view(record, {
        state: stateFromProgress(record.lastProgress),
        progress: record.lastProgress,
        reliability: {
          provider: "responding",
          observation: "unknown_timestamp",
          position: "official",
          vehicle: "confirmed",
          trust: "live",
        },
        explanation:
          "The confirmed bus is missing from this snapshot, but its last accepted evidence is within the "
          + "grace window; the ride keeps its last step and nothing is advanced or inferred.",
      });
    }
    if (lastSeen !== undefined && Number.isFinite(lastSeen) && now.getTime() - lastSeen <= this.missingGraceMs) {
      return this.view(record, {
        state: "degraded",
        progress: retainedProgress(record.lastProgress),
        reliability: missing("rechecking"),
        explanation: "Selected vehicle is temporarily missing; last accepted progress retained within the grace window.",
      });
    }
    // Terminal by design: a lost session never picks a replacement vehicle,
    // in either matching mode. Choosing the wrong bus is the one mistake a
    // ride cannot repair afterwards.
    return this.view(record, {
      state: "lost",
      progress: retainedProgress(record.lastProgress),
      reliability: missing("lost"),
      explanation: "Selected vehicle has been missing beyond the bounded grace window; automatic rematching is disabled.",
    });
  }

  /**
   * Expiry is decided here, not in the store, so a rider who comes back after
   * the window gets `410 SESSION_EXPIRED` rather than a `404` they cannot tell
   * apart from a mistyped id.
   */
  private async requireSession(id: string): Promise<LoadedSession> {
    const stored = await this.store.load(id);
    if (!stored) throw new SessionNotFoundError();
    if (stored.session.expiresAtMs <= this.now().getTime()) {
      await this.store.delete(id);
      throw new SessionExpiredError();
    }
    return { record: toRecord(stored.session), version: stored.version };
  }

  private view(
    record: SessionRecord,
    state: {
      state: JourneySessionState;
      trackingIntegrity?: TrackingIntegrity;
      explanation: string;
      progress?: JourneyProgressView;
      candidates?: RankedCandidate[];
      vehicleChoice?: VehicleChoiceView;
      shadowSelection?: ShadowSelectionView;
      sourceFreshness?: ReadonlyMap<string, SourceFreshnessEvidence>;
      providerRead?: { state: "failed"; consecutiveFailures: number };
      reliability?: RideReliabilityView;
    },
  ): JourneySessionView {
    return {
      id: record.id,
      routeId: record.routeId,
      cityCode: record.cityCode,
      boardingStop: { ...record.boardingStop },
      destinationStop: { ...record.destinationStop },
      directionCode: record.directionCode,
      riderState: record.riderState ?? "waiting_at_stop",
      language: record.language ?? "ko",
      selectedVehicleId: record.selectedVehicleId,
      selectionMode: record.selectionMode,
      matchConfidence: record.matchConfidence,
      state: state.state,
      ...(state.trackingIntegrity ? { trackingIntegrity: state.trackingIntegrity } : {}),
      progress: state.progress,
      candidates: state.candidates,
      ...(state.vehicleChoice ? { vehicleChoice: state.vehicleChoice } : {}),
      explanation: state.explanation,
      matchingMode: this.matchingMode,
      ...(state.shadowSelection ? { shadowSelection: state.shadowSelection } : {}),
      ...(state.sourceFreshness && state.sourceFreshness.size > 0
        ? { sourceFreshness: Object.fromEntries(state.sourceFreshness) }
        : {}),
      ...(state.providerRead ? { providerRead: state.providerRead } : {}),
      ...(state.reliability ? { reliability: state.reliability } : {}),
      createdAt: new Date(record.createdAtMs).toISOString(),
      updatedAt: new Date(record.updatedAtMs).toISOString(),
      expiresAt: new Date(record.expiresAtMs).toISOString(),
    };
  }

}

/**
 * The persisted shape and the working shape differ in exactly one place:
 * `cadenceHistory` is a `Map` in memory and an entry array on disk.
 * `JSON.stringify` silently turns a `Map` into `{}`, so both directions are
 * written out by hand rather than trusted to a serializer.
 */
function toStored(record: SessionRecord): StoredJourneySession {
  return {
    schemaVersion: JOURNEY_SESSION_SCHEMA_VERSION,
    id: record.id,
    routeId: record.routeId,
    cityCode: record.cityCode,
    boardingStopSequence: record.boardingStopSequence,
    destinationStopSequence: record.destinationStopSequence,
    ...(record.directionCode === undefined ? {} : { directionCode: record.directionCode }),
    ...(record.riderState === undefined ? {} : { riderState: record.riderState }),
    ...(record.language === undefined ? {} : { language: record.language }),
    stops: record.stops,
    boardingStop: record.boardingStop,
    destinationStop: record.destinationStop,
    ...(record.selectedVehicleId === undefined ? {} : { selectedVehicleId: record.selectedVehicleId }),
    ...(record.selectionMode === undefined ? {} : { selectionMode: record.selectionMode }),
    matchConfidence: record.matchConfidence,
    createdAtMs: record.createdAtMs,
    updatedAtMs: record.updatedAtMs,
    expiresAtMs: record.expiresAtMs,
    ...(record.lastObservation === undefined ? {} : { lastObservation: record.lastObservation }),
    ...(record.lastProgress === undefined ? {} : { lastProgress: record.lastProgress }),
    cadenceHistory: [...record.cadenceHistory],
    consecutiveProviderFailures: record.consecutiveProviderFailures,
    ...(record.pendingPassage === undefined ? {} : { pendingPassage: record.pendingPassage }),
    ...(record.stepSinceMs === undefined ? {} : { stepSinceMs: record.stepSinceMs }),
    ...(record.passage === undefined ? {} : { passage: record.passage }),
    ...(record.boardingWatch === undefined ? {} : { boardingWatch: record.boardingWatch }),
    ...(record.liveActivityPush === undefined ? {} : { liveActivityPush: record.liveActivityPush }),
  };
}

function toRecord(session: StoredJourneySession): SessionRecord {
  return {
    id: session.id,
    routeId: session.routeId,
    cityCode: session.cityCode,
    boardingStopSequence: session.boardingStopSequence,
    destinationStopSequence: session.destinationStopSequence,
    ...(session.directionCode === undefined ? {} : { directionCode: session.directionCode }),
    ...(session.riderState === undefined ? {} : { riderState: session.riderState }),
    ...(session.language === undefined ? {} : { language: session.language }),
    stops: session.stops,
    boardingStop: session.boardingStop,
    destinationStop: session.destinationStop,
    ...(session.selectedVehicleId === undefined ? {} : { selectedVehicleId: session.selectedVehicleId }),
    ...(session.selectionMode === undefined ? {} : { selectionMode: session.selectionMode }),
    matchConfidence: session.matchConfidence,
    createdAtMs: session.createdAtMs,
    updatedAtMs: session.updatedAtMs,
    expiresAtMs: session.expiresAtMs,
    ...(session.lastObservation === undefined ? {} : { lastObservation: session.lastObservation }),
    ...(session.lastProgress === undefined ? {} : { lastProgress: session.lastProgress }),
    cadenceHistory: new Map(session.cadenceHistory),
    consecutiveProviderFailures: session.consecutiveProviderFailures,
    ...(session.pendingPassage === undefined ? {} : { pendingPassage: session.pendingPassage }),
    ...(session.stepSinceMs === undefined ? {} : { stepSinceMs: session.stepSinceMs }),
    ...(session.passage !== undefined
      ? { passage: session.passage }
      // Every decision since the directed matcher stores its memory, so a row
      // that has been polled (it has cadence history) but carries none was
      // written before it existed. Starting an empty memory would forget any
      // bus that reached the stop earlier in the session, so the session is
      // withheld for good instead.
      : session.cadenceHistory.length > 0
        ? { passage: { offsets: {}, withheld: { reason: "passage_memory_unavailable", at: new Date(session.updatedAtMs).toISOString() } } }
        : {}),
    ...(session.boardingWatch === undefined ? {} : { boardingWatch: session.boardingWatch }),
    ...(session.liveActivityPush === undefined ? {} : { liveActivityPush: session.liveActivityPush }),
  };
}

/** Bounded: a session written this often by others is answered as busy, not retried forever. */
const PUSH_TOKEN_WRITE_ATTEMPTS = 3;

/** APNs device tokens are hexadecimal; the bounds are those `liveActivityRequest` enforces. */
const PUSH_TOKEN_PATTERN = /^[0-9a-f]{16,512}$/;

export interface LiveActivityRegistration {
  sessionId: string;
  liveActivityPush: { registered: true; fingerprint: string; registeredAt: string };
}

function registrationView(record: SessionRecord): LiveActivityRegistration {
  const push = record.liveActivityPush!;
  return {
    sessionId: record.id,
    liveActivityPush: { registered: true, fingerprint: push.fingerprint, registeredAt: new Date(push.registeredAtMs).toISOString() },
  };
}

function parsePushToken(value: unknown): string {
  if (!value || typeof value !== "object" || Array.isArray(value)) throw new SessionInputError("JSON object required");
  const token = (value as Record<string, unknown>).pushToken;
  if (typeof token !== "string") throw new SessionInputError("pushToken is required");
  const normalized = token.trim().toLowerCase();
  // The message never echoes the value: a near-miss token is still a token.
  if (!PUSH_TOKEN_PATTERN.test(normalized)) throw new SessionInputError("pushToken must be 16 to 512 hexadecimal characters");
  return normalized;
}

export class SessionInputError extends Error {
  readonly code = "INVALID_INPUT";
}

export class SessionNotFoundError extends Error {
  readonly code = "SESSION_NOT_FOUND";

  constructor() {
    super("journey session not found");
  }
}

export class SessionExpiredError extends Error {
  readonly code = "SESSION_EXPIRED";

  constructor() {
    super("journey session expired");
  }
}

/** Other requests kept winning the session's compare-and-set. The caller may retry. */
export class SessionWriteConflictError extends Error {
  readonly code = "SESSION_WRITE_CONFLICT";

  constructor() {
    super("journey session is being updated by other requests; retry");
  }
}

/** A generated session id already existed. Never expected; never overwritten. */
export class SessionIdCollisionError extends Error {
  readonly code = "SESSION_ID_COLLISION";

  constructor() {
    super("generated session id already exists");
  }
}

/** Throws `SessionInputError` for a body `create` would refuse, before anything is spent on it. */
export function validateSessionInput(value: unknown): void {
  parseSessionInput(value);
}

function parseSessionInput(value: unknown): SessionInput {
  if (!value || typeof value !== "object" || Array.isArray(value)) throw new SessionInputError("JSON object required");
  const input = value as Record<string, unknown>;
  const routeId = requiredText(input.routeId, "routeId");
  if (!SESSION_ROUTE_ID_PATTERN.test(routeId)) throw new SessionInputError("routeId is not a route id");
  const cityCode = requiredText(input.cityCode, "cityCode");
  if (!SESSION_CITY_CODE_PATTERN.test(cityCode)) throw new SessionInputError("cityCode is not a city code");
  const boardingStopSequence = positiveInteger(input.boardingStopSequence, "boardingStopSequence");
  const destinationStopSequence = positiveInteger(input.destinationStopSequence, "destinationStopSequence");
  const directionCode = input.directionCode === undefined ? undefined : boundedText(input.directionCode, "directionCode");
  const riderState = parseRiderState(input.riderState);
  const language = parseLanguage(input.language);
  return {
    routeId,
    cityCode,
    boardingStopSequence,
    destinationStopSequence,
    directionCode,
    ...(riderState === undefined ? {} : { riderState }),
    ...(language === undefined ? {} : { language }),
  };
}

function parseRiderState(value: unknown): RiderState | undefined {
  if (value === undefined) return undefined;
  if (value === "waiting_at_stop" || value === "on_board") return value;
  throw new SessionInputError("riderState must be waiting_at_stop or on_board");
}

function parseLanguage(value: unknown): JourneyLanguage | undefined {
  if (value === undefined) return undefined;
  if (typeof value === "string" && (JOURNEY_LANGUAGES as readonly string[]).includes(value)) return value as JourneyLanguage;
  throw new SessionInputError(`language must be one of ${JOURNEY_LANGUAGES.join(", ")}`);
}

function parseVehicleConfirmation(value: unknown): string {
  if (!value || typeof value !== "object" || Array.isArray(value)) throw new SessionInputError("JSON object required");
  return boundedText((value as Record<string, unknown>).vehicleId, "vehicleId");
}

/** Required text no longer than `SESSION_TEXT_MAX_LENGTH`, so a row never stores an arbitrary blob. */
function boundedText(value: unknown, field: string): string {
  const text = requiredText(value, field);
  if (text.length > SESSION_TEXT_MAX_LENGTH) throw new SessionInputError(`${field} is too long`);
  return text;
}

function requiredText(value: unknown, field: string): string {
  if (typeof value !== "string" || !value.trim()) throw new SessionInputError(`${field} is required`);
  return value.trim();
}

function positiveInteger(value: unknown, field: string): number {
  if (typeof value !== "number" || !Number.isInteger(value) || value <= 0) {
    throw new SessionInputError(`${field} must be a positive integer`);
  }
  return value;
}

function routeRequest(input: SessionInput): RouteRequest {
  return { routeId: input.routeId, cityCode: input.cityCode };
}

function resolveStop(
  observation: VehicleObservation,
  stops: StopOnRoute[],
  radiusMeters: number,
): { stop: StopOnRoute; source: "provider_stop_sequence" | "near_stop_estimate" } | undefined {
  if (observation.stopSequence !== undefined && Number.isInteger(observation.stopSequence)) {
    const stop = stops.find((candidate) => candidate.sequence === observation.stopSequence);
    if (stop) return { stop, source: "provider_stop_sequence" };
  }
  if (!Number.isFinite(observation.latitude) || !Number.isFinite(observation.longitude)) return undefined;

  let nearest: { stop: StopOnRoute; meters: number } | undefined;
  for (const stop of stops) {
    if (!Number.isFinite(stop.latitude) || !Number.isFinite(stop.longitude)) continue;
    const meters = distanceMeters(
      { latitude: observation.latitude as number, longitude: observation.longitude as number },
      { latitude: stop.latitude as number, longitude: stop.longitude as number },
    );
    if (!nearest || meters < nearest.meters) nearest = { stop, meters };
  }
  if (!nearest || nearest.meters > radiusMeters) return undefined;
  return { stop: nearest.stop, source: "near_stop_estimate" };
}

const CONFIRMATION_ZONES: Record<RiderState, ReadonlySet<string>> = {
  waiting_at_stop: new Set(["boarding_stop_unresolved", "approaching", "approaching_across_loop_seam", "route_progress_unknown"]),
  on_board: new Set(["boarding_stop_unresolved", "departed_within_on_board_window", "route_progress_unknown"]),
};

/**
 * The buses a rider could be boarding (waiting) or riding (on board), nearest
 * to the boarding stop first; a bus whose stop is unknown goes last. Whether
 * the matcher would have selected one is irrelevant here: the rider decides.
 */
export function confirmationCandidates(ranked: RankedCandidate[], riderState: RiderState): RankedCandidate[] {
  const zones = CONFIRMATION_ZONES[riderState];
  return ranked
    .filter((candidate) => !candidate.rejectedReasons.includes("wrong_route") && candidate.zone !== undefined && zones.has(candidate.zone))
    .sort(nearestTheStopFirst);
}

/**
 * The buses a rider at `rider_identifies` readiness is shown: every bus of this
 * route variant in the latest provider read, minus those its stop sequence
 * places where the rider can no longer be boarding (two or more stops past the
 * stop for a waiting rider, two or more before it for one on board). Ordered
 * by stop count to the boarding stop, then vehicle id; a bus with no usable
 * stop, or listed twice, goes last with no count.
 *
 * Pure position from the provider's own stop sequence (`classifyRouteProgress`
 * on this snapshot alone). Deliberately not the matcher's output: no score, no
 * cadence verdict, no passage memory, no remembered positions and no approach
 * window, so the order cannot carry the matcher's hidden pick (issue #80).
 * After a withdrawal the rider may be on the bus that reached the stop first,
 * so a waiting rider is also shown buses just past it, within the on-board window.
 */
export function riderVisibleVehicles(
  vehicles: readonly VehicleObservation[],
  session: { routeId: string; stops: StopOnRoute[]; boardingStop: StopOnRoute; riderState?: RiderState },
  options: { includeJustDeparted?: boolean } = {},
): RiderVisibleVehicle[] {
  const riderState = session.riderState ?? "waiting_at_stop";
  const boarding = session.boardingStop.sequence;
  const topology = routeTopologyFacts(session.stops, boarding);
  const shape = { loop: topology.loop, cycleLength: topology.cycleLength, sequences: topology.sequences };
  const rows = vehicles.filter((vehicle) => vehicle.routeId === session.routeId);
  const listed = new Map<string, number>();
  for (const row of rows) listed.set(row.vehicleId, (listed.get(row.vehicleId) ?? 0) + 1);
  const visible = new Map<string, RiderVisibleVehicle>();
  for (const row of rows) {
    if (visible.has(row.vehicleId)) continue;
    if ((listed.get(row.vehicleId) ?? 0) > 1) {
      visible.set(row.vehicleId, { vehicleId: row.vehicleId });
      continue;
    }
    const facts = classifyRouteProgress(row.stopSequence, boarding, riderState, shape);
    if (riderState === "on_board") {
      if (facts.zone === "not_yet_at_boarding_stop") continue;
      visible.set(row.vehicleId, {
        vehicleId: row.vehicleId,
        ...(facts.backward === undefined ? {} : { stopsPast: facts.backward }),
      });
      continue;
    }
    if (facts.zone === "departed") {
      const past = facts.backward;
      if (!options.includeJustDeparted || past === undefined || past > DIRECTED_MATCHER_POLICY_V1.onBoardWindowStops) continue;
      visible.set(row.vehicleId, { vehicleId: row.vehicleId, stopsPast: past });
      continue;
    }
    visible.set(row.vehicleId, {
      vehicleId: row.vehicleId,
      ...(facts.forward === undefined ? {} : { stopsAway: facts.forward }),
    });
  }
  const distance = (vehicle: RiderVisibleVehicle) => vehicle.stopsAway ?? vehicle.stopsPast ?? Number.POSITIVE_INFINITY;
  return [...visible.values()]
    .sort((left, right) => distance(left) - distance(right) || left.vehicleId.localeCompare(right.vehicleId))
    .slice(0, RIDER_VISIBLE_VEHICLE_LIMIT);
}

/** A bus whose stop is unknown goes last; ties go to the vehicle id. */
function nearestTheStopFirst(left: RankedCandidate, right: RankedCandidate): number {
  const a = left.stopOffset === undefined ? Number.POSITIVE_INFINITY : Math.abs(left.stopOffset);
  const b = right.stopOffset === undefined ? Number.POSITIVE_INFINITY : Math.abs(right.stopOffset);
  return a - b || left.vehicleId.localeCompare(right.vehicleId);
}

/**
 * After a withdrawal the rider may still be waiting, or may be riding the bus
 * that reached the stop first: a bus that has just left the stop is offered
 * too, which a waiting rider's confirmation list otherwise never does. Round a
 * loop, how far a bus is past the stop is counted across the seam, where the
 * closing stop is labelled as the first (finding R34).
 */
function withdrawalCandidates(ranked: RankedCandidate[], record: SessionRecord): RankedCandidate[] {
  const zones = CONFIRMATION_ZONES.waiting_at_stop;
  const topology = routeTopologyFacts(record.stops, record.boardingStop.sequence);
  const lap = topology.cycleLength;
  const around = (offset: number) => ((offset % lap) + lap) % lap;
  const past = (offset: number) => (topology.loop ? around(offset) : offset);
  const distance = (candidate: RankedCandidate) => (candidate.stopOffset === undefined
    ? Number.POSITIVE_INFINITY
    : topology.loop ? Math.min(around(candidate.stopOffset), around(-candidate.stopOffset)) : Math.abs(candidate.stopOffset));
  return ranked
    .filter((candidate) => !candidate.rejectedReasons.includes("wrong_route") && candidate.zone !== undefined
      && (zones.has(candidate.zone) || (candidate.stopOffset !== undefined
        && past(candidate.stopOffset) >= 1 && past(candidate.stopOffset) <= DIRECTED_MATCHER_POLICY_V1.onBoardWindowStops)))
    .sort((left, right) => distance(left) - distance(right) || left.vehicleId.localeCompare(right.vehicleId));
}

/**
 * The watch starts from the matcher's memory at the moment of selection, split
 * into the selected bus and every other bus. A standing reason is never carried
 * into it: the matcher selected, so there was none.
 */
function startBoardingWatch(passage: PassageMemory | undefined, selectedVehicleId: string): BoardingWatch {
  const half = (selected: boolean): PassageMemory => {
    const keep = ([vehicleId]: [string, unknown]) => (vehicleId === selectedVehicleId) === selected;
    const unknownProgress = Object.fromEntries(Object.entries(passage?.unknownProgress ?? {}).filter(keep));
    return {
      offsets: Object.fromEntries(Object.entries(passage?.offsets ?? {}).filter(keep)),
      initial: passage?.initial ?? [],
      ...(Object.keys(unknownProgress).length > 0 ? { unknownProgress } : {}),
    };
  };
  // Selected, the bus was at one place: the one its selection read.
  const seen = passage?.offsets[selectedVehicleId];
  const offset = seen?.last ?? seen?.max;
  return {
    others: half(false),
    selected: half(true),
    ...(offset !== undefined && seen?.lastSeenAt !== undefined ? { selectedPlace: { offset, at: seen.lastSeenAt } } : {}),
  };
}

/**
 * Where the selected bus is in this snapshot, if at one place on this route.
 * Listed twice, also under another route, or with no stop, it is at no place
 * that can be trusted, as the matcher itself holds (finding R31).
 */
function placeOfSelected(record: SessionRecord, vehicles: VehicleObservation[], selectedId: string): PositionFacts | undefined {
  const rows = vehicles.filter((vehicle) => vehicle.vehicleId === selectedId);
  if (rows.length === 0 || rows.some((row) => row.routeId !== record.routeId)) return undefined;
  if (new Set(rows.map((row) => row.stopSequence)).size !== 1) return undefined;
  const topology = routeTopologyFacts(record.stops, record.boardingStop.sequence);
  const facts = classifyRouteProgress(rows[0]!.stopSequence, record.boardingStop.sequence, "waiting_at_stop", topology);
  return facts.offset === undefined ? undefined : facts;
}

/** Before the stop: on a loop, the shorter way round. Where a crossing is measured from (finding R42). */
function beforeTheStop(place: PositionFacts): boolean {
  return place.forward !== undefined && (place.backward === undefined || place.forward < place.backward);
}

/**
 * Past the stop now, no faster since the last sighting at one place before it
 * than the matcher's motion model allows (one stop plus one per 15 s), and,
 * round a loop, not what a reading up to two stops back would also show: the
 * only crossing that shows the selected bus's arrival (findings R31, R42).
 */
function crossedTheStop(
  record: SessionRecord,
  last: BoardingWatch["selectedPlace"],
  now: PositionFacts,
  at: Date,
): boolean {
  if (last === undefined || now.backward === undefined || now.backward < 2) return false;
  const thenMs = Date.parse(last.at);
  // A time that cannot be read, or lies after now, bounds nothing; unbounded,
  // every crossing would be possible, and none is shown.
  if (!Number.isFinite(thenMs) || thenMs > at.getTime()) return false;
  const reach = 1 + Math.floor((at.getTime() - thenMs) / 1_000 / DIRECTED_MATCHER_POLICY_V1.rememberedSecondsPerStop);
  const topology = routeTopologyFacts(record.stops, record.boardingStop.sequence);
  const lap = topology.cycleLength;
  const toStopThen = topology.loop ? ((-last.offset % lap) + lap) % lap : -last.offset;
  const through = toStopThen + now.backward;
  return toStopThen >= 1 && through <= reach && (!topology.loop || lap - through > 2);
}

function withoutWithheld(passage: PassageMemory): PassageMemory {
  const { withheld: _withheld, ...rest } = passage;
  return rest;
}

function progressPhase(delta: number): JourneyProgressPhase {
  if (delta < 0) return "passed_destination";
  if (delta === 0) return "arrived";
  if (delta === 1) return "next_stop";
  if (delta === 2) return "approaching";
  return "active";
}

function stateFromProgress(progress: JourneyProgressView): JourneySessionState {
  if (progress.phase === "arrived") return "arrived";
  if (progress.phase === "passed_destination") return "passed_destination";
  return "tracking";
}

function retainedProgress(progress: JourneyProgressView | undefined): JourneyProgressView | undefined {
  if (!progress) return undefined;
  return { ...progress, source: "retained_last_known" };
}

function positiveDuration(value: number | undefined, fallback: number, field: string): number {
  if (value === undefined) return fallback;
  if (!Number.isFinite(value) || value <= 0) throw new RangeError(`${field} must be a positive finite number`);
  return value;
}
