/**
 * The rider web client's only network path to the TAPSO transit API.
 *
 * Shapes are the server's (`services/api/src/journeySession.ts`,
 * `officialTimetable.ts`, `nightGuard.ts`), trimmed to what the web reads.
 * Failures are classified exactly like the native client
 * (`TransitAPIFailure.classify` in `TransitAPIModels.swift`) so both clients
 * say the same thing for the same server answer, plus one web-only case:
 * `unreachable`, a browser that is online but cannot reach the API at all
 * (a blocked origin, DNS or TLS failure). Browsers do not tell these apart.
 */

export type JourneySessionState =
  | "awaiting_match"
  | "confirmation_required"
  | "tracking"
  | "degraded"
  | "arrived"
  | "passed_destination"
  | "lost";

export interface StopOnRoute {
  stopId: string;
  name: string;
  sequence: number;
  latitude?: number;
  longitude?: number;
}

export interface JourneyProgressView {
  currentStopSequence: number;
  currentStopId?: string;
  remainingStops: number;
  phase: string;
  source: string;
  evidenceAt?: string;
  evidenceAtIs?: string;
}

export interface RideReliabilityView {
  provider: "responding" | "temporarily_unavailable";
  observation: string;
  position: "official" | "last_known" | "unavailable";
  vehicle: "confirmed" | "rechecking" | "lost";
  trust: "live" | "rechecking" | "unavailable";
}

export interface JourneySessionView {
  id: string;
  routeId: string;
  cityCode: string;
  boardingStop: StopOnRoute;
  destinationStop: StopOnRoute;
  riderState?: string;
  language?: string;
  selectedVehicleId?: string;
  selectionMode?: "automatic" | "explicit";
  state: JourneySessionState;
  progress?: JourneyProgressView;
  candidates?: Array<{ vehicleId: string; stopOffset?: number; rejectedReasons?: string[] }>;
  vehicleChoice?: {
    presentation: "rider_identifies" | "matcher_suggestion";
    readiness: string;
    vehicles: Array<{ vehicleId: string; stopsAway?: number; stopsPast?: number }>;
  };
  matchingMode?: "shadow" | "automatic";
  providerRead?: { state: "failed"; consecutiveFailures: number };
  reliability?: RideReliabilityView;
  liveCoverage?: { status: string };
  trackingIntegrity?: string;
  createdAt: string;
  updatedAt: string;
  expiresAt: string;
  /** Present only on creation: the ride bearer. Never logged, never put in a URL. */
  sessionToken?: string;
}

export interface TimetableDeparture {
  time: string;
  nextDay?: boolean;
  conditional?: boolean;
}

export interface NightGuardEntry {
  direction?: string;
  timepoint?: string;
  status: string;
  [key: string]: unknown;
}

export type TransitFailureName =
  | "offline"
  | "unreachable"
  | "timedOut"
  | "providerTimeout"
  | "providerUnavailable"
  | "providerInvalid"
  | "sessionsUnavailable"
  | "serviceUnavailable"
  | "sessionNotFound"
  | "sessionExpired"
  | "rateLimited"
  | "rejected"
  | "unauthorized"
  | "conflict"
  | "server"
  | "unexpectedResponse";

export class TransitFailure extends Error {
  readonly failure: TransitFailureName;
  readonly status: number | null;
  readonly code: string | null;
  /** Seconds, only when the API exposed `Retry-After` to this origin. */
  readonly retryAfterSeconds: number | null;

  constructor(failure: TransitFailureName, status: number | null = null, code: string | null = null, retryAfterSeconds: number | null = null) {
    super(failure);
    this.name = "TransitFailure";
    this.failure = failure;
    this.status = status;
    this.code = code;
    this.retryAfterSeconds = retryAfterSeconds;
  }

  /** Worth trying again shortly without asking the rider to do anything (`TransitAPIFailure.isTransient`). */
  get isTransient(): boolean {
    switch (this.failure) {
      case "offline": case "unreachable": case "timedOut": case "providerTimeout": case "providerUnavailable":
      case "providerInvalid": case "rateLimited": case "server": case "unexpectedResponse":
        return true;
      default:
        return false;
    }
  }

