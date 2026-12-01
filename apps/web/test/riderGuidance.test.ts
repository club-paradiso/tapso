/**
 * Parity with `RideGuidanceTests.swift`, `LiveSessionInterpreterTests.swift`
 * and `LivePollingPolicyTests.swift`: the web says the same moment the iPhone
 * says for the same server answer, and fails closed the same way.
 */
import assert from "node:assert/strict";
import test from "node:test";
import {
  countPresentation,
  guidance,
  guidanceForRide,
  moment,
  pollInterval,
  POLL_FAR_MS,
  POLL_NEAR_MS,
  POLL_RECOVERY_MS,
  proposals,
  rideSignal,
  signal,
  type DataFreshness,
  type JourneyState,
  type RideMoment,
} from "../src/rider/core/guidance.ts";
import type { JourneySessionView } from "../src/rider/core/api.ts";

const m = (phase: JourneyState, remaining: number, freshness: DataFreshness = "fresh", extra: { offline?: boolean; passed?: boolean; estimated?: boolean } = {}) =>
  moment(signal({ phase, remainingStops: remaining, freshness, isOffline: extra.offline ?? false, destinationPassed: extra.passed ?? false, isEstimated: extra.estimated ?? false }));

test("two, one and zero stops are distinct moments", () => {
  assert.equal(m("active", 8), "riding");
  assert.equal(m("active", 3), "riding");
  assert.equal(m("approachingDestination", 2), "prepare");
  assert.equal(m("nextStopIsDestination", 1), "nextStop");
  assert.equal(m("arrived", 0), "arrived");
});

test("phase and count disagreement fails closed", () => {
  assert.equal(m("nextStopIsDestination", 2), "checking");
  assert.equal(m("arrived", 1), "checking");
  assert.equal(m("approachingDestination", 1), "checking");
  assert.equal(m("active", 2), "checking");
  assert.equal(m("active", -1), "checking");
});

test("stale or aging data never escalates", () => {
  assert.equal(m("nextStopIsDestination", 1, "stale"), "delayed");
  assert.equal(m("arrived", 0, "stale"), "delayed");
  assert.equal(m("approachingDestination", 2, "aging"), "delayed");
  assert.equal(m("dataStale", 4), "delayed");
  assert.equal(m("active", 8, "unknown"), "checking");
  assert.equal(m("vehicleRecovery", 4), "checking");
});

test("offline outranks every other ride state, except an ended ride", () => {
  assert.equal(m("nextStopIsDestination", 1, "fresh", { offline: true }), "offline");
  assert.equal(m("vehicleTemporarilyLost", 3, "stale", { offline: true }), "offline");
  assert.equal(m("completed", 0, "fresh", { offline: true }), "ended");
});

test("passed destination is its own moment, not an arrival", () => {
  const passed = guidance(signal({ phase: "arrived", remainingStops: 0, freshness: "fresh", destinationPassed: true }));
  assert.equal(passed.moment, "passedDestination");
  assert.equal(passed.recovery, "getOffAndReturn");
  assert.equal(m("arrived", 0, "stale", { passed: true }), "delayed");
  assert.equal(m("active", 4, "fresh", { passed: true }), "checking");
});

test("the count is live only when it is safe to act on", () => {
  assert.equal(countPresentation("riding"), "live");
  assert.equal(countPresentation("nextStop"), "live");
  assert.equal(countPresentation("delayed"), "lastKnown");
  assert.equal(countPresentation("vehicleLost"), "lastKnown");
  assert.equal(countPresentation("checking"), "hidden");
  assert.equal(countPresentation("passedDestination"), "hidden");
});

