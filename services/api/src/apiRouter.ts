/**
 * The transit API, expressed once, over the Web `Request`/`Response` types.
 *
 * Every transport binds to this module: the local Node server in `server.ts`
 * and the Vercel Functions in `services/api/api/`. Routing, validation, cache
 * headers, abuse limits, error shape, and logging therefore cannot drift
 * between local development and production.
 *
 * Two rules survive every change here:
 *  - the TAGO service key never reaches a response, a header, or a log line;
 *  - TAGO exposes no source observation timestamp, so anything that would need
 *    one fails closed instead of treating receipt time as freshness.
 */

import { createHash, createHmac, randomBytes, timingSafeEqual } from "node:crypto";
import { isIP } from "node:net";
import type { MatchRequest } from "./domain.ts";
import { matchVehicle } from "./matching.ts";
import { analyzeRideCapture, classifyTopology, RideCaptureInputError, type RideCapture } from "./rideCapture.ts";
import { operatorTokenMatches, readBearerToken } from "./operatorAuth.ts";
import type { ActiveRideSnapshotProvider } from "./activeRideSnapshot.ts";
import type { CachedTransitProvider } from "./cachedTransitProvider.ts";
import type { TransitProvider } from "./provider.ts";
import type { TagoCity, TagoRoute, TagoRouteServiceHours, TagoTransitProvider } from "./tagoProvider.ts";
import { validateSessionInput, type JourneySessionCoordinator } from "./journeySession.ts";
import type { TransitApiConfig } from "./apiConfig.ts";
import type { ArrivalPrediction } from "./tagoArrival.ts";
import type { BurstLimiter } from "./rateLimit.ts";
import { SessionCreateBudgetError, type SessionCreateBudget } from "./sessionCreateBudget.ts";
import { parseFeedback, type FeedbackStore } from "./feedbackStore.ts";
import { maskClientAddress } from "./rateLimit.ts";
import { TtlCache } from "./ttlCache.ts";
import { logEvent, safeTransitLogId, sessionRef } from "./observability.ts";
import type { LiveActivityPusher } from "./liveActivityPusher.ts";
import type { ProviderHealth } from "./providerHealth.ts";
import { TAGO_CADENCE_POLICY_V1 } from "./sourceFreshness.ts";
import { routeTimetableView, timetableFreshness, timetableIndex, timetableSourceForRoute } from "./officialTimetable.ts";
import { nightGuardView } from "./nightGuard.ts";
import { assessSnapshot } from "./liveFeedQuality.ts";
import { aggregateRouteSchedule, assessOperatingEvidence, type LiveVehicleEvidence } from "./transitEvidence.ts";
import { routeStops } from "./transitCatalog.ts";
import { koreanDate } from "./serviceDay.ts";
import { liveCoverageForRoute } from "./liveCoverage.ts";
import type { StaticTransitData } from "./staticTransitData.ts";
import { normalizePlaceQuery, PLACE_QUERY_MAX, PLACE_QUERY_MIN, PlaceSearchError, type KakaoPlaceSearch } from "./placeSearch.ts";

/**
 * The single source of the freshness posture every surface publishes.
 *
 * Three separate claims live here and must stay separable:
 *
 * 1. `providerObservationTimestamp` — TAGO exposes none. `observedAt` on a TAGO
 *    record is the epoch sentinel and `timestampSource` is `unavailable`.
 * 2. `policy` — what TAPSO does instead: a conservative liveness surrogate
 *    built from repeated server receipts of *changing* provider content. It
 *    never claims to know when TAGO observed the vehicle.
 * 3. `automaticMatching` — whether the server may pick a rider's bus. It is a
 *    product-safety decision gated on the matcher readiness the release gate
 *    demonstrated, not on either of the above being solved.
 */
function freshnessPosture(config: TransitApiConfig): Record<string, unknown> {
  const { readiness } = config.matching;
  return {
    providerObservationTimestamp: "unavailable",
    policy: "server_observed_cadence_v1",
    automaticMatching: config.matching.automaticMatchingEnabled
      ? "enabled_by_explicit_operator_opt_in"
      : "shadow_only_pending_matching_readiness",
    /**
     * Why it is withheld, in full, because a one-word status invites the wrong
     * guess. Durable session storage is a real and separate gap; it is not the
     * reason automatic matching is off. The key is absent, rather than empty,
     * once nothing is being withheld.
     */
    ...(config.matching.automaticMatchingEnabled
      ? {}
      : {
        automaticMatchingWithheldBecause: config.matching.withheldReason === "automatic_matching_not_requested"
          ? "no operator has enabled TRANSIT_AUTOMATIC_MATCHING_ENABLED"
          : `release gate ${readiness.gate} has demonstrated ${readiness.demonstrated}; `
            + `automatic selection needs ${readiness.requiredForAutomaticMatching} (${readiness.evidence})`,
      }),
    matchingReadiness: readiness,
    fieldValidationGate: config.matching.fieldValidationGate,
    /**
     * Seconds, and every one of them a conservative operational gate on TAPSO's
     * own receipts. None of these is a provider timestamp threshold, and none
     * is calibrated against real boardings yet.
     */
    cadencePolicy: {
      historyWindowSeconds: TAGO_CADENCE_POLICY_V1.historyWindowMs / 1_000,
      minimumSamples: TAGO_CADENCE_POLICY_V1.minimumSamples,
      minimumSpanSeconds: TAGO_CADENCE_POLICY_V1.minimumSpanMs / 1_000,
      maximumReceiptAgeSeconds: TAGO_CADENCE_POLICY_V1.maximumReceiptAgeMs / 1_000,
      maximumReceiptGapSeconds: TAGO_CADENCE_POLICY_V1.maximumReceiptGapMs / 1_000,
      requiresProviderContentChange: true,
      calibration: "provisional",
    },
  };
}

export const MAX_BODY_BYTES = 64 * 1_024;
/**
 * A completed ride capture is the one legitimately large body this API accepts.
 * It is analysed and discarded in the same request — never stored, never
 * logged — so the cap only has to stay inside the platform's own request limit.
 */
export const MAX_CAPTURE_BYTES = 4 * 1_024 * 1_024;

/** Official identifiers are narrow on purpose: junk never reaches TAGO. */
const CITY_CODE_PATTERN = /^[0-9]{1,6}$/;
const ROUTE_ID_PATTERN = /^[A-Za-z0-9_-]{1,64}$/;
const ROUTE_NUMBER_PATTERN = /^[A-Za-z0-9가-힣-]{1,16}$/;
/** An official timetable route number: "365", "202-1". */
const TIMETABLE_ROUTE_PATTERN = /^[0-9]{1,4}(?:-[0-9]{1,2})?$/;
/** A timetable timepoint name as published: Hangul, Latin, digits, spaces and a few marks. */
/** Route numbers with more variants than this are not read live in one request (cost bound). */
const OPERATING_STATUS_MAX_VARIANTS = 12;
const TIMEPOINT_PATTERN = /^[0-9A-Za-z가-힣 ().·,-]{1,40}$/;
const LOGGED_METHODS = new Set(["GET", "HEAD", "POST", "PUT", "PATCH", "DELETE"]);
const SESSION_ID_PATTERN = /^[A-Za-z0-9_-]{1,64}$/;

export type LogLevel = "info" | "warn" | "error";
export type LogFields = Record<string, string | number | boolean | undefined>;

export interface RequestContext {
  /** Peer address for the local Node adapter; proxy headers win when present. */
  clientAddress?: string;
}

