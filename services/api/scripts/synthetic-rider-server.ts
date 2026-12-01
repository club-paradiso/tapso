/**
 * SYNTHETIC transit API for the rider web app's local browser tests.
 *
 * The real request handler (`apiRouter.ts`), the real session coordinator and
 * the real reviewed data files (catalog, timetables, holidays), with one
 * substitution: the live provider. Buses here are invented, on a virtual
 * clock the test moves, and their plates start with "SYN" so no screenshot
 * can be mistaken for a real bus. Never deployed (`.vercelignore` excludes
 * `scripts/`), never pointed at TAGO, no credential.
 *
 *   node --experimental-strip-types scripts/synthetic-rider-server.ts --port=8790 --origin=http://127.0.0.1:4173
 *
 * Test controls (this process only): POST /__synthetic/advance {"seconds":20,"stops":1}
 * moves the clock and the buses; POST /__synthetic/mode {"mode":"normal|outage|timeout|empty"}.
 */
import { createServer } from "node:http";
import { gzipSync } from "node:zlib";
import { readTransitApiConfig } from "../src/apiConfig.ts";
import { createTransitApiHandler } from "../src/apiRouter.ts";
import { ActiveRideSnapshotProvider } from "../src/activeRideSnapshot.ts";
import { CachedTransitProvider } from "../src/cachedTransitProvider.ts";
import type { RouteRequest, StopOnRoute, VehicleObservation } from "../src/domain.ts";
import { JourneySessionCoordinator } from "../src/journeySession.ts";
import { ProviderTimeoutError, ProviderUnavailableError, type TransitProvider } from "../src/provider.ts";
import { MemoryJourneySessionStore } from "../src/sessionStore.ts";
import { fileStaticTransitData } from "../src/staticTransitData.ts";
import { routeStops } from "../src/transitCatalog.ts";

const args = Object.fromEntries(process.argv.slice(2).map((arg) => arg.replace(/^--/, "").split("=")) as Array<[string, string]>);
const port = Number(args.port ?? 8790);
const origin = args.origin ?? "http://127.0.0.1:4173";

let offsetMs = 0;
const now = () => Date.now() + offsetMs;

const staticData = fileStaticTransitData();
const loaded = staticData.catalog();
if (!loaded.ok) throw new Error(`catalog: ${loaded.reason}`);
const catalog = loaded.value;

type Mode = "normal" | "outage" | "timeout" | "empty";
let mode: Mode = "normal";
const stats = { created: 0, replayed: 0, reads: 0, unauthorized: 0 };
/** Where each synthetic bus is, as a position index along its variant. */
const positions = new Map<string, Array<{ vehicleId: string; position: number }>>();

function stopsOf(routeId: string): StopOnRoute[] {
  const route = catalog.routes.find((entry) => entry.routeId === routeId);
  return route ? routeStops(catalog, route) : [];
}

function busesOn(routeId: string): Array<{ vehicleId: string; position: number }> {
  let buses = positions.get(routeId);
  if (!buses) {
    const count = stopsOf(routeId).length;
    // Two buses per variant: one a few stops into the route, one further back.
    buses = [
      { vehicleId: `SYN70자${routeId.slice(-4)}`, position: Math.min(count - 1, Math.max(0, Math.floor(count / 4))) },
      { vehicleId: `SYN71자${routeId.slice(-4)}`, position: 0 },
    ];
    positions.set(routeId, buses);
  }
  return buses;
}

const provider: TransitProvider = {
  async stops(request: RouteRequest) {
    const stops = stopsOf(request.routeId);
    if (stops.length === 0) throw new ProviderUnavailableError("no such synthetic route");
    return stops;
  },
  async vehicles(request: RouteRequest): Promise<VehicleObservation[]> {
    if (mode === "outage") throw new ProviderUnavailableError("synthetic outage");
    if (mode === "timeout") throw new ProviderTimeoutError("synthetic timeout");
    if (mode === "empty") return [];
    const stops = stopsOf(request.routeId);
    const receivedAt = new Date(now()).toISOString();
    return busesOn(request.routeId)
      .filter((bus) => bus.position < stops.length)
      .map((bus) => {
        const stop = stops[bus.position]!;
        return {
          vehicleId: bus.vehicleId,
          routeId: request.routeId,
          observedAt: "1970-01-01T00:00:00.000Z",
          timestampSource: "unavailable",
          receivedAt,
          stopId: stop.stopId,
          stopName: stop.name,
          stopSequence: stop.sequence,
          ...(stop.latitude !== undefined ? { latitude: stop.latitude, longitude: stop.longitude } : {}),
        };
      });
  },
};