test("milestones require exact, fresh, online agreement for every input", () => {
  const phases: JourneyState[] = ["active", "approachingDestination", "nextStopIsDestination", "arrived", "dataAging", "dataStale", "vehicleTemporarilyLost", "vehicleRecovery"];
  const exact: Partial<Record<JourneyState, number>> = { approachingDestination: 2, nextStopIsDestination: 1, arrived: 0 };
  for (const phase of phases) {
    for (const remaining of [-1, 0, 1, 2, 3, 6]) {
      for (const freshness of ["fresh", "aging", "stale", "unknown"] as DataFreshness[]) {
        for (const isOffline of [false, true]) {
          const result = guidance(signal({ phase, remainingStops: remaining, freshness, isOffline }));
          if (result.milestone) {
            assert.equal(freshness, "fresh");
            assert.equal(isOffline, false);
            assert.equal(exact[phase], remaining, `${phase} ${remaining}`);
          }
        }
      }
    }
  }
});

test("every moment has its own copy keys", () => {
  const moments: RideMoment[] = ["riding", "prepare", "nextStop", "arrived", "passedDestination", "delayed", "vehicleLost", "offline", "checking", "ended"];
  const headlines = new Set<string>();
  for (const value of moments) headlines.add(`ride.${value}.headline`);
  assert.equal(headlines.size, moments.length);
});

test("an estimated count stays marked and never reaches a milestone", () => {
  const riding = guidance(signal({ phase: "active", remainingStops: 5, freshness: "fresh", isEstimated: true }));
  assert.equal(riding.trust, "estimated");
  assert.equal(riding.copy.headline, "ride.predicted.headline");
  assert.equal(m("nextStopIsDestination", 1, "fresh", { estimated: true }), "checking");
});

test("waiting for the bus is not riding: no milestone before boarding", () => {
  // Ride of 3 stops; the bus is still 4 stops from the destination, so 1 before boarding.
  const waiting = guidanceForRide(signal({ phase: "active", remainingStops: 4, freshness: "fresh" }), 3);
  assert.equal(waiting.stopsBeforeBoarding, 1);
  assert.equal(waiting.copy.headline, "ride.waiting.headline");
  assert.equal(waiting.milestone, null);
  // A 1-stop ride whose bus is 1 stop out would otherwise read "prepare".
  const early = guidanceForRide(signal({ phase: "approachingDestination", remainingStops: 2, freshness: "fresh" }), 1);
  assert.equal(early.moment, "riding");
  assert.equal(early.milestone, null);
  // Once aboard the count is the ride's.
  const aboard = guidanceForRide(signal({ phase: "approachingDestination", remainingStops: 2, freshness: "fresh" }), 5);
  assert.equal(aboard.moment, "prepare");
  // A degraded moment keeps its calm copy but still says the bus is not here yet.
  const delayed = guidanceForRide(signal({ phase: "dataStale", remainingStops: 6, freshness: "stale" }), 3);
  assert.equal(delayed.moment, "delayed");
  assert.equal(delayed.stopsBeforeBoarding, 3);
});

/* -------------------------------------------------- reading a server view */

function view(partial: Partial<JourneySessionView>): JourneySessionView {
  return {
    id: "r2_SYNTHETICSYNTHETICSYNTHETICSYNTHETICSYNTHE",
    routeId: "JEB405136521",
    cityCode: "39",
    boardingStop: { stopId: "S7", name: "SYN-7", sequence: 7 },
    destinationStop: { stopId: "S10", name: "SYN-10", sequence: 10 },
    state: "confirmation_required",
    createdAt: "2026-11-30T00:00:00.000Z",
    updatedAt: "2026-11-30T00:00:00.000Z",
    expiresAt: "2026-11-30T04:00:00.000Z",
    ...partial,
  };
}

test("tracking reads as fresh; anything the server did not establish is checking", () => {
  const tracking = rideSignal(view({ state: "tracking", selectedVehicleId: "V1", progress: { currentStopSequence: 8, remainingStops: 2, phase: "approaching", source: "provider_stop_sequence" } }));
  assert.equal(moment(tracking), "prepare");
  assert.equal(moment(rideSignal(view({ state: "tracking", selectedVehicleId: "V1" }))), "checking", "no progress");
  assert.equal(moment(rideSignal(view({ state: "tracking", progress: { currentStopSequence: 8, remainingStops: 2, phase: "teleported", source: "x" } }))), "checking", "unknown phase");
  assert.equal(moment(rideSignal(view({ state: "awaiting_match" }))), "checking");
});