export interface TransitApiDependencies {
  config: TransitApiConfig;
  /**
   * Discovery calls (`cities`, `routes`) are not part of `TransitProvider`.
   * `allRoutes` is optional because whether the provider will list a whole city
   * is the provider's answer to give, not this module's to assume.
   * `routeServiceHours` is optional for the same reason: a provider without a
   * published service day answers `NOT_FOUND`, never an invented one.
   */
  discovery: Pick<TagoTransitProvider, "cities" | "routes">
    & Partial<Pick<TagoTransitProvider, "allRoutes" | "routeServiceHours" | "stopArrivals">>;
  provider: CachedTransitProvider;
  /**
   * The uncached upstream, used only by the operator ride-capture path. Task B
   * measures how often TAGO's own content changes, so polling the shared
   * 20-second cache would measure the cache instead of the provider.
   */
  directProvider?: Pick<TransitProvider, "vehicles">;
  sessions?: JourneySessionCoordinator;
  /**
   * The sessions' vehicle read path (`activeRideSnapshot.ts`). Only its policy
   * and outcome counters are read here, for `/health`; never an identifier.
   */
  activeRideReads?: Pick<ActiveRideSnapshotProvider, "policy" | "stats">;
  limiter?: BurstLimiter;
  /**
   * The deployment-wide ceiling on new rides per minute (`sessionCreateBudget.ts`).
   * Absent means unlimited.
   */
  sessionCreateBudget?: SessionCreateBudget;
  /** Where beta feedback is kept. Absent: `POST /v1/feedback` answers 503 and nothing is claimed as sent. */
  feedback?: FeedbackStore;
  /** A tighter per-caller allowance for feedback submissions. */
  feedbackLimiter?: BurstLimiter;
  /** Separate budget so a ride never spends the public API's burst allowance. */
  operatorLimiter?: BurstLimiter;
  /**
   * Whether this deployment can push Live Activity updates: `describeApns`,
   * names only. Absent reads as off, and a token is then refused rather than
   * stored for pushes that will never come.
   */
  liveActivityPush?: { enabled: boolean; environment?: string; missing?: string[] };
  /**
   * Present only where APNs is configured: pushes a ride's Live Activity after
   * its session is read or confirmed, and ends it when the session ends.
   */
  liveActivityPusher?: Pick<LiveActivityPusher, "afterRead" | "beforeEnd">;
  /** This instance's recent upstream outcomes and latency, shown in `/health`. */
  providerHealth?: Pick<ProviderHealth, "snapshot">;
  /**
   * The reviewed data files served as-is: the canonical catalog, the official
   * timetable bundle and the holiday calendar. Absent reads as none deployed.
   */
  staticData?: StaticTransitData;
  /**
   * Place and address search (`placeSearch.ts`, Kakao Local). Absent or
   * unconfigured reads as off: `/v1/places` answers `PLACES_UNAVAILABLE`.
   */
  places?: Pick<KakaoPlaceSearch, "configured" | "search">;
  /** The shared operator secret. Deliberately not part of `config`, which `/health` echoes. */
  operatorToken?: string;
  now?: () => Date;
  log?: (level: LogLevel, event: string, fields: LogFields) => void;
}

export type TransitApiHandler = (request: Request, context?: RequestContext) => Promise<Response>;

type Route =
  | "health"
  | "cities"
  | "routes"
  | "route_info"
  | "stops"
  | "vehicles"
  | "arrivals"
  | "matches"
  | "catalog"
  | "timetables"
  | "night_guard"
  | "operating_status"
  | "places"
  | "session_create"
  | "session_read"
  | "session_end"
  | "session_confirm"
  | "session_live_activity"
  | "feedback_submit"
  | "operator_feedback"
  | "operator_snapshot"
  | "operator_analyze"
  | "operator_live_activity_tick";

type Resolved = { route: Route; methods: string[]; sessionId?: string };

export function createTransitApiHandler(dependencies: TransitApiDependencies): TransitApiHandler {
  const { config } = dependencies;
  const now = dependencies.now ?? (() => new Date());
  const log = dependencies.log ?? defaultLog;
  const cityCache = new TtlCache<TagoCity[]>({ ttlMs: config.cachePolicy.discoveryTtlMs });
  const routeCache = new TtlCache<TagoRoute[]>({ ttlMs: config.cachePolicy.discoveryTtlMs });
  // A route's published service day changes rarely; one read per route per discovery window.
  const routeInfoCache = new TtlCache<TagoRouteServiceHours | null>({ ttlMs: config.cachePolicy.discoveryTtlMs });
  // Arrival estimates age as fast as positions: the same short window, one read per stop.
  const arrivalCache = new TtlCache<{ rows: ArrivalPrediction[]; receivedAt: string }>({ ttlMs: config.cachePolicy.vehicleTtlMs });

  return async function handle(request: Request, context: RequestContext = {}): Promise<Response> {
    const startedAt = Date.now();
    const url = safeUrl(request.url);
    const path = url ? normalizePath(url.pathname) : "/";
    const origin = request.headers.get("origin");
    const cors = corsHeaders(config, origin);
    const resolved = url ? resolve(path, request.method) : undefined;

    if (request.method === "OPTIONS") {
      return preflight(config, resolved, cors);
    }

    const requestId = randomBytes(12).toString("base64url");
    let cache = "none";
    let response: Response;
    try {
      if (!url) throw apiError("INVALID_INPUT", "request URL is not valid");
      if (!resolved) throw apiError("NOT_FOUND", "no such endpoint");
      if (!resolved.methods.includes(request.method)) {
        throw apiError("METHOD_NOT_ALLOWED", `allowed: ${resolved.methods.join(", ")}`);
      }

      enforceRateLimit(dependencies, clientAddress(request, context), resolved.route);
      if (resolved.route === "feedback_submit") enforceFeedbackLimit(dependencies, clientAddress(request, context));
      if (isOperatorRoute(resolved.route)) requireOperator(dependencies, request);

      const result = await dispatch(dependencies, { cityCache, routeCache, routeInfoCache, arrivalCache, now }, resolved, request, url);
      cache = result.cache ?? "none";
      response = withHeaders(result.response, cors);
    } catch (error) {
      response = withHeaders(errorResponse(error, log, requestId), cors);
    }

    const status = response.status;
    const address = clientAddress(request, context);
    log(status >= 500 ? "error" : "info", "transit_api_request", {
      // The resolved category is a server-owned route label, including for an unknown path.
      route: resolved?.route ?? "unknown",
      requestId,
      method: LOGGED_METHODS.has(request.method) ? request.method : "OTHER",
      status,
      cache,
      provider: config.transitProvider,
      durationMs: Date.now() - startedAt,
      client: maskClientAddress(isIP(address) ? address : "unknown"),
      ...safeQueryFields(resolved?.route, url),
    });
    return response;
  };
}

/* ------------------------------------------------------------------ routing */

/**
 * Accepts both the root contract (`/v1/vehicles`) used by the local server and
 * documented production rewrites, and the underlying `/api/...` function path
 * Vercel resolves those rewrites to.
 */
export function normalizePath(pathname: string): string {
  let path = pathname.replace(/\/{2,}/g, "/");
  if (path.length > 1 && path.endsWith("/")) path = path.slice(0, -1);
  if (path === "/api") return "/";
  if (path.startsWith("/api/")) path = path.slice(4);
  return path === "" ? "/" : path;
}

function resolve(path: string, method: string): Resolved | undefined {
  const resolved = resolvePath(path);
  // One path, two routes: reading a session and ending it share an address,
  // and are logged, limited and dispatched as what they are.
  if (resolved?.route === "session_read" && method === "DELETE") return { ...resolved, route: "session_end" };
  return resolved;
}

function resolvePath(path: string): Resolved | undefined {
  if (path === "/health") return { route: "health", methods: ["GET"] };
  if (path === "/v1/cities") return { route: "cities", methods: ["GET"] };
  if (path === "/v1/routes") return { route: "routes", methods: ["GET"] };
  if (path === "/v1/route-info") return { route: "route_info", methods: ["GET"] };
  if (path === "/v1/stops") return { route: "stops", methods: ["GET"] };
  if (path === "/v1/vehicles") return { route: "vehicles", methods: ["GET"] };
  if (path === "/v1/arrivals") return { route: "arrivals", methods: ["GET"] };
  if (path === "/v1/matches") return { route: "matches", methods: ["POST"] };
  if (path === "/v1/catalog") return { route: "catalog", methods: ["GET"] };
  if (path === "/v1/timetables") return { route: "timetables", methods: ["GET"] };
  if (path === "/v1/night-guard") return { route: "night_guard", methods: ["GET"] };
  if (path === "/v1/operating-status") return { route: "operating_status", methods: ["GET"] };
  if (path === "/v1/places") return { route: "places", methods: ["GET"] };
  if (path === "/v1/sessions") return { route: "session_create", methods: ["POST"] };
  if (path === "/v1/feedback") return { route: "feedback_submit", methods: ["POST"] };

  // Operator-only ride capture. Authenticated, uncached, and never linked from
  // anything public; see `docs/archive/RIDE_CAPTURE_CONTROLLER.md`.
  if (path === "/operator/snapshot") return { route: "operator_snapshot", methods: ["GET"] };
  if (path === "/operator/analyze") return { route: "operator_analyze", methods: ["POST"] };
  // Beta tester feedback, newest first (`feedbackStore.ts`).
  if (path === "/operator/feedback") return { route: "operator_feedback", methods: ["GET"] };
  // The Live Activity scheduler (`LIVE_ACTIVITY_PUSH.md` milestone 5), called by the Railway collector.
  if (path === "/operator/live-activity/tick") return { route: "operator_live_activity_tick", methods: ["POST"] };

  // Rewrite targets: the session identifier arrives as a query parameter.
  if (path === "/v1/session") return { route: "session_read", methods: ["GET", "DELETE"] };
  if (path === "/v1/session-confirm") return { route: "session_confirm", methods: ["POST"] };
  if (path === "/v1/session-live-activity") return { route: "session_live_activity", methods: ["PUT", "DELETE"] };

  const confirm = /^\/v1\/sessions\/([^/]+)\/confirm$/.exec(path);
  if (confirm) return { route: "session_confirm", methods: ["POST"], sessionId: decodeSegment(confirm[1]) };

  const liveActivity = /^\/v1\/sessions\/([^/]+)\/live-activity$/.exec(path);
  if (liveActivity) return { route: "session_live_activity", methods: ["PUT", "DELETE"], sessionId: decodeSegment(liveActivity[1]) };

  const read = /^\/v1\/sessions\/([^/]+)$/.exec(path);
  if (read) return { route: "session_read", methods: ["GET", "DELETE"], sessionId: decodeSegment(read[1]) };

  return undefined;
}

