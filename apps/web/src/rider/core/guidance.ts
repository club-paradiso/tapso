/**
 * What the rider is told during a ride, decided once.
 *
 * A port of three Swift files that every native surface already obeys:
 * `RideGuidance.swift` (`RideGuidancePolicy`), `LiveSessionInterpreter.swift`
 * and `LivePollingPolicy.swift`. The server decides; this only translates. A
 * get-off moment needs an exact agreement between the journey phase, the
 * remaining-stop count and fresh data. Anything else becomes a calmer state
 * that never alerts.
 */

import type { JourneySessionView } from "./api.ts";

export type JourneyState =
  | "active"
  | "approachingDestination"
  | "nextStopIsDestination"
  | "arrived"
  | "dataAging"
  | "dataStale"
  | "vehicleTemporarilyLost"
  | "vehicleRecovery"
  | "matchingVehicle"
  | "vehicleConfirmationRequired"
  | "completed"
  | "cancelled";

export type DataFreshness = "fresh" | "aging" | "stale" | "unknown";

export type RideMoment =
  | "riding"
  | "prepare"
  | "nextStop"
  | "arrived"
  | "passedDestination"
  | "delayed"
  | "vehicleLost"
  | "offline"
  | "checking"
  | "ended";

export type RideTrust = "live" | "estimated" | "rechecking" | "unavailable";
export type RideCountPresentation = "live" | "lastKnown" | "hidden";
export type RideRecoveryAction = "none" | "keepWatching" | "checkBusDisplay" | "getOffAndReturn" | "finishRide";
export type RideColorRole =
  | "journeyActive"
  | "journeyPrepare"
  | "journeyNext"
  | "journeyArrival"
  | "journeyChecking"
  | "journeyDegraded"
  | "neutral";

export interface RideSignal {
  phase: JourneyState;
  remainingStops: number;
  freshness: DataFreshness;
  destinationPassed: boolean;
  isOffline: boolean;
  isEstimated: boolean;
}

export interface RideCopyKeys {
  headline: string;
  detail: string;
  eyebrow: string;
}

export interface RideGuidance {
  moment: RideMoment;
  trust: RideTrust;
  count: RideCountPresentation;
  colorRole: RideColorRole;
  recovery: RideRecoveryAction;
  copy: RideCopyKeys;
  /** Stops the confirmed bus still has to travel to reach the boarding stop; `null` once the rider can be aboard. */
  stopsBeforeBoarding: number | null;
  /** Only milestones may notify; uncertain states never do. */
  milestone: "prepare" | "nextStop" | "arrived" | null;
}

export function signal(partial: Partial<RideSignal> & Pick<RideSignal, "phase" | "remainingStops" | "freshness">): RideSignal {
  return { destinationPassed: false, isOffline: false, isEstimated: false, ...partial };
}

export function moment(s: RideSignal): RideMoment {
  if (s.phase === "completed" || s.phase === "cancelled") return "ended";
  if (s.remainingStops < 0) return "checking";
  // Offline and a lost bus outrank an estimate.
  if (s.isOffline) return "offline";
  if (s.phase === "vehicleTemporarilyLost") return "vehicleLost";
  if (s.isEstimated) return s.freshness === "fresh" && s.remainingStops > 2 ? "riding" : "checking";
  if (s.freshness === "stale" || s.phase === "dataStale") return "delayed";
  if (s.freshness === "unknown" || s.phase === "vehicleRecovery") return "checking";
  if (s.freshness === "aging" || s.phase === "dataAging") return "delayed";
  if (s.destinationPassed) return s.phase === "arrived" && s.remainingStops === 0 ? "passedDestination" : "checking";
  if (s.phase === "approachingDestination" && s.remainingStops === 2) return "prepare";
  if (s.phase === "nextStopIsDestination" && s.remainingStops === 1) return "nextStop";
  if (s.phase === "arrived" && s.remainingStops === 0) return "arrived";
  if (s.phase === "active" && s.remainingStops >= 3) return "riding";
  return "checking";
}

export function trustFor(m: RideMoment, estimated = false): RideTrust {
  switch (m) {
    case "riding": return estimated ? "estimated" : "live";
    case "prepare": case "nextStop": case "arrived": case "passedDestination": case "ended": return "live";
    case "delayed": case "checking": return "rechecking";
    case "vehicleLost": case "offline": return "unavailable";
  }
}

