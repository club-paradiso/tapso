import type { StopOnRoute } from "./domain.ts";

// How far a confirmed bus is from the stop it last reached toward the next one.
//
// TAGO's `getRouteAcctoBusLcList` reports a stop order (`nodeord`) and a GPS point
// (`gpslati`, `gpslong`). Measured on 2026-12-02 over 93 running Jeju buses
// (docs/validation/BETWEEN_STOPS_POSITION_2026-12-02.md): the GPS point lay on the
// straight line from the reported stop to the NEXT stop for 85, and 40 of them were
// still within 60 m of the reported stop. So `nodeord` is the stop last reached and
// the GPS point is ahead of it, and the share of that line already covered is an
// observation, not a guess about speed.
//
// It is still the bus at the moment TAPSO received the reading (TAGO gives no
// observation time), on a straight line that is not the road. So it is coarse on
// purpose: tenths, never past 0.9, and nothing at all when the point does not sit
// on the line. It never changes the stop count; it only places the marker between
// two counts.

export const SEGMENT_POSITION_POLICY_V1 = Object.freeze({
  /** A point farther than this from the line between the two stops is not on this segment. */
  maxOffsetMeters: 150,
  /** Stops closer together than this leave nothing to show between them. */
  minSegmentMeters: 50,
  /** The share is reported in steps of this size, rounded down. */
  step: 0.1,
  /** Arrival at the next stop is the provider's `nodeord` to report, never this number's. */
  maxShare: 0.9,
});

const EARTH_RADIUS_METERS = 6_371_000;
const radians = (degrees: number) => (degrees * Math.PI) / 180;

function located(point: { latitude?: number; longitude?: number } | undefined): point is { latitude: number; longitude: number } {
  return !!point
    && typeof point.latitude === "number" && typeof point.longitude === "number"
    && Number.isFinite(point.latitude) && Number.isFinite(point.longitude)
    && Math.abs(point.latitude) <= 90 && Math.abs(point.longitude) <= 180
    && !(point.latitude === 0 && point.longitude === 0);
}

/**
 * The share (0…0.9, in tenths) of the way from `current` to `next` that the vehicle's
 * GPS point has covered, or `undefined` when it cannot be read off the two stops:
 * a missing coordinate, stops too close together, a point off the line, behind the
 * current stop, or beyond the next one.
 */
export function shareTowardNextStop(
  current: StopOnRoute,
  next: StopOnRoute | undefined,
  vehicle: { latitude?: number; longitude?: number },
): number | undefined {
  if (!located(current) || !located(next) || !located(vehicle)) return undefined;
  const scale = Math.cos(radians(current.latitude));
  const project = (point: { latitude: number; longitude: number }) => ({
    x: radians(point.longitude - current.longitude) * EARTH_RADIUS_METERS * scale,
    y: radians(point.latitude - current.latitude) * EARTH_RADIUS_METERS,
  });
  const end = project(next);
  const at = project(vehicle);
  const length = Math.hypot(end.x, end.y);
  if (length < SEGMENT_POSITION_POLICY_V1.minSegmentMeters) return undefined;
  const along = (at.x * end.x + at.y * end.y) / (length * length);
  const offset = Math.abs(at.x * end.y - at.y * end.x) / length;
  if (offset > SEGMENT_POSITION_POLICY_V1.maxOffsetMeters || along < 0 || along > 1) return undefined;
  const { step, maxShare } = SEGMENT_POSITION_POLICY_V1;
  // The epsilon keeps 0.3 from becoming 0.2 through floating point.
  const stepped = Math.floor(along / step + 1e-9) * step;
  return Math.round(Math.min(stepped, maxShare) * 10) / 10;
}