function decodeSegment(value: string | undefined): string | undefined {
  if (value === undefined) return undefined;
  try {
    return decodeURIComponent(value);
  } catch {
    return value;
  }
}

/* ----------------------------------------------------------------- dispatch */

type Support = {
  cityCache: TtlCache<TagoCity[]>;
  routeCache: TtlCache<TagoRoute[]>;
  routeInfoCache: TtlCache<TagoRouteServiceHours | null>;
  arrivalCache: TtlCache<{ rows: ArrivalPrediction[]; receivedAt: string }>;
  now: () => Date;
};

type Dispatched = { response: Response; cache?: string };

async function dispatch(
  dependencies: TransitApiDependencies,
  support: Support,
  resolved: Resolved,
  request: Request,
  url: URL,
): Promise<Dispatched> {
  const { config, provider, discovery } = dependencies;

  if (resolved.route === "health") {
    const payload = healthPayload(config, support.now(), dependencies.sessions, dependencies.liveActivityPush, dependencies.providerHealth, dependencies.staticData, dependencies.activeRideReads);
    // Whether a key is set, never which.
    return { response: json({ ...payload, places: { available: Boolean(dependencies.places?.configured), source: "kakao-local" } }, 200, { "cache-control": "no-store" }) };
  }

  if (resolved.route === "places") {
    const places = dependencies.places;
    if (!places?.configured) throw apiError("PLACES_UNAVAILABLE", "place search is not configured on this deployment");
    const query = normalizePlaceQuery(url.searchParams.get("q") ?? "");
    const length = [...query].length;
    if (length < PLACE_QUERY_MIN || length > PLACE_QUERY_MAX) {
      throw apiError("INVALID_INPUT", `q must be ${PLACE_QUERY_MIN} to ${PLACE_QUERY_MAX} characters`);
    }
    try {
      const found = await places.search(query);
      return {
        response: json(
          { items: found.items, meta: { source: "kakao-local", label: "THIRD_PARTY_LOOKUP", area: "jeju" } },
          200,
          // Per rider: what someone searched for is not a shared-cache key.
          { "cache-control": "private, max-age=300" },
        ),
        cache: found.cache,
      };
    } catch (error) {
      if (!(error instanceof PlaceSearchError)) throw error;
      if (error.reason === "unconfigured") throw apiError("PLACES_UNAVAILABLE", "place search is not configured on this deployment");
      if (error.reason === "timeout") throw apiError("PLACES_TIMEOUT", "place search did not answer in time");
      throw apiError("PLACES_UPSTREAM_FAILED", "place search failed upstream");
    }
  }

  if (resolved.route === "catalog") {
    const loaded = dependencies.staticData?.catalog();
    if (!loaded?.ok) throw apiError("CATALOG_UNAVAILABLE", loaded ? loaded.reason : "no catalog is deployed");
    // The version is a hash of the content, so it is the entity tag: a client
    // that already holds this catalog gets 304 and keeps its copy.
    const etag = `"${loaded.value.catalogVersion}"`;
    const headers = { etag, "cache-control": "public, max-age=3600, s-maxage=86400, must-revalidate" };
    if (request.headers.get("if-none-match") === etag) return { response: new Response(null, { status: 304, headers }) };
    return { response: new Response(loaded.bytes, { status: 200, headers: { ...headers, "content-type": "application/json; charset=utf-8" } }) };
  }

  if (resolved.route === "timetables") {
    const timetables = dependencies.staticData?.timetables();
    const holidays = dependencies.staticData?.holidays();
    if (!timetables?.ok) throw apiError("TIMETABLES_UNAVAILABLE", timetables ? timetables.reason : "no timetable bundle is deployed");
    if (!holidays?.ok) throw apiError("TIMETABLES_UNAVAILABLE", holidays ? holidays.reason : "no holiday calendar is deployed");
    const routeNumber = optionalParam(url, "routeNo", TIMETABLE_ROUTE_PATTERN);
    const today = koreanDate(support.now());
    const date = optionalParam(url, "date", /^\d{4}-\d{2}-\d{2}$/) ?? today;
    const bundle = timetables.value;
    const source = routeNumber === undefined ? bundle : timetableSourceForRoute(bundle, routeNumber);
    const meta = { label: "OFFICIAL_DATED", asOf: source.retrievedOn, freshness: timetableFreshness(source, today), bundleVersion: source.bundleVersion };
    if (routeNumber === undefined) {
      return { response: json({ items: timetableIndex(bundle), meta: { ...meta, census: bundle.census.counts } }, 200, { "cache-control": "public, max-age=0, s-maxage=3600, must-revalidate" }) };
    }
    let view;
    try {
      view = routeTimetableView(bundle, holidays.value, routeNumber, date);
    } catch {
      throw apiError("INVALID_INPUT", "date is not a calendar date");
    }
    // Ten minutes: "today" turns over at midnight in Korea, and a view for a
    // stated date never changes until the bundle does.
    return { response: json({ item: view, meta }, 200, { "cache-control": "public, max-age=0, s-maxage=600, must-revalidate" }) };
  }

  if (resolved.route === "night_guard") {
    // NightGuard (`nightGuard.ts`): the official timetable read for this
    // instant, across midnight. Schedule only, never "operating".
    const timetables = dependencies.staticData?.timetables();
    const holidays = dependencies.staticData?.holidays();
    if (!timetables?.ok) throw apiError("TIMETABLES_UNAVAILABLE", timetables ? timetables.reason : "no timetable bundle is deployed");
    if (!holidays?.ok) throw apiError("TIMETABLES_UNAVAILABLE", holidays ? holidays.reason : "no holiday calendar is deployed");
    const routeNumber = requiredParam(url, "routeNo", TIMETABLE_ROUTE_PATTERN);
    const timepoint = optionalParam(url, "timepoint", TIMEPOINT_PATTERN);
    const at = support.now();
    const catalog = dependencies.staticData?.catalog();
    const view = nightGuardView(timetables.value, holidays.value, routeNumber, at, {
      ...(catalog?.ok ? { catalog: catalog.value } : {}), ...(timepoint === undefined ? {} : { timepoint }),
    });
    // The answer changes at `validUntil` (a published minute, midnight or 06:00):
    // a shared cache may hold it until then, and never longer than a minute.
    const seconds = view.validUntil === null ? 60 : Math.max(0, Math.min(60, Math.floor((Date.parse(view.validUntil) - at.getTime()) / 1_000)));
    return { response: json({ item: view }, 200, { "cache-control": `public, max-age=0, s-maxage=${seconds}, must-revalidate` }) };
  }

  if (resolved.route === "operating_status") {
    // Route-number-level cross-check (`transitEvidence.ts`): NightGuard for
    // every direction, live vehicles on every catalog variant (through the
    // same 20 s cache as /v1/vehicles), feed-quality checks against each
    // variant's stop list. Never "operating"; absence is never cancellation.
    const catalog = dependencies.staticData?.catalog();
    const timetables = dependencies.staticData?.timetables();
    const holidays = dependencies.staticData?.holidays();
    if (!catalog?.ok) throw apiError("CATALOG_UNAVAILABLE", catalog ? catalog.reason : "no catalog is deployed");
    if (!timetables?.ok) throw apiError("TIMETABLES_UNAVAILABLE", timetables ? timetables.reason : "no timetable bundle is deployed");
    if (!holidays?.ok) throw apiError("TIMETABLES_UNAVAILABLE", holidays ? holidays.reason : "no holiday calendar is deployed");
    const routeNumber = requiredParam(url, "routeNo", TIMETABLE_ROUTE_PATTERN);
    const variants = catalog.value.routes.filter((route) => route.routeNo === routeNumber);
    const cityCode = catalog.value.source.cityCode;

    let live: LiveVehicleEvidence;
    let quality: ReturnType<typeof assessSnapshot> | null = null;
    let at = support.now();
    const liveScope = { variants: variants.length, read: 0, failed: 0 };
    if (variants.length === 0 || variants.length > OPERATING_STATUS_MAX_VARIANTS) {
      live = { status: "unavailable", vehicleCount: 0, receivedAt: null, observedAt: null, provenance: variants.length === 0 ? "no catalog variant for this route number" : `more than ${OPERATING_STATUS_MAX_VARIANTS} variants; not read` };
    } else {
      const reads = await Promise.allSettled(variants.map((variant) => provider.vehiclesResult({ routeId: variant.routeId, cityCode })));
      const rows = reads.flatMap((read) => (read.status === "fulfilled" ? read.value.value : []));
      liveScope.read = reads.filter((read) => read.status === "fulfilled").length;
      liveScope.failed = reads.length - liveScope.read;
      quality = assessSnapshot(rows, new Map(variants.map((variant) => [variant.routeId, routeStops(catalog.value, variant)])));
      // Evaluate after the reads: a cache miss stamps receivedAt when its network read finishes.
      at = support.now();
      // Receipt of an empty answer: a cached answer may be up to one TTL old, so assume the oldest.
      const anyCached = reads.some((read) => read.status === "fulfilled" && read.value.cache !== "miss");
      const emptyReceipt = new Date(at.getTime() - (anyCached ? config.cachePolicy.vehicleTtlMs : 0)).toISOString();
      const receivedAt = rows.length > 0 ? latestReceivedAt(rows) ?? null : liveScope.read > 0 ? emptyReceipt : null;
      const status: LiveVehicleEvidence["status"] = quality.clean > 0 ? "reported" : liveScope.failed > 0 ? "unavailable" : rows.length > 0 ? "reported" : "none_reported";
      live = { status, vehicleCount: rows.length, suspectCount: quality.suspect, receivedAt, observedAt: null, provenance: `TAGO getRouteAcctoBusLcList, ${liveScope.read}/${variants.length} variants read through TAPSO's ${Math.round(config.cachePolicy.vehicleTtlMs / 1_000)} s cache` };
    }
    // Schedule and live are evaluated at the same instant, after the live reads.
    const schedule = nightGuardView(timetables.value, holidays.value, routeNumber, at);
    const aggregate = aggregateRouteSchedule(schedule.entries);
    const assessment = assessOperatingEvidence({ routeNo: routeNumber, schedule: aggregate, live, now: at, scheduleProvenance: `official timetable bundle ${schedule.provenance.bundleVersion} (OFFICIAL_DATED ${schedule.asOf})` });
    return {
      response: json({
        item: {
          schemaVersion: "tapso-operating-status-v1",
          routeNo: routeNumber,
          scope: "route_number",
          evaluatedAt: at.toISOString(),
          assessment,
          schedule: { localDate: schedule.localDate, localTime: schedule.localTime, asOf: schedule.asOf, freshness: schedule.freshness, entries: schedule.entries },
          live: { ...liveScope, feedQuality: quality ? { checked: quality.checked, suspect: quality.suspect, byIssue: quality.byIssue } : null },
          limits: [
            "route_number_scope: which timetable direction a live variant runs is not known (no verified crosswalk)",
            "provider_observation_time_unavailable",
            "a reported vehicle is not the rider's bus and not an arrival time",
          ],
        },
      }, 200, sharedCacheControl(config.cachePolicy.vehicleTtlMs)),
    };
  }

  if (resolved.route === "cities") {
    const result = await support.cityCache.readThrough("cities", () => discovery.cities());
    return {
      cache: result.cache,
      response: json(
        { items: result.value, meta: { provider: config.transitProvider, count: result.value.length } },
        200,
        sharedCacheControl(config.cachePolicy.discoveryTtlMs),
      ),
    };
  }

  if (resolved.route === "routes") {
    const cityCode = requiredParam(url, "cityCode", CITY_CODE_PATTERN);
    // `routeNo` is optional: without it this lists every route the provider
    // will name for the city, which is what a client needs to offer a browsable
    // catalog instead of demanding the operator already know the number.
    const routeNumber = optionalParam(url, "routeNo", ROUTE_NUMBER_PATTERN);
    if (routeNumber === undefined && !discovery.allRoutes) {
      throw apiError("INVALID_INPUT", "routeNo is required");
    }
    const result = await support.routeCache.readThrough(
      `${cityCode}:${routeNumber ?? "*"}`,
      () => (routeNumber === undefined ? discovery.allRoutes!(cityCode) : discovery.routes(cityCode, routeNumber)),
    );
    return {
      cache: result.cache,
      response: json(
        {
          items: result.value,
          meta: {
            provider: config.transitProvider,
            cityCode,
            ...(routeNumber === undefined ? { catalog: true } : { routeNo: routeNumber }),
            count: result.value.length,
            // One route number is several official routes. Collapsing them
            // would destroy direction and endpoint identity.
            variantsPreserved: true,
          },
        },
        200,
        sharedCacheControl(config.cachePolicy.discoveryTtlMs),
      ),
    };
  }

  if (resolved.route === "route_info") {
    const route = routeRequestFrom(url);
    const read = discovery.routeServiceHours;
    if (!read) throw apiError("NOT_FOUND", "this provider publishes no service hours");
    const result = await support.routeInfoCache.readThrough(
      `${route.cityCode}:${route.routeId}`,
      async () => (await read.call(discovery, route.cityCode, route.routeId)) ?? null,
    );
    if (!result.value) throw apiError("NOT_FOUND", "the provider has no route with that routeId");
    const { undocumented, ...item } = result.value;
    return {
      cache: result.cache,
      response: json(
        {
          item,
          meta: {
            provider: config.transitProvider,
            cityCode: route.cityCode,
            routeId: route.routeId,
            // `firstDeparture` / `lastDeparture` leave the route's starting stop; every
            // later stop is passed after that. Headways are the published averages.
            timeReference: "starting_stop_departure",
            headway: "published_average_minutes",
            // What TAGO sent outside its documented shape, verbatim; the item never uses it.
            ...(undocumented ? { undocumentedFields: undocumented } : {}),
          },
        },
        200,
        sharedCacheControl(config.cachePolicy.discoveryTtlMs),
      ),
    };
  }

  if (resolved.route === "stops") {
    const route = routeRequestFrom(url);
    const result = await provider.stopsResult(route);
    return {
      cache: result.cache,
      response: json(
        {
          items: result.value,
          meta: {
            provider: config.transitProvider,
            cityCode: route.cityCode,
            routeId: route.routeId,
            count: result.value.length,
            // TAGO route IDs are direction-specific; `sequence` is `nodeord`.
            directionScope: "route_id",
            sequenceSource: "provider_node_order",
            /**
             * Classified here so one implementation decides route shape for the
             * analyzer and for any client. A client that cannot read this field
             * must assume `linear`, which is the choice that refuses wrap-around.
             */
            topology: classifyTopology(result.value),
            // The provider failed to refresh this route's stops; this is the
            // last list it gave, at most a day old. Never cached downstream.
            ...(result.cache === "stale" ? { servedStale: { reason: "provider_error" } } : {}),
          },
        },
        200,
        result.cache === "stale" ? { "cache-control": "no-store" } : sharedCacheControl(config.cachePolicy.stopTtlMs),
      ),
    };
  }

  if (resolved.route === "vehicles") {
    const route = routeRequestFrom(url);
    const result = await provider.vehiclesResult(route);
    return {
      cache: result.cache,
      response: json(
        {
          items: result.value,
          meta: {
            provider: config.transitProvider,
            cityCode: route.cityCode,
            routeId: route.routeId,
            count: result.value.length,
            /**
             * `receivedAt` is when TAPSO read the snapshot. TAGO publishes no
             * source observation timestamp, so `observedAt` carries the epoch
             * sentinel and nothing downstream may treat receipt as freshness.
             */
            receivedAt: latestReceivedAt(result.value),
            freshness: freshnessPosture(config),
            snapshotCacheTtlSeconds: Math.round(config.cachePolicy.vehicleTtlMs / 1_000),
          },
        },
        200,
        sharedCacheControl(config.cachePolicy.vehicleTtlMs),
      ),
    };
  }

  if (resolved.route === "arrivals") {
    const cityCode = requiredParam(url, "cityCode", CITY_CODE_PATTERN);
    const stopId = requiredParam(url, "stopId", ROUTE_ID_PATTERN);
    const read = discovery.stopArrivals;
    if (!read) throw apiError("NOT_FOUND", "this provider publishes no arrival estimates");
    const result = await support.arrivalCache.readThrough(`${cityCode}:${stopId}`, async () => ({
      rows: await read.call(discovery, cityCode, stopId),
      receivedAt: support.now().toISOString(),
    }));
    return {
      cache: result.cache,
      response: json(
        {
          // Only what a rider's screen may use; the stop is the request's.
          items: result.value.rows.map((row) => ({
            routeId: row.routeId,
            routeNo: row.routeNo,
            stopsAway: row.stopsAway,
            providerEstimateSeconds: row.providerEstimateSeconds,
            label: row.label,
          })),
          meta: {
            provider: config.transitProvider,
            cityCode,
            stopId,
            count: result.value.rows.length,
            label: "PROVIDER_ESTIMATE",
            /** When TAPSO read the estimates. The provider does not say when it computed them. */
            receivedAt: result.value.receivedAt,
            computedAt: null,
            /** The provider names no vehicle: an estimate is never the bus a rider confirmed. */
            vehicle: null,
            snapshotCacheTtlSeconds: Math.round(config.cachePolicy.vehicleTtlMs / 1_000),
          },
        },
        200,
        sharedCacheControl(config.cachePolicy.vehicleTtlMs),
      ),
    };
  }

  if (resolved.route === "matches") {
    const payload = parseMatchRequest(await readJsonBody(request));
    logEvent("vehicle_candidates_found", {
      routeId: payload.routeId,
      candidateCount: payload.candidates.length,
    });
    const result = matchVehicle(payload);
    const automatic = config.matching.automaticMatchingEnabled;
    // Stateless ranking over caller-supplied candidates. Below the readiness
    // automatic selection needs, the matcher's pick is never offered as a
    // selection: like a session's, it moves to `shadowSelection`, so a client
    // that acts on `selectedVehicleId` has nothing to act on.
    const { selectedVehicleId, ...ranking } = result;
    logEvent(
      result.status !== "matched"
        ? "vehicle_match_confirmation_required"
        : !automatic
          ? "vehicle_match_shadow"
          : result.confidence === "high"
            ? "vehicle_match_high_confidence"
            : "vehicle_match_selected",
      {
        routeId: payload.routeId,
        status: result.status,
        confidence: result.confidence,
        ...(automatic ? { selectedVehicleId } : { wouldSelectVehicleId: selectedVehicleId }),
      },
    );
    return {
      response: json({
        ...(automatic ? result : ranking),
        ...(!automatic && selectedVehicleId
          ? { shadowSelection: { status: result.status, wouldSelectVehicleId: selectedVehicleId, confidence: result.confidence } }
          : {}),
        matchingMode: config.matching.mode,
        automaticSelection: automatic ? "permitted" : "withheld",
      }, 200, { "cache-control": "no-store" }),
    };
  }

  if (resolved.route === "feedback_submit") {
    const store = dependencies.feedback;
    if (!store) throw apiError("FEEDBACK_UNAVAILABLE", "feedback is not collected on this deployment");
    const input = parseFeedback(await readJsonBody(request));
    const saved = await store.add(input);
    // Counts only: the text and diagnostics stay in the store, never in a log line.
    logEvent("beta_feedback_received", { category: saved.category, diagnostics: saved.diagnostics !== undefined, durable: store.durable });
    return { response: json({ id: saved.id, receivedAt: saved.receivedAt, durable: store.durable }, 201, { "cache-control": "no-store" }) };
  }

  if (resolved.route === "operator_feedback") {
    const store = dependencies.feedback;
    if (!store) throw apiError("FEEDBACK_UNAVAILABLE", "feedback is not collected on this deployment");
    const requested = Number(url.searchParams.get("limit") ?? "50");
    const limit = Number.isInteger(requested) ? Math.min(Math.max(requested, 1), 200) : 50;
    return { response: json({ items: await store.recent(limit) }, 200, { "cache-control": "no-store" }) };
  }

  if (resolved.route === "operator_snapshot") {
    const route = routeRequestFrom(url);
    const direct = dependencies.directProvider;
    if (!direct) throw apiError("OPERATOR_DISABLED", "the operator snapshot path is not wired on this deployment");
    // Straight to the provider: no read-through cache, no CDN window, one
    // upstream request per successful poll. That is the whole point of the
    // endpoint, so it is asserted in the payload as `snapshotCache: "bypassed"`.
    const items = await direct.vehicles(route);
    return {
      cache: "bypassed",
      response: json(
        {
          items,
          meta: {
            provider: config.transitProvider,
            cityCode: route.cityCode,
            routeId: route.routeId,
            count: items.length,
            receivedAt: latestReceivedAt(items),
            freshness: freshnessPosture(config),
            snapshotCache: "bypassed",
            purpose: "controlled_ride_capture",
          },
        },
        200,
        { "cache-control": "no-store" },
      ),
    };
  }

  if (resolved.route === "operator_analyze") {
    const body = await readJsonBody(request, MAX_CAPTURE_BYTES);
    let report: unknown;
    try {
      // The capture itself is never stored and never logged: it arrives, it is
      // analysed, and only the pseudonymised report goes back out.
      report = analyzeRideCapture(body as RideCapture);
    } catch (error) {
      if (error instanceof RideCaptureInputError) throw apiError("INVALID_INPUT", error.message);
      throw error;
    }
    return { response: json(report, 200, { "cache-control": "no-store" }) };
  }

  const sessions = requireSessions(dependencies);

  if (resolved.route === "operator_live_activity_tick") {
    const pusher = dependencies.liveActivityPusher;
    if (!pusher) throw apiError("LIVE_ACTIVITY_PUSH_UNAVAILABLE", "Live Activity updates by push are not enabled on this deployment");
    return { response: json(await liveActivityTick(sessions, pusher), 200, { "cache-control": "no-store" }) };
  }

  if (resolved.route === "session_create") {
    const input = await readJsonBody(request);
    // A body the coordinator would refuse never spends the deployment's ride budget.
    validateSessionInput(input);
    const scheme = request.headers.get("x-tapso-session-auth");
    if (scheme !== "bearer-v1" && scheme !== "idempotent-v1" && (scheme !== null || !config.allowLegacySessionCreation)) {
      throw apiError("UNAUTHORIZED", "supported session authorization required");
    }
    let token: string | undefined;
    let deadline: number | undefined;
    if (scheme === "idempotent-v1") {
      const secret = readBearerToken(request.headers.get("authorization"));
      if (!secret || !/^[a-f0-9]{64}$/.test(secret)) throw apiError("UNAUTHORIZED", "creation authorization required");
      const key = request.headers.get("idempotency-key") ?? "";
      const match = /^([0-9]{13})\.[A-Za-z0-9_-]{16,64}$/.exec(key);
      const age = support.now().getTime() - Number(match?.[1]);
      if (!match || age < -60_000 || age > 300_000) throw apiError("INVALID_INPUT", "invalid or expired creation attempt");
      deadline = Number(match[1]) + 300_000;
      token = createHmac("sha256", Buffer.from(secret, "hex")).update("tapso-create-v1:" + key).digest("hex");
    } else if (request.headers.has("idempotency-key")) {
      throw apiError("INVALID_INPUT", "creation attempt requires idempotent-v1");
    } else if (scheme === "bearer-v1") {
      token = randomBytes(32).toString("hex");
    }
    await takeSessionCreateBudget(dependencies.sessionCreateBudget);
    const {session, replay} = deadline !== undefined && token
      ? await sessions.createIdempotently(input, riderSessionID(token), deadline)
      : {session: await sessions.create(input, token ? riderSessionID(token) : undefined), replay: false};
    logEvent("journey_session_created", {
      sessionRef: sessionRef(session.id),
      // How the ride's credential was negotiated: counts per scheme are the
      // evidence for retiring legacy creation (docs/validation/JOURNEY_SESSION_LOGGING.md).
      auth: scheme ?? "legacy",
      routeId: session.routeId,
      state: session.state,
      selectedVehicleId: session.selectedVehicleId,
    });
    return { response: json({ ...withLiveCoverage(session, dependencies.staticData), ...(token ? { sessionToken: token } : {}) }, replay ? 200 : 201, { "cache-control": "no-store" }) };
  }

  const sessionId = sessionIdentifier(resolved, url);
  // A legacy session is authorised by knowing its id; a scoped one by its bearer.
  const auth = sessionId.startsWith("r2_") ? "bearer" : "legacy_url_id";
  if (sessionId.startsWith("r2_")) {
    const token = readBearerToken(request.headers.get("authorization"));
    if (!token || !/^[0-9a-f]{64}$/.test(token) || sessionId.length !== 46 ||
        !timingSafeEqual(Buffer.from(sessionId), Buffer.from(riderSessionID(token)))) {
      throw apiError("UNAUTHORIZED", "session authorization required");
    }
  }

  if (resolved.route === "session_read") {
    const session = await sessions.refresh(sessionId);
    await dependencies.liveActivityPusher?.afterRead(session);
    // One line per read, by dimension (TAPSO_V1_RELEASE_CLOSURE.md, workstream L):
    // how many rides are live, rechecking or unavailable, and why, is a count over these.
    logEvent("journey_session_read", {
      sessionRef: sessionRef(session.id),
      auth,
      routeId: session.routeId,
      state: session.state,
      selected: session.selectedVehicleId !== undefined,
      remainingStops: session.progress?.remainingStops,
      progressSource: session.progress?.source,
      trackingIntegrity: session.trackingIntegrity,
      trust: session.reliability?.trust,
      provider: session.reliability?.provider,
      observation: session.reliability?.observation,
      position: session.reliability?.position,
      vehicle: session.reliability?.vehicle,
      matcherCadence: session.reliability?.matcherCadence,
    });
    return { response: json(withLiveCoverage(session, dependencies.staticData), 200, { "cache-control": "no-store" }) };
  }

  if (resolved.route === "session_end") {
    await dependencies.liveActivityPusher?.beforeEnd(sessionId);
    const ended = await sessions.end(sessionId);
    logEvent("journey_session_ended", {
      sessionRef: sessionRef(ended.id),
      auth,
      routeId: ended.routeId,
      expired: ended.expired,
      selectionMode: ended.selectionMode,
    });
    return { response: new Response(null, { status: 204, headers: { ...baseHeaders(), "cache-control": "no-store" } }) };
  }

  if (resolved.route === "session_live_activity") {
    if (request.method === "DELETE") {
      await sessions.clearLiveActivityToken(sessionId);
      return { response: new Response(null, { status: 204, headers: { ...baseHeaders(), "cache-control": "no-store" } }) };
    }
    if (dependencies.liveActivityPush?.enabled !== true) {
      throw apiError("LIVE_ACTIVITY_PUSH_UNAVAILABLE", "Live Activity updates by push are not enabled on this deployment");
    }
    const registration = await sessions.registerLiveActivityToken(sessionId, await readJsonBody(request));
    logEvent("live_activity_token_registered", {
      sessionRef: sessionRef(registration.sessionId),
      tokenFingerprint: registration.liveActivityPush.fingerprint,
    });
    return { response: json(registration, 200, { "cache-control": "no-store" }) };
  }

  const session = await sessions.confirm(sessionId, await readJsonBody(request));
  await dependencies.liveActivityPusher?.afterRead(session);
  logEvent("vehicle_match_confirmed", {
    sessionRef: sessionRef(session.id),
    auth,
    routeId: session.routeId,
    selectedVehicleId: session.selectedVehicleId,
  });
  return { response: json(withLiveCoverage(session, dependencies.staticData), 200, { "cache-control": "no-store" }) };
}