export function countPresentation(m: RideMoment): RideCountPresentation {
  switch (m) {
    case "riding": case "prepare": case "nextStop": return "live";
    case "delayed": case "vehicleLost": case "offline": return "lastKnown";
    case "arrived": case "passedDestination": case "checking": case "ended": return "hidden";
  }
}

export function colorRole(m: RideMoment): RideColorRole {
  switch (m) {
    case "riding": return "journeyActive";
    case "prepare": return "journeyPrepare";
    case "nextStop": case "passedDestination": return "journeyNext";
    case "arrived": return "journeyArrival";
    case "checking": return "journeyChecking";
    case "delayed": case "vehicleLost": case "offline": return "journeyDegraded";
    case "ended": return "neutral";
  }
}

export function recovery(m: RideMoment): RideRecoveryAction {
  switch (m) {
    case "riding": case "prepare": case "nextStop": case "ended": return "none";
    case "arrived": return "finishRide";
    case "passedDestination": return "getOffAndReturn";
    case "delayed": case "offline": return "checkBusDisplay";
    case "vehicleLost": case "checking": return "keepWatching";
  }
}

function milestone(m: RideMoment): RideGuidance["milestone"] {
  return m === "prepare" || m === "nextStop" || m === "arrived" ? m : null;
}

function copyFor(m: RideMoment): RideCopyKeys {
  return { headline: `ride.${m}.headline`, detail: `ride.${m}.detail`, eyebrow: `ride.${m}.eyebrow` };
}

export function guidance(s: RideSignal): RideGuidance {
  const m = moment(s);
  const estimatedRiding = s.isEstimated && m === "riding";
  return {
    moment: m,
    trust: trustFor(m, estimatedRiding),
    count: countPresentation(m),
    colorRole: colorRole(m),
    recovery: recovery(m),
    copy: estimatedRiding
      ? { headline: "ride.predicted.headline", detail: "ride.predicted.detail", eyebrow: "ride.predicted.eyebrow" }
      : copyFor(m),
    stopsBeforeBoarding: null,
    milestone: milestone(m),
  };
}

/**
 * Stops the confirmed bus still has to travel before it reaches the boarding
 * stop, or `null` once it is there (or the count is unknown).
 */
export function stopsBeforeBoarding(remaining: number, rideLength: number): number | null {
  if (rideLength <= 0 || remaining <= rideLength) return null;
  return remaining - rideLength;
}

/**
 * `guidance` for a ride of `rideLength` stops. While the confirmed bus has not
 * reached the boarding stop the rider is waiting, not riding: nothing alerts.
 */
export function guidanceForRide(s: RideSignal, rideLength: number): RideGuidance {
  const base = guidance(s);
  const ahead = stopsBeforeBoarding(s.remainingStops, rideLength);
  if (ahead === null) return base;
  if (!(base.moment === "riding" || base.moment === "prepare" || base.moment === "nextStop")) {
    if (base.moment === "ended" || base.count === "hidden") return base;
    return { ...base, milestone: null, stopsBeforeBoarding: ahead };
  }
  return {
    moment: "riding",
    trust: trustFor("riding", s.isEstimated),
    count: "live",
    colorRole: colorRole("riding"),
    recovery: recovery("riding"),
    copy: { headline: "ride.waiting.headline", detail: "ride.waiting.detail", eyebrow: s.isEstimated ? "ride.predicted.eyebrow" : "ride.waiting.eyebrow" },
    stopsBeforeBoarding: ahead,
    milestone: null,
  };
}

/* ------------------------------------------------------- session reading */

function wirePhase(wire: string): { state: JourneyState; passed: boolean } | null {
  switch (wire) {
    case "active": return { state: "active", passed: false };
    case "approaching": return { state: "approachingDestination", passed: false };
    case "next_stop": return { state: "nextStopIsDestination", passed: false };
    case "arrived": return { state: "arrived", passed: false };
    case "passed_destination": return { state: "arrived", passed: true };
    default: return null;
  }
}

function checkingSignal(isOffline: boolean): RideSignal {
  return signal({ phase: "vehicleRecovery", remainingStops: -1, freshness: "unknown", isOffline });
}