  /** The request may or may not have reached the server: a mutation must not be assumed either way. */
  get isAmbiguous(): boolean {
    return this.status === null || this.status >= 500;
  }

  get copyKey(): string {
    return this.failure === "unreachable" || this.failure === "unauthorized" || this.failure === "conflict"
      ? `web.error.${this.failure}`
      : `live.error.${this.failure}`;
  }
}

/** `TransitAPIFailure.classify(status:code:)`, with 401 and 409 kept distinct for credential handling. */
export function classify(status: number, code: string | null): TransitFailureName {
  switch (code) {
    case "PROVIDER_TIMEOUT": return "providerTimeout";
    case "PROVIDER_UNAVAILABLE": case "PROVIDER_RATE_LIMITED": return "providerUnavailable";
    case "PROVIDER_RESPONSE_INVALID": return "providerInvalid";
    case "SESSIONS_UNAVAILABLE": case "SESSION_STORE_UNAVAILABLE": return "sessionsUnavailable";
    case "BLOCKED_BY_CREDENTIALS": return "serviceUnavailable";
    case "SESSION_NOT_FOUND": return "sessionNotFound";
    case "SESSION_EXPIRED": return "sessionExpired";
    case "RATE_LIMITED": return "rateLimited";
    case "UNAUTHORIZED": return "unauthorized";
    case "SESSION_ID_COLLISION": case "SESSION_WRITE_CONFLICT": return "conflict";
    case "INVALID_INPUT": case "PAYLOAD_TOO_LARGE": case "METHOD_NOT_ALLOWED": case "NOT_FOUND": return "rejected";
    default: break;
  }
  if (status === 401) return "unauthorized";
  if (status === 409) return "conflict";
  if (status === 408) return "timedOut";
  if (status === 410) return "sessionExpired";
  if (status === 429) return "rateLimited";
  if (status >= 400 && status <= 499) return "rejected";
  if (status === 504) return "providerTimeout";
  return "server";
}

export interface ApiClientOptions {
  baseUrl: string;
  fetchImpl?: typeof fetch;
  /** Per request; the API's own provider deadline is shorter. */
  timeoutMs?: number;
  isOnline?: () => boolean;
}

export interface RequestOptions {
  method?: "GET" | "POST" | "DELETE";
  body?: unknown;
  headers?: Record<string, string>;
  signal?: AbortSignal;
  timeoutMs?: number;
  /** `no-store` unless a response is public and versioned (the catalog). */
  cache?: RequestCache;
}

export class TransitApiClient {
  readonly baseUrl: string;
  private readonly fetchImpl: typeof fetch;
  private readonly timeoutMs: number;
  private readonly isOnline: () => boolean;

  constructor(options: ApiClientOptions) {
    this.baseUrl = options.baseUrl.replace(/\/+$/, "");
    this.fetchImpl = options.fetchImpl ?? ((...args) => fetch(...args));
    this.timeoutMs = options.timeoutMs ?? 20_000;
    this.isOnline = options.isOnline ?? (() => (typeof navigator === "undefined" ? true : navigator.onLine !== false));
  }

  async request<T>(path: string, options: RequestOptions = {}): Promise<{ status: number; body: T | null }> {
    const controller = new AbortController();
    const timeout = setTimeout(() => controller.abort(new DOMException("timeout", "TimeoutError")), options.timeoutMs ?? this.timeoutMs);
    const onAbort = () => controller.abort(options.signal?.reason);
    options.signal?.addEventListener("abort", onAbort, { once: true });
    let response: Response;
    let parsed: unknown = null;
    let parseFailed = false;
    try {
      response = await this.fetchImpl(`${this.baseUrl}${path}`, {
        method: options.method ?? "GET",
        headers: {
          accept: "application/json",
          ...(options.body !== undefined ? { "content-type": "application/json" } : {}),
          ...options.headers,
        },
        body: options.body === undefined ? undefined : JSON.stringify(options.body),
        signal: controller.signal,
        // The ride bearer travels in a header; nothing else identifies the rider.
        credentials: "omit",
        cache: options.cache ?? "no-store",
        referrerPolicy: "no-referrer",
      });
      // Fetch resolves on headers. Keep both deadline and cancellation through the body.
      if (response.status === 204 || response.status === 304) return { status: response.status, body: null };
      try {
        const text = await response.text();
        parsed = text ? JSON.parse(text) : null;
      } catch (error) {
        if (controller.signal.aborted) throw error;
        parseFailed = true;
      }
    } catch (error) {
      if (options.signal?.aborted) throw error;
      if (controller.signal.aborted) throw new TransitFailure("timedOut");
      throw new TransitFailure(this.isOnline() ? "unreachable" : "offline");
    } finally {
      clearTimeout(timeout);
      options.signal?.removeEventListener("abort", onAbort);
    }

    if (response.ok) {
      if (parseFailed || parsed === null || typeof parsed !== "object") throw new TransitFailure("unexpectedResponse", response.status);
      return { status: response.status, body: parsed as T };
    }
    const code = !parseFailed && parsed && typeof parsed === "object" && typeof (parsed as { error?: unknown }).error === "string"
      ? (parsed as { error: string }).error
      : null;
    const retry = Number(response.headers.get("retry-after"));
    throw new TransitFailure(classify(response.status, code), response.status, code, Number.isFinite(retry) && retry > 0 ? retry : null);
  }