/**
 * A session on a route number TAGO has never been seen to report a bus for carries
 * `liveCoverage` (`liveCoverage.ts`), so the app can say the bus may not show up.
 * Missing or mismatched data adds nothing: the session is answered as before.
 */
function withLiveCoverage<T extends { routeId: string }>(session: T, staticData: StaticTransitData | undefined): T & { liveCoverage?: unknown } {
  const coverage = staticData?.liveCoverage();
  const catalog = staticData?.catalog();
  if (!coverage?.ok || !catalog?.ok) return session;
  const view = liveCoverageForRoute(coverage.value, catalog.value, session.routeId);
  return view ? { ...session, liveCoverage: view } : session;
}

/* ------------------------------------------------- live activity scheduler */

/** Sessions one tick looks at; a Redis `SRANDMEMBER` sample, so a larger index is covered over several ticks. */
export const LIVE_ACTIVITY_TICK_BATCH = 20;
/**
 * A tick answers within this, below a serverless function's 10 s floor. Work in
 * flight at the deadline is abandoned, not awaited: a refresh that lands later
 * is an ordinary compare-and-set write, and an unfinished push is retried by
 * the next tick from the last recorded delivery.
 */
export const LIVE_ACTIVITY_TICK_BUDGET_MS = 8_000;

const TICK_DEADLINE = Symbol("tick deadline");