test("degraded is last-known unless the server says the bus is unavailable", () => {
  const progress = { currentStopSequence: 5, remainingStops: 5, phase: "active", source: "retained_last_known" };
  assert.equal(moment(rideSignal(view({ state: "degraded", progress, reliability: { provider: "temporarily_unavailable", observation: "stale", position: "last_known", vehicle: "rechecking", trust: "rechecking" } }))), "delayed");
  assert.equal(moment(rideSignal(view({ state: "degraded", progress, reliability: { provider: "responding", observation: "stale", position: "unavailable", vehicle: "lost", trust: "unavailable" } }))), "vehicleLost");
  assert.equal(moment(rideSignal(view({ state: "lost", progress }))), "vehicleLost");
  assert.equal(moment(rideSignal(view({ state: "tracking", progress }), true)), "offline");
});

test("passed destination reads as zero remaining and its own moment", () => {
  const passed = rideSignal(view({ state: "passed_destination", progress: { currentStopSequence: 11, remainingStops: -1, phase: "passed_destination", source: "provider_stop_sequence" } }));
  assert.equal(passed.remainingStops, 0);
  assert.equal(moment(passed), "passedDestination");
});

test("vehicle proposals are the server's raw list below confirmation-assisted readiness", () => {
  const session = view({
    vehicleChoice: { presentation: "rider_identifies", readiness: "READY_FOR_SHADOW", vehicles: [{ vehicleId: "제주70자1234", stopsAway: 2 }, { vehicleId: "제주70자5678" }] },
    candidates: [{ vehicleId: "OTHER", stopOffset: -1 }],
  });
  assert.deepEqual(proposals(session), [{ vehicleId: "제주70자1234", stopsAway: 2 }, { vehicleId: "제주70자5678", stopsAway: null }]);
  assert.deepEqual(proposals(session, new Set(["제주70자1234"])).map((p) => p.vehicleId), ["제주70자5678"]);
  assert.deepEqual(proposals({ ...session, selectedVehicleId: "제주70자1234" }), [], "a confirmed ride proposes nothing");
  assert.deepEqual(proposals({ ...session, state: "tracking" }), []);
});

test("a server without vehicleChoice gets its confirmation list, unranked", () => {
  const session = view({ candidates: [{ vehicleId: "A", stopOffset: -2 }, { vehicleId: "B", stopOffset: 1 }, { vehicleId: "C", rejectedReasons: ["wrong_route"] }] });
  assert.deepEqual(proposals(session), [{ vehicleId: "A", stopsAway: 2 }, { vehicleId: "B", stopsAway: null }]);
  assert.deepEqual(proposals({ ...session, state: "awaiting_match" }), [], "an awaiting ranking is not a proposal list");
});

test("polling: far, near, bounded recovery, unavailable stays far", () => {
  assert.equal(pollInterval("live", 8, null), POLL_FAR_MS);
  assert.equal(pollInterval("live", 3, null), POLL_NEAR_MS);
  assert.equal(pollInterval("estimated", 2, null), POLL_NEAR_MS);
  assert.equal(pollInterval("live", -1, null), POLL_FAR_MS);
  assert.equal(pollInterval("rechecking", 2, 30_000), POLL_RECOVERY_MS);
  assert.equal(pollInterval("rechecking", 2, 120_000), POLL_FAR_MS, "the recovery budget runs out");
  assert.equal(pollInterval("rechecking", 2, null), POLL_FAR_MS);
  assert.equal(pollInterval("unavailable", 1, null), POLL_FAR_MS);
});
