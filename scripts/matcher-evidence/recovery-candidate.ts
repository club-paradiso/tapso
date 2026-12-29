/**
 * EXPERIMENTAL, OFFLINE ONLY. Never import into serving code. The production
 * matcher and gate are unchanged. A conservative veto, not a new ranking:
 * receipt-time evidence cannot locate a missing or delayed competitor, nor
 * prove that a closing gap will not reverse the arrival order.
 */
import type { MatchRequest, MatchResult, PassageMemory } from "../../services/api/src/domain.ts";
import { assertDirectedInvariant, matchVehicleWithSourceFreshness, routeTopologyFacts } from "../../services/api/src/matching.ts";
import type { SourceFreshnessEvidence } from "../../services/api/src/sourceFreshness.ts";

export const RECOVERY_CANDIDATE_POLICY = "offline-recovery-veto-v1";
export const RECOVERY_MISSING_POLICY = "offline-recovery-missing-only-v1";
export const RECOVERY_LAG_POLICY = "offline-recovery-lag-only-v1";

export function recoveryCandidate(request: MatchRequest, freshness: ReadonlyMap<string, SourceFreshnessEvidence>): MatchResult {
  return experimentalRecovery(request, freshness, true, true, RECOVERY_CANDIDATE_POLICY);
}

export function recoveryMissingCandidate(request: MatchRequest, freshness: ReadonlyMap<string, SourceFreshnessEvidence>): MatchResult {
  return experimentalRecovery(request, freshness, true, false, RECOVERY_MISSING_POLICY);
}

export function recoveryLagCandidate(request: MatchRequest, freshness: ReadonlyMap<string, SourceFreshnessEvidence>): MatchResult {
  return experimentalRecovery(request, freshness, false, true, RECOVERY_LAG_POLICY);
}

function experimentalRecovery(request: MatchRequest, freshness: ReadonlyMap<string, SourceFreshnessEvidence>,
  missing: boolean, lag: boolean, policyVersion: string): MatchResult {
  const base = matchVehicleWithSourceFreshness(request, freshness);
  const labelled = { ...base, policyVersion };
  // Do not add a veto on-board, on loops, on ambiguous topology, or to provider-time-only approaches.
  const prior = request.passage;
  if (request.riderState === "on_board" || !request.stops?.length || !prior || !base.passage) return labelled;
  const topology = routeTopologyFacts(request.stops, request.boardingStopSequence);
  if (topology.loop || !topology.boardingStopFound || topology.boardingStopRepeats || topology.sequenceConflict) return labelled;
  if (prior.withheld || prior.contestedApproach || base.passage.withheld || base.passage.contestedApproach) return labelled;

  // Only distinct, unambiguously placed same-route receipt-time vehicles.
  const positions = new Map<string, Set<string>>();
  for (const row of request.candidates) {
    const current = positions.get(row.vehicleId) ?? new Set<string>();
    current.add(JSON.stringify([row.routeId, row.stopSequence ?? null, row.timestampSource ?? null]));
    positions.set(row.vehicleId, current);
  }
  const approach = new Map<string, number>();
  for (const row of request.candidates) {
    if (row.routeId !== request.routeId || row.timestampSource !== "unavailable"
        || row.stopSequence === undefined || !topology.sequences.has(row.stopSequence)
        || positions.get(row.vehicleId)?.size !== 1) continue;
    const offset = row.stopSequence - request.boardingStopSequence;
    if (offset < 0) approach.set(row.vehicleId, offset);
  }

  // A shrinking observed gap between two receipt-time approaches signals
  // uncertain ordering even outside the selectable window. Keep it, as F24
  // keeps a close contest, rather than forgetting it when a later gap opens.
  // This is intentionally pessimistic: discretized stop updates can also
  // shrink a gap without overtaking. Measure lost correct coverage.
  const pair = [...approach].sort((a, b) => b[1] - a[1] || a[0].localeCompare(b[0])).slice(0, 2);
  const previous = (id: string) => prior.offsets[id]?.last ?? prior.offsets[id]?.max;
  let reason: string | undefined;
  if (lag && pair.length === 2) {
    const [leader, follower] = pair as [[string, number], [string, number]];
    const l = previous(leader[0]), f = previous(follower[0]);
    if (l !== undefined && f !== undefined && l < 0 && f < 0 && l >= f
        && leader[1] >= l && follower[1] >= f && l - f > leader[1] - follower[1]) {
      reason = "experimental_approach_gap_closing";
    }
  }

  if (!reason && base.status === "matched" && base.selectedVehicleId && approach.has(base.selectedVehicleId)) {
    // A previously observed approaching competitor is missing now. The old
    // 15 s/stop extrapolation is an assumption, not a physical speed bound.
    // Do not turn that absence into certainty even if the margin permits it.
    const currentIds = new Set(request.candidates.filter(row => row.routeId === request.routeId).map(row => row.vehicleId));
    if (missing && Object.entries(prior.offsets).some(([id, range]) =>
      id !== base.selectedVehicleId && (range.last ?? range.max) < 0 && !currentIds.has(id))) {
      reason = "experimental_approaching_competitor_missing";
    } else if (lag && [...approach.keys()].some(id => id !== base.selectedVehicleId && freshness.get(id)?.state !== "fresh")) {
      // Fresh receipts of the leader are not evidence of a competitor's
      // progress. Do not permanently latch this alone: it can regain cadence.
      const transient = "experimental_competitor_cadence_uncertain";
      return veto(request, labelled, transient, base.passage);
    }
  }

  if (!reason) return labelled;
  const passage: PassageMemory = { ...base.passage, withheld: { reason, at: request.now } };
  return veto(request, labelled, reason, passage);
}

function veto(request: MatchRequest, base: MatchResult, reason: string, passage: PassageMemory): MatchResult {
  const { selectedVehicleId: _selected, ...rest } = base;
  const abstentionReasons = [...new Set([...(base.abstentionReasons ?? []), reason])].sort();
  const result: MatchResult = {
    ...rest,
    status: base.status === "matched" ? "ambiguous" : base.status,
    confidence: base.status === "matched" ? "low" : base.confidence,
    explanation: base.status === "matched" ? "Experimental offline veto: " + reason : base.explanation,
    abstentionReasons, passage,
  };
  assertDirectedInvariant(request, result);
  return result;
}