/**
 * One scheduler tick: refresh each indexed ride the app has not read lately and
 * push its Live Activity, as a read by the app would. One session's failure
 * (provider, store, expiry race) is counted and the tick moves on. The answer
 * and the log carry counts only: no session id, no vehicle, no token.
 */
async function liveActivityTick(
  sessions: JourneySessionCoordinator,
  pusher: Pick<LiveActivityPusher, "afterRead">,
  budgetMs = LIVE_ACTIVITY_TICK_BUDGET_MS,
): Promise<{ sampled: number; refreshed: number; recent: number; removed: number; failed: number; deferred: number }> {
  const started = Date.now();
  let timer: ReturnType<typeof setTimeout> | undefined;
  const deadline = new Promise<typeof TICK_DEADLINE>((resolve) => {
    timer = setTimeout(() => resolve(TICK_DEADLINE), budgetMs);
  });
  const counts = { sampled: 0, refreshed: 0, recent: 0, removed: 0, failed: 0, deferred: 0 };
  try {
    const ids = await Promise.race([sessions.liveActivityTickCandidates(LIVE_ACTIVITY_TICK_BATCH), deadline]);
    if (ids === TICK_DEADLINE) return counts;
    counts.sampled = ids.length;
    for (const [index, id] of ids.entries()) {
      const work = (async () => {
        const outcome = await sessions.tickLiveActivity(id);
        if (outcome.kind === "refreshed") await pusher.afterRead(outcome.view);
        return outcome.kind;
      })();
      // The abandoned unit's own failure must not surface as an unhandled rejection.
      work.catch(() => {});
      let result: Awaited<typeof work> | typeof TICK_DEADLINE;
      try {
        result = await Promise.race([work, deadline]);
      } catch {
        counts.failed += 1;
        continue;
      }
      if (result === TICK_DEADLINE) {
        // The unit in flight and every one not started wait for the next tick.
        counts.deferred += ids.length - index;
        break;
      }
      if (result === "refreshed") counts.refreshed += 1;
      else if (result === "recent") counts.recent += 1;
      else counts.removed += 1;
    }
    return counts;
  } finally {
    clearTimeout(timer);
    logEvent("live_activity_tick", { ...counts, durationMs: Date.now() - started });
  }
}

