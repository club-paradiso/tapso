/**
 * The one ride this browser follows, and the journeys it remembers.
 *
 * The active ride holds its bearer: the only credential the rider web app
 * keeps. It lives under one storage key, is never copied into a URL, history
 * state, cache or log, and is deleted when the ride ends or the server says it
 * is gone (401, 404, 410). A record that does not validate is removed, never
 * repaired by guessing.
 */

import type { JourneySessionView } from "./api.ts";
import type { KeyValueStore } from "./storage.ts";

const ACTIVE_KEY = "tapso.rider.activeRide.v1";
const JOURNEYS_KEY = "tapso.rider.journeys.v1";
export const RECENT_LIMIT = 8;
export const SAVED_LIMIT = 12;

export interface StopRef {
  sequence: number;
  name: string;
  stopId?: string;
}

export interface JourneyPlan {
  routeId: string;
  routeNo: string;
  cityCode: string;
  origin: string;
  terminus: string;
  boarding: StopRef;
  destination: StopRef;
}

export interface ActiveRide {
  v: 1;
  sessionId: string;
  token: string;
  plan: JourneyPlan;
  createdAt: number;
  /** The server's `expiresAt`, ms. Past it the ride is gone whatever the network says. */
  expiresAt: number;
  /** The last session the server sent, kept so a reload or an offline moment still shows the last known state. */
  lastView: JourneySessionView | null;
  lastViewAt: number | null;
  /** Vehicles the rider said were not theirs. */
  rejected: string[];
}

function isStopRef(value: unknown): value is StopRef {
  return !!value && typeof value === "object"
    && Number.isInteger((value as StopRef).sequence) && (value as StopRef).sequence > 0
    && typeof (value as StopRef).name === "string";
}

export function isPlan(value: unknown): value is JourneyPlan {
  if (!value || typeof value !== "object") return false;
  const plan = value as Partial<JourneyPlan>;
  return typeof plan.routeId === "string" && /^[A-Za-z0-9_-]{1,64}$/.test(plan.routeId)
    && typeof plan.routeNo === "string"
    && typeof plan.cityCode === "string" && /^[0-9]{1,6}$/.test(plan.cityCode)
    && typeof plan.origin === "string" && typeof plan.terminus === "string"
    && isStopRef(plan.boarding) && isStopRef(plan.destination)
    && plan.boarding.sequence < plan.destination.sequence;
}

function isActiveRide(value: unknown): value is ActiveRide {
  if (!value || typeof value !== "object") return false;
  const ride = value as Partial<ActiveRide>;
  return ride.v === 1
    && typeof ride.sessionId === "string" && /^r2_[A-Za-z0-9_-]{43}$/.test(ride.sessionId)
    && typeof ride.token === "string" && /^[0-9a-f]{64}$/.test(ride.token)
    && isPlan(ride.plan)
    && typeof ride.createdAt === "number" && typeof ride.expiresAt === "number"
    && Array.isArray(ride.rejected) && ride.rejected.every((id) => typeof id === "string");
}

export function loadActiveRide(store: KeyValueStore, now: number): ActiveRide | null {
  const raw = store.get(ACTIVE_KEY);
  if (raw === null) return null;
  try {
    const parsed: unknown = JSON.parse(raw);
    if (isActiveRide(parsed)) {
      if (parsed.expiresAt <= now) {
        store.remove(ACTIVE_KEY);
        return null;
      }
      return { ...parsed, lastView: parsed.lastView ?? null, lastViewAt: parsed.lastViewAt ?? null };
    }
  } catch {
    // corrupt: removed below
  }
  store.remove(ACTIVE_KEY);
  return null;
}

export function saveActiveRide(store: KeyValueStore, ride: ActiveRide): boolean {
  // The view is stored without any credential field the server might add.
  const { sessionToken: _dropped, ...view } = ride.lastView ?? ({} as JourneySessionView);
  return store.set(ACTIVE_KEY, JSON.stringify({ ...ride, lastView: ride.lastView ? view : null }));
}

export function clearActiveRide(store: KeyValueStore): void {
  store.remove(ACTIVE_KEY);
}

export const ACTIVE_RIDE_STORAGE_KEY = ACTIVE_KEY;