const config = readTransitApiConfig(
  { TAGO_SERVICE_KEY: "synthetic-not-a-key", TRANSIT_SESSIONS_ENABLED: "true", TRANSIT_ALLOWED_ORIGINS: origin, TRANSIT_RATE_LIMIT_PER_MINUTE: "0" },
  { nodeVersion: process.version },
);
/**
 * Built fresh on every reset: the virtual clock goes back to real time then,
 * and caches stamped on the old clock would otherwise look fresh forever.
 */
function build() {
  const cached = new CachedTransitProvider(provider, { stopTtlMs: config.cachePolicy.stopTtlMs, vehicleTtlMs: 1 });
  const activeRideReads = new ActiveRideSnapshotProvider(provider, { now });
  const sessions = new JourneySessionCoordinator(activeRideReads, {
    automaticMatchingEnabled: false,
    store: new MemoryJourneySessionStore({ now: () => new Date(now()) }),
    now: () => new Date(now()),
  });
  return createTransitApiHandler({
    config,
    discovery: {
      async cities() { return [{ cityCode: "39", name: "제주특별자치도 (SYNTHETIC)" }]; },
      async routes(_cityCode: string, routeNumber: string) {
        return catalog.routes.filter((route) => route.routeNo === routeNumber).map((route) => ({ routeId: route.routeId, routeNumber: route.routeNo }));
      },
    },
    provider: cached,
    sessions,
    activeRideReads,
    staticData,
    now: () => new Date(now()),
    log: () => {},
  });
}
let handler = build();

const server = createServer(async (request, response) => {
  const url = new URL(request.url ?? "/", "http://127.0.0.1");
  const chunks: Buffer[] = [];
  for await (const chunk of request) chunks.push(Buffer.from(chunk));
  const body = Buffer.concat(chunks);

  if (url.pathname.startsWith("/__synthetic/")) {
    const input = body.length ? JSON.parse(body.toString("utf8")) : {};
    if (url.pathname === "/__synthetic/advance") {
      offsetMs += Number(input.seconds ?? 20) * 1_000;
      const stops = Number(input.stops ?? 1);
      for (const buses of positions.values()) for (const bus of buses) bus.position += stops;
    } else if (url.pathname === "/__synthetic/mode") {
      mode = (["normal", "outage", "timeout", "empty"] as const).includes(input.mode) ? input.mode : "normal";
    } else if (url.pathname === "/__synthetic/reset") {
      positions.clear();
      mode = "normal";
      offsetMs = 0;
      handler = build();
      Object.assign(stats, { created: 0, replayed: 0, reads: 0, unauthorized: 0 });
    } else if (url.pathname === "/__synthetic/place") {
      // Put the first bus of a variant a given number of stops before a sequence.
      const stops = stopsOf(String(input.routeId));
      const target = stops.findIndex((stop) => stop.sequence === Number(input.sequence));
      busesOn(String(input.routeId))[0]!.position = Math.max(0, target - Number(input.before ?? 3));
    }
    response.writeHead(200, { "content-type": "application/json", "access-control-allow-origin": origin });
    response.end(JSON.stringify({ mode, offsetMs, stats, positions: Object.fromEntries(positions) }));
    return;
  }

  const headers = new Headers();
  for (const [name, value] of Object.entries(request.headers)) if (typeof value === "string") headers.set(name, value);
  const method = request.method ?? "GET";
  const result = await handler(new Request(url, { method, headers, ...(method === "GET" || method === "HEAD" ? {} : { body }) }), { clientAddress: "127.0.0.1" });
  if (url.pathname === "/v1/sessions" && method === "POST") {
    if (result.status === 201) stats.created += 1;
    if (result.status === 200) stats.replayed += 1;
  }
  if (url.pathname.startsWith("/v1/sessions/") && method === "GET") stats.reads += 1;
  if (result.status === 401) stats.unauthorized += 1;
  const out: Record<string, string> = {};
  result.headers.forEach((value, name) => { out[name] = value; });
  let payload = result.body ? Buffer.from(await result.arrayBuffer()) : undefined;
  // Compressed like the Vercel CDN, so transfer sizes in browser tests are realistic.
  if (payload && payload.length > 1_024 && /gzip/.test(String(request.headers["accept-encoding"] ?? ""))) {
    payload = gzipSync(payload);
    out["content-encoding"] = "gzip";
    out["content-length"] = String(payload.length);
  }
  response.writeHead(result.status, out);
  response.end(payload);
});

server.listen(port, "127.0.0.1", () => {
  console.log(`SYNTHETIC rider API on http://127.0.0.1:${port} (origin ${origin})`);
});