/** Test hook: the tick with an injected budget. */
export const liveActivityTickForTest = liveActivityTick;

/* ------------------------------------------------------------------- health */

function healthPayload(
  config: TransitApiConfig,
  now: Date,
  sessions: JourneySessionCoordinator | undefined,
  liveActivityPush: TransitApiDependencies["liveActivityPush"],
  providerHealth: TransitApiDependencies["providerHealth"],
  staticData?: StaticTransitData,
  activeRideReads?: TransitApiDependencies["activeRideReads"],
): Record<string, unknown> {
  return {
    ok: true,
    service: "tapso-transit-api",
    time: now.toISOString(),
    transitProvider: config.transitProvider,
    // Presence only. The key itself is never echoed anywhere.
    liveTransitConfigured: config.liveTransitConfigured,
    /**
     * Category, not name and never value. `missing` together with
     * `deprecatedNamePresent` is the signature of the migration mistake: the
     * retired variable set on a deployment that ignores it.
     */
    credential: config.credential,
    routeCache: {
      stopTtlMs: config.cachePolicy.stopTtlMs,
      vehicleTtlMs: config.cachePolicy.vehicleTtlMs,
    },
    cachePolicy: config.cachePolicy,
    // Active rides never read the public vehicle cache above. Their own route
    // snapshot is shared for at most `shareWindowMs` (receipt time preserved),
    // per warm instance; the counters are this instance's only.
    ...(activeRideReads ? { activeRideReads: { policy: activeRideReads.policy, outcomes: activeRideReads.stats() } } : {}),
    sessionStore: config.sessions.store,
    sessions: config.sessions,
    rateLimit: config.rateLimit,
    cors: { allowedOriginCount: config.cors.allowedOrigins.length },
    // Presence and policy only. The operator token is never part of `config`.
    operator: config.operator,
    runtime: config.runtime,
    build: config.build,
    matching: {
      ...config.matching,
      // What the session coordinator actually runs, not what the configuration
      // says: wiring that handed it the requested flag instead of the granted
      // one would show here as "automatic" while everything else says shadow.
      sessionMatchingMode: sessions?.matchingMode ?? "none",
    },
    freshness: freshnessPosture(config),
    // The app asks ActivityKit for a push token only when this says enabled.
    liveActivityPush: liveActivityPush ?? { enabled: false },
    // The app fuses device evidence into a live ride only when this says enabled (rollout switch; off until the hybrid gate passes).
    hybridTracking: config.hybridTracking,
    // Which reviewed data files this build serves, by version only.
    staticData: staticDataHealth(staticData),
    // Per warm instance, never global, and never an input to a rider decision.
    ...(providerHealth ? { providerHealth: providerHealth.snapshot() } : {}),
  };
}

function staticDataHealth(staticData: StaticTransitData | undefined): Record<string, unknown> {
  if (!staticData) return { catalog: { available: false }, timetables: { available: false } };
  const catalog = staticData.catalog();
  const timetables = staticData.timetables();
  const holidays = staticData.holidays();
  return {
    catalog: catalog.ok
      ? { available: true, catalogVersion: catalog.value.catalogVersion, generatedAt: catalog.value.generatedAt, routes: catalog.value.routes.length, stops: catalog.value.stops.length }
      : { available: false, reason: catalog.reason },
    timetables: timetables.ok
      ? { available: true, bundleVersion: timetables.value.bundleVersion, retrievedOn: timetables.value.retrievedOn, parser: timetables.value.parser, datasets: timetables.value.datasets.length }
      : { available: false, reason: timetables.reason },
    holidays: holidays.ok ? { available: true, validThrough: holidays.value.validThrough, generator: holidays.value.generator } : { available: false, reason: holidays.reason },
  };
}

/* --------------------------------------------------------------- validation */

function routeRequestFrom(url: URL): { routeId: string; cityCode: string } {
  // `stdgCd` and `regionCode` belonged to a different provider whose Jeju data
  // was empty. Accepting them would silently query the wrong identifier space.
  return {
    routeId: requiredParam(url, "routeId", ROUTE_ID_PATTERN),
    cityCode: requiredParam(url, "cityCode", CITY_CODE_PATTERN),
  };
}