/* ---------------------------------------------------------------- journeys */

export interface RememberedJourney {
  plan: JourneyPlan;
  at: number;
  saved: boolean;
}

export interface JourneyLibrary {
  recent: RememberedJourney[];
  saved: RememberedJourney[];
  /** Records dropped because they no longer parsed. */
  dropped: number;
}

export function journeyKey(plan: JourneyPlan): string {
  return `${plan.routeId}:${plan.boarding.sequence}:${plan.destination.sequence}`;
}

/** Each entry is checked on its own: one bad record never costs the others. */
export function loadJourneys(store: KeyValueStore): JourneyLibrary {
  const raw = store.get(JOURNEYS_KEY);
  if (raw === null) return { recent: [], saved: [], dropped: 0 };
  let parsed: unknown;
  try {
    parsed = JSON.parse(raw);
  } catch {
    store.remove(JOURNEYS_KEY);
    return { recent: [], saved: [], dropped: 1 };
  }
  const entries = Array.isArray((parsed as { entries?: unknown })?.entries) ? (parsed as { entries: unknown[] }).entries : [];
  let dropped = Array.isArray((parsed as { entries?: unknown })?.entries) ? 0 : 1;
  const seen = new Set<string>();
  const valid: RememberedJourney[] = [];
  for (const entry of entries) {
    const candidate = entry as Partial<RememberedJourney>;
    if (!candidate || !isPlan(candidate.plan) || typeof candidate.at !== "number" || typeof candidate.saved !== "boolean") {
      dropped += 1;
      continue;
    }
    const key = journeyKey(candidate.plan);
    if (seen.has(key)) continue;
    seen.add(key);
    valid.push({ plan: candidate.plan, at: candidate.at, saved: candidate.saved });
  }
  valid.sort((a, b) => b.at - a.at);
  return {
    recent: valid.filter((entry) => !entry.saved).slice(0, RECENT_LIMIT),
    saved: valid.filter((entry) => entry.saved).slice(0, SAVED_LIMIT),
    dropped,
  };
}

function writeJourneys(store: KeyValueStore, entries: RememberedJourney[]): void {
  store.set(JOURNEYS_KEY, JSON.stringify({ v: 1, entries }));
}

export function rememberJourney(store: KeyValueStore, plan: JourneyPlan, at: number): JourneyLibrary {
  const library = loadJourneys(store);
  const key = journeyKey(plan);
  const wasSaved = library.saved.some((entry) => journeyKey(entry.plan) === key);
  const others = [...library.saved, ...library.recent].filter((entry) => journeyKey(entry.plan) !== key);
  writeJourneys(store, [{ plan, at, saved: wasSaved }, ...others]);
  return loadJourneys(store);
}

export function setJourneySaved(store: KeyValueStore, plan: JourneyPlan, saved: boolean, at: number): JourneyLibrary {
  const library = loadJourneys(store);
  const key = journeyKey(plan);
  const others = [...library.saved, ...library.recent].filter((entry) => journeyKey(entry.plan) !== key);
  writeJourneys(store, [{ plan, at, saved }, ...others]);
  return loadJourneys(store);
}

export function forgetJourney(store: KeyValueStore, plan: JourneyPlan): JourneyLibrary {
  const library = loadJourneys(store);
  const key = journeyKey(plan);
  writeJourneys(store, [...library.saved, ...library.recent].filter((entry) => journeyKey(entry.plan) !== key));
  return loadJourneys(store);
}

/**
 * Whether a remembered journey still matches the catalog: the variant exists
 * and both stops sit at the same sequences with the same names. A journey that
 * no longer matches is offered for re-selection, never silently re-pointed.
 */
export function planMatchesCatalog(
  plan: JourneyPlan,
  stopsOf: (routeId: string) => Array<{ sequence: number; name: string }> | null,
): boolean {
  const stops = stopsOf(plan.routeId);
  if (!stops) return false;
  const boarding = stops.find((stop) => stop.sequence === plan.boarding.sequence);
  const destination = stops.find((stop) => stop.sequence === plan.destination.sequence);
  return !!boarding && !!destination && boarding.name === plan.boarding.name && destination.name === plan.destination.name;
}