  /* ------------------------------------------------------------ static data */

  async catalog(signal?: AbortSignal): Promise<unknown> {
    // A large body over a slow island connection: a longer deadline than a poll.
    // Public and content-versioned (ETag = catalog version): the HTTP cache may keep and revalidate it.
    return (await this.request<unknown>("/v1/catalog", { signal, timeoutMs: 45_000, cache: "default" })).body;
  }

  async timetable(routeNo: string, signal?: AbortSignal): Promise<TimetableResponse> {
    return (await this.request<TimetableResponse>(`/v1/timetables?routeNo=${encodeURIComponent(routeNo)}`, { signal })).body!;
  }

  async nightGuard(routeNo: string, signal?: AbortSignal): Promise<NightGuardResponse> {
    return (await this.request<NightGuardResponse>(`/v1/night-guard?routeNo=${encodeURIComponent(routeNo)}`, { signal })).body!;
  }

  /* --------------------------------------------------------------- sessions */

  async createSession(input: SessionCreateInput, auth: { secret: string; key: string }, signal?: AbortSignal): Promise<{ session: JourneySessionView; replay: boolean }> {
    const { status, body } = await this.request<JourneySessionView>("/v1/sessions", {
      method: "POST",
      body: input,
      signal,
      headers: {
        "x-tapso-session-auth": "idempotent-v1",
        authorization: `Bearer ${auth.secret}`,
        "idempotency-key": auth.key,
      },
    });
    return { session: body!, replay: status === 200 };
  }

  async readSession(id: string, token: string, signal?: AbortSignal): Promise<JourneySessionView> {
    return (await this.request<JourneySessionView>(`/v1/sessions/${encodeURIComponent(id)}`, {
      signal,
      headers: { authorization: `Bearer ${token}` },
    })).body!;
  }

  async confirmVehicle(id: string, token: string, vehicleId: string, signal?: AbortSignal): Promise<JourneySessionView> {
    return (await this.request<JourneySessionView>(`/v1/sessions/${encodeURIComponent(id)}/confirm`, {
      method: "POST",
      body: { vehicleId },
      signal,
      headers: { authorization: `Bearer ${token}` },
    })).body!;
  }

  async endSession(id: string, token: string, signal?: AbortSignal): Promise<void> {
    await this.request<null>(`/v1/sessions/${encodeURIComponent(id)}`, {
      method: "DELETE",
      signal,
      headers: { authorization: `Bearer ${token}` },
    });
  }
}

export interface SessionCreateInput {
  routeId: string;
  cityCode: string;
  boardingStopSequence: number;
  destinationStopSequence: number;
  riderState?: "waiting_at_stop" | "on_board";
  language?: "ko" | "en" | "ja" | "zh-Hans";
}

export interface TimetableResponse {
  item: RouteTimetableView;
  meta: { label: string; asOf: string; freshness: string; bundleVersion: string };
}

export interface RouteTimetableView {
  routeNo: string;
  status: string;
  [key: string]: unknown;
}

export interface NightGuardResponse {
  item: NightGuardView;
}

export interface NightGuardView {
  routeNo: string;
  [key: string]: unknown;
}