function optionalParam(url: URL, name: string, pattern: RegExp): string | undefined {
  const value = url.searchParams.get(name)?.trim();
  if (!value) return undefined;
  if (!pattern.test(value)) throw apiError("INVALID_INPUT", `${name} is not a valid official identifier`);
  return value;
}

function requiredParam(url: URL, name: string, pattern: RegExp): string {
  const value = url.searchParams.get(name)?.trim();
  if (!value) throw apiError("INVALID_INPUT", `${name} is required`);
  if (!pattern.test(value)) throw apiError("INVALID_INPUT", `${name} is not a valid official identifier`);
  return value;
}

async function takeSessionCreateBudget(budget: SessionCreateBudget | undefined): Promise<void> {
  if (!budget) return;
  let verdict;
  try {
    verdict = await budget.take();
  } catch (error) {
    if (error instanceof SessionCreateBudgetError) throw apiError("SESSION_STORE_UNAVAILABLE", "the session store could not be reached");
    throw error;
  }
  if (verdict.allowed) return;
  logEvent("journey_session_create_refused", { reason: "deployment_budget", limitPerMinute: budget.limitPerMinute });
  throw Object.assign(apiError("RATE_LIMITED", "too many new rides right now; try again shortly"), {
    retryAfterSeconds: verdict.retryAfterSeconds,
  });
}

function riderSessionID(token: string): string {
  return "r2_" + createHash("sha256").update(token).digest("base64url");
}

function sessionIdentifier(resolved: Resolved, url: URL): string {
  const value = resolved.sessionId ?? url.searchParams.get("sessionId") ?? url.searchParams.get("id") ?? "";
  const trimmedValue = value.trim();
  if (!trimmedValue) throw apiError("INVALID_INPUT", "session id is required");
  if (!SESSION_ID_PATTERN.test(trimmedValue)) throw apiError("INVALID_INPUT", "session id is not valid");
  return trimmedValue;
}

async function readJsonBody(request: Request, maxBytes: number = MAX_BODY_BYTES): Promise<unknown> {
  const limitText = maxBytes >= 1_024 * 1_024 ? `${Math.round(maxBytes / (1_024 * 1_024))} MiB` : `${Math.round(maxBytes / 1_024)} KiB`;
  const declared = Number(request.headers.get("content-length") ?? "0");
  if (Number.isFinite(declared) && declared > maxBytes) {
    throw apiError("PAYLOAD_TOO_LARGE", `request body exceeds ${limitText}`);
  }
  // A form-encoded post is never a legitimate call here, and refusing it keeps
  // this API out of reach of a simple cross-site form submission.
  const contentType = request.headers.get("content-type") ?? "";
  if (!contentType.toLowerCase().includes("application/json")) {
    throw apiError("INVALID_INPUT", "content-type must be application/json");
  }
  let text: string;
  try {
    text = await request.text();
  } catch {
    throw apiError("INVALID_INPUT", "request body could not be read");
  }
  if (new TextEncoder().encode(text).length > maxBytes) {
    throw apiError("PAYLOAD_TOO_LARGE", `request body exceeds ${limitText}`);
  }
  try {
    return JSON.parse(text) as unknown;
  } catch {
    throw apiError("INVALID_INPUT", "request body must be valid JSON");
  }
}

function parseMatchRequest(value: unknown): MatchRequest {
  if (!value || typeof value !== "object" || Array.isArray(value)) throw apiError("INVALID_INPUT", "JSON object required");
  const input = value as Record<string, unknown>;
  if (typeof input.routeId !== "string" || !input.routeId.trim()) throw apiError("INVALID_INPUT", "routeId is required");
  if (typeof input.boardingStopSequence !== "number" || !Number.isInteger(input.boardingStopSequence)) {
    throw apiError("INVALID_INPUT", "boardingStopSequence must be an integer");
  }
  if (typeof input.now !== "string" || Number.isNaN(new Date(input.now).valueOf())) {
    throw apiError("INVALID_INPUT", "now must be an ISO timestamp");
  }
  if (!Array.isArray(input.candidates) || input.candidates.length > 500) {
    throw apiError("INVALID_INPUT", "candidates must be an array of at most 500 items");
  }
  for (const candidate of input.candidates) {
    if (!candidate || typeof candidate !== "object" || Array.isArray(candidate)) {
      throw apiError("INVALID_INPUT", "candidate must be an object");
    }
    const record = candidate as Record<string, unknown>;
    if (typeof record.vehicleId !== "string" || typeof record.routeId !== "string" || typeof record.observedAt !== "string") {
      throw apiError("INVALID_INPUT", "candidate vehicleId, routeId, and observedAt are required");
    }
  }
  if (input.riderState !== undefined && input.riderState !== "waiting_at_stop" && input.riderState !== "on_board") {
    throw apiError("INVALID_INPUT", "riderState must be waiting_at_stop or on_board");
  }
  if (input.stops !== undefined) {
    if (!Array.isArray(input.stops) || input.stops.length > 500) {
      throw apiError("INVALID_INPUT", "stops must be an array of at most 500 items");
    }
    for (const stop of input.stops) {
      const record = stop as Record<string, unknown> | null;
      if (!record || typeof record !== "object" || typeof record.stopId !== "string"
        || typeof record.name !== "string" || typeof record.sequence !== "number" || !Number.isInteger(record.sequence)) {
        throw apiError("INVALID_INPUT", "each stop needs stopId, name, and an integer sequence");
      }
    }
  }
  if (input.recentlySeen !== undefined) {
    if (!Array.isArray(input.recentlySeen) || input.recentlySeen.length > 500) {
      throw apiError("INVALID_INPUT", "recentlySeen must be an array of at most 500 items");
    }
    for (const row of input.recentlySeen) {
      const record = row as Record<string, unknown> | null;
      if (!record || typeof record !== "object" || typeof record.vehicleId !== "string" || typeof record.routeId !== "string") {
        throw apiError("INVALID_INPUT", "each recentlySeen row needs vehicleId and routeId");
      }
    }
  }
  if (input.directionCode !== undefined && typeof input.directionCode !== "string") {
    throw apiError("INVALID_INPUT", "directionCode must be a string");
  }
  for (const field of ["boardingLatitude", "boardingLongitude"] as const) {
    if (input[field] !== undefined && (typeof input[field] !== "number" || !Number.isFinite(input[field]))) {
      throw apiError("INVALID_INPUT", `${field} must be a finite number`);
    }
  }
  // Only what a stateless request can carry. Session memory (`passage`) and the
  // session's declaration time belong to a journey session, never to a caller.
  const request: MatchRequest = {
    routeId: input.routeId,
    boardingStopSequence: input.boardingStopSequence,
    now: input.now,
    candidates: input.candidates as MatchRequest["candidates"],
  };
  if (input.directionCode !== undefined) request.directionCode = input.directionCode as string;
  if (input.boardingLatitude !== undefined) request.boardingLatitude = input.boardingLatitude as number;
  if (input.boardingLongitude !== undefined) request.boardingLongitude = input.boardingLongitude as number;
  if (input.riderState !== undefined) request.riderState = input.riderState as MatchRequest["riderState"];
  if (input.stops !== undefined) request.stops = input.stops as MatchRequest["stops"];
  if (input.recentlySeen !== undefined) request.recentlySeen = input.recentlySeen as MatchRequest["recentlySeen"];
  return request;
}

/* ------------------------------------------------------------------- limits */

function isOperatorRoute(route: Route): boolean {
  return route === "operator_snapshot" || route === "operator_analyze" || route === "operator_live_activity_tick" || route === "operator_feedback";
}

function enforceRateLimit(dependencies: TransitApiDependencies, address: string, route: Route): void {
  const { limiter, operatorLimiter, config } = dependencies;
  // The operator budget is separate in both directions: a ride cannot exhaust
  // the public allowance, and public traffic cannot starve a ride in progress.
  const selected = isOperatorRoute(route) ? operatorLimiter : limiter;
  if (!selected) return;
  if (!isOperatorRoute(route) && !config.rateLimit.enabled) return;
  const verdict = selected.consume(`${address}:${bucketFor(route)}`);
  if (verdict.allowed) return;
  throw Object.assign(apiError("RATE_LIMITED", "too many requests"), {
    retryAfterSeconds: verdict.retryAfterSeconds,
  });
}

function enforceFeedbackLimit(dependencies: TransitApiDependencies, address: string): void {
  const verdict = dependencies.feedbackLimiter?.consume(`${address}:feedback`);
  if (!verdict || verdict.allowed) return;
  throw Object.assign(apiError("RATE_LIMITED", "too many reports right now; try again shortly"), {
    retryAfterSeconds: verdict.retryAfterSeconds,
  });
}

function bucketFor(route: Route): string {
  if (isOperatorRoute(route)) return "operator";
  if (route === "places") return "places";
  if (route === "feedback_submit") return "feedback";
  return route === "health" ? "health" : "api";
}

/**
 * Rejects before any upstream call. The reply says only that authorisation
 * failed: whether the token was absent, malformed, or simply wrong is not
 * something an unauthenticated caller gets to learn.
 */