/**
 * `LiveSessionInterpreter.rideSignal`. Freshness comes from the server's
 * state (`tracking` means the selected bus had fresh cadence evidence on that
 * poll), never from a timestamp re-read on the client: TAGO publishes no
 * observation time.
 */
export function rideSignal(session: Pick<JourneySessionView, "state" | "progress" | "reliability">, isOffline = false): RideSignal {
  const progress = session.progress;
  const remaining = progress?.remainingStops ?? -1;
  const reading = progress ? wirePhase(progress.phase) : null;
  switch (session.state) {
    case "tracking":
    case "arrived":
    case "passed_destination":
      if (!progress || !reading) return checkingSignal(isOffline);
      return signal({
        phase: reading.state,
        remainingStops: reading.passed ? 0 : progress.remainingStops,
        freshness: "fresh",
        destinationPassed: reading.passed,
        isOffline,
      });
    case "degraded":
      if (session.reliability?.trust === "unavailable") {
        return signal({ phase: "vehicleTemporarilyLost", remainingStops: remaining, freshness: "stale", isOffline });
      }
      return signal({
        phase: reading?.state ?? "dataStale",
        remainingStops: remaining,
        freshness: "aging",
        destinationPassed: reading?.passed ?? false,
        isOffline,
      });
    case "lost":
      return signal({ phase: "vehicleTemporarilyLost", remainingStops: remaining, freshness: "stale", isOffline });
    default:
      return checkingSignal(isOffline);
  }
}

/* ---------------------------------------------------------- vehicle choice */

export interface VehicleProposal {
  vehicleId: string;
  stopsAway: number | null;
}

/** Whether the server lets the matcher's list be presented as a suggestion. Silence is "no". */
export function allowsMatcherSuggestion(session: Pick<JourneySessionView, "vehicleChoice">): boolean {
  return session.vehicleChoice?.presentation === "matcher_suggestion";
}

/**
 * Buses the rider can confirm, nearest the stop first, minus any they said
 * were not theirs (`LiveSessionInterpreter.proposals`). Below
 * confirmation-assisted readiness these are the server's raw positions:
 * nothing the matcher ranked or filtered.
 */
export function proposals(
  session: Pick<JourneySessionView, "selectedVehicleId" | "state" | "vehicleChoice" | "candidates">,
  rejected: ReadonlySet<string> = new Set(),
): VehicleProposal[] {
  if (session.selectedVehicleId) return [];
  if (!allowsMatcherSuggestion(session)) {
    if (session.state !== "confirmation_required" && session.state !== "awaiting_match") return [];
    if (session.vehicleChoice) {
      return session.vehicleChoice.vehicles
        .filter((vehicle) => !rejected.has(vehicle.vehicleId))
        .map((vehicle) => ({ vehicleId: vehicle.vehicleId, stopsAway: vehicle.stopsAway ?? null }));
    }
  }
  if (session.state !== "confirmation_required") return [];
  return (session.candidates ?? [])
    .filter((candidate) => !rejected.has(candidate.vehicleId) && !(candidate.rejectedReasons ?? []).includes("wrong_route"))
    .map((candidate) => ({
      vehicleId: candidate.vehicleId,
      stopsAway: typeof candidate.stopOffset === "number" && candidate.stopOffset <= 0 ? -candidate.stopOffset : null,
    }));
}

/* ----------------------------------------------------------------- polling */

export const POLL_FAR_MS = 15_000;
export const POLL_NEAR_MS = 10_000;
export const POLL_RECOVERY_MS = 10_000;
export const RECOVERY_BUDGET_MS = 120_000;
export const NEAR_STOPS = 3;

/**
 * `LivePollingPolicy`: three bands. Faster only near the destination or
 * during a bounded recovery window; an unavailable ride polls at `far`.
 */
export function pollInterval(trust: RideTrust, remainingStops: number, recoveryElapsedMs: number | null): number {
  if (trust === "rechecking") return recoveryElapsedMs !== null && recoveryElapsedMs < RECOVERY_BUDGET_MS ? POLL_RECOVERY_MS : POLL_FAR_MS;
  if (trust === "unavailable") return POLL_FAR_MS;
  return remainingStops >= 0 && remainingStops <= NEAR_STOPS ? POLL_NEAR_MS : POLL_FAR_MS;
}