function requireOperator(dependencies: TransitApiDependencies, request: Request): void {
  const { operatorToken, config } = dependencies;
  if (!config.operator.enabled || !operatorToken) {
    throw apiError("OPERATOR_DISABLED", "ride capture endpoints are not enabled on this deployment");
  }
  const presented = readBearerToken(request.headers.get("authorization"));
  if (!operatorTokenMatches(operatorToken, presented)) {
    throw apiError("UNAUTHORIZED", "operator authorization required");
  }
}

function requireSessions(dependencies: TransitApiDependencies): JourneySessionCoordinator {
  const { sessions, config } = dependencies;
  if (sessions && config.sessions.enabled) return sessions;
  // The reason, as the configuration knows it: a client and an operator act
  // differently on "not durable here", "wrong namespace" and "switched off".
  throw apiError(
    "SESSIONS_UNAVAILABLE",
    config.sessions.problem
      ? `ride sessions are disabled on this deployment: ${config.sessions.problem}`
      : config.sessions.store === "memory"
        ? "ride sessions are held in one process's memory and are disabled on this deployment"
        : "ride sessions are disabled on this deployment by configuration",
  );
}

function clientAddress(request: Request, context: RequestContext): string {
  // Only trustworthy because Vercel's proxy rewrites these headers. The local
  // adapter passes the peer address instead and sets no headers.
  const real = request.headers.get("x-real-ip")?.trim();
  if (real) return real;
  const forwarded = request.headers.get("x-forwarded-for");
  const first = forwarded?.split(",")[0]?.trim();
  if (first) return first;
  return context.clientAddress?.trim() || "unknown";
}

/* --------------------------------------------------------------------- CORS */

function corsHeaders(config: TransitApiConfig, origin: string | null): Record<string, string> {
  // Native iOS is not a CORS client. A browser origin is allowed only when an
  // operator listed it, so the default deployment answers no browser at all.
  if (config.cors.allowedOrigins.length === 0) return { vary: "Origin" };
  if (!origin || !config.cors.allowedOrigins.includes(origin)) return { vary: "Origin" };
  return {
    vary: "Origin",
    "access-control-allow-origin": origin,
    "access-control-allow-methods": "GET, POST, PUT, DELETE, OPTIONS",
    "access-control-allow-headers": "content-type, authorization, x-tapso-session-auth, idempotency-key",
    "access-control-max-age": "600",
    // A browser script may read only safelisted response headers unless they
    // are exposed. The web rider waits out Retry-After on 429/503 like the app.
    "access-control-expose-headers": "retry-after",
  };
}

function preflight(
  config: TransitApiConfig,
  resolved: Resolved | undefined,
  cors: Record<string, string>,
): Response {
  const allowed = config.cors.allowedOrigins.length > 0 && "access-control-allow-origin" in cors;
  const headers: Record<string, string> = { ...baseHeaders(), ...cors, "cache-control": "no-store" };
  if (resolved) headers.allow = [...resolved.methods, "OPTIONS"].join(", ");
  return new Response(null, { status: allowed ? 204 : 403, headers });
}

/* ---------------------------------------------------------------- responses */

function baseHeaders(): Record<string, string> {
  return {
    "x-content-type-options": "nosniff",
    "referrer-policy": "no-referrer",
  };
}

function json(body: unknown, status: number, headers: Record<string, string> = {}): Response {
  return new Response(JSON.stringify(body), {
    status,
    headers: {
      "content-type": "application/json; charset=utf-8",
      ...baseHeaders(),
      ...headers,
    },
  });
}

/**
 * The shared CDN, not the browser, is what bounds upstream fan-out across
 * serverless instances, so `s-maxage` mirrors the in-process TTL exactly and no
 * stale-while-revalidate window is granted to freshness-sensitive data.
 */
function sharedCacheControl(ttlMs: number): Record<string, string> {
  const seconds = Math.max(0, Math.round(ttlMs / 1_000));
  if (seconds === 0) return { "cache-control": "no-store" };
  return { "cache-control": `public, max-age=0, s-maxage=${seconds}, must-revalidate` };
}

function withHeaders(response: Response, headers: Record<string, string>): Response {
  for (const [name, value] of Object.entries(headers)) response.headers.set(name, value);
  return response;
}

function latestReceivedAt(items: Array<{ receivedAt?: string }>): string | undefined {
  let latest: string | undefined;
  for (const item of items) {
    if (!item.receivedAt) continue;
    if (latest === undefined || item.receivedAt > latest) latest = item.receivedAt;
  }
  return latest;
}

function safeUrl(value: string): URL | undefined {
  try {
    return new URL(value, "http://transit.invalid");
  } catch {
    return undefined;
  }
}

/** Only official public identifiers are logged; never a credential or a query blob. */
function safeQueryFields(route: Route | undefined, url: URL | undefined): LogFields {
  if (!url || !route || route.startsWith("session_") || route.startsWith("operator_")) return {};
  const fields: LogFields = {};
  const cityCode = url.searchParams.get("cityCode");
  const routeId = url.searchParams.get("routeId");
  const routeNumber = url.searchParams.get("routeNo");
  if (cityCode && CITY_CODE_PATTERN.test(cityCode)) fields.cityCode = cityCode;
  if (routeId && ROUTE_ID_PATTERN.test(routeId)) fields.routeId = safeTransitLogId(routeId);
  if (routeNumber && ROUTE_NUMBER_PATTERN.test(routeNumber)) fields.routeNo = safeTransitLogId(routeNumber);
  return fields;
}

/* ------------------------------------------------------------------- errors */

export interface ApiError extends Error {
  code: string;
  retryAfterSeconds?: number;
}

export function apiError(code: string, message: string): ApiError {
  return Object.assign(new Error(message), { code });
}

const STATUS_BY_CODE: Record<string, number> = {
  INVALID_INPUT: 400,
  UNAUTHORIZED: 401,
  NOT_FOUND: 404,
  SESSION_NOT_FOUND: 404,
  METHOD_NOT_ALLOWED: 405,
  SESSION_ID_COLLISION: 409,
  SESSION_WRITE_CONFLICT: 409,
  SESSION_EXPIRED: 410,
  PAYLOAD_TOO_LARGE: 413,
  RATE_LIMITED: 429,
  PROVIDER_RESPONSE_INVALID: 502,
  // The upstream feed could not be reached or answered with an HTTP error.
  PROVIDER_UNAVAILABLE: 502,
  // The upstream feed refused the request for its rate limit (TAGO HTTP 429):
  // temporary, with Retry-After. Not "no bus", and not TAPSO's own RATE_LIMITED.
  PROVIDER_RATE_LIMITED: 503,
  // The upstream feed did not answer within TAPSO's deadline. Distinct from
  // INTERNAL_ERROR (TAPSO broke) and from an empty vehicle list (no bus).
  PROVIDER_TIMEOUT: 504,
  BLOCKED_BY_CREDENTIALS: 503,
  SESSIONS_UNAVAILABLE: 503,
  LIVE_ACTIVITY_PUSH_UNAVAILABLE: 503,
  // The store is reachable or it is not. A session that cannot be read is
  // never reported as a session that does not exist.
  SESSION_STORE_UNAVAILABLE: 503,
  FEEDBACK_UNAVAILABLE: 503,
  OPERATOR_DISABLED: 503,
  CATALOG_UNAVAILABLE: 503,
  TIMETABLES_UNAVAILABLE: 503,
  PLACES_UNAVAILABLE: 503,
  PLACES_UPSTREAM_FAILED: 502,
  PLACES_TIMEOUT: 504,
};

function errorResponse(
  error: unknown,
  log: (level: LogLevel, event: string, fields: LogFields) => void,
  requestId: string,
): Response {
  const reportedCode = error && typeof error === "object" && "code" in error ? (error as ApiError).code : undefined;
  const code = typeof reportedCode === "string" && Object.hasOwn(STATUS_BY_CODE, reportedCode)
    ? reportedCode : "INTERNAL_ERROR";
  const status = STATUS_BY_CODE[code] ?? 500;
  // Unexpected exceptions can carry request data in messages, causes and metadata.
  const message = code === "INTERNAL_ERROR"
    ? "internal error"
    : error instanceof Error
      ? error.message
      : "request failed";
  if (status >= 500) {
    log("error", "transit_api_unhandled", {
      code,
      requestId,
    });
  }
  const headers: Record<string, string> = { "cache-control": "no-store" };
  const retryAfter = error && typeof error === "object" ? (error as ApiError).retryAfterSeconds : undefined;
  if (retryAfter !== undefined) headers["retry-after"] = String(retryAfter);
  return json({ error: code, message }, status, headers);
}

function defaultLog(level: LogLevel, event: string, fields: LogFields): void {
  const line = JSON.stringify({ timestamp: new Date().toISOString(), level, event, ...fields });
  if (level === "error") console.error(line);
  else if (level === "warn") console.warn(line);
  else console.info(line);
}
