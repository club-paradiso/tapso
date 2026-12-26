import assert from "node:assert/strict";
import test from "node:test";
import { probe } from "./production.mjs";

const collector = "https://synthetic.up.railway.app/health";
const now = Date.parse("2026-12-26T15:00:00Z");
const expected = { catalogVersion: "c", routes: 5, stops: 12, bundleVersion: "t", retrievedOn: "2026-12-21", datasets: 2 };

async function exercise(modify = () => {}, source = collector) {
  const h = {
    ok: true, service: "tapso-transit-api", build: { environment: "production" },
    sessionStore: "redis", liveTransitConfigured: true, matching: { mode: "shadow", automaticMatchingEnabled: false },
    hybridTracking: { enabled: false }, liveActivityPush: { enabled: false },
    staticData: {
      catalog: { available: true, ...expected }, timetables: { available: true, ...expected },
      holidays: { available: true, validThrough: "2027-12-31" },
    },
  };
  const c = {
    ok: true, service: "tapso-ride-collector", liveTransitConfigured: true,
    fieldValidationStorage: "upstash", betaRestartRecovery: "durable_journal",
    liveActivityTicker: { state: "enabled", apnsPush: "disabled", last: { at: new Date(now - 299_000).toISOString(), outcome: "push_unavailable" } },
  };
  const options = { cors: "https://tapso-nu.vercel.app", shell: 200 };
  modify(h, c, options);
  const urls = [];
  let elapsed = 0;
  const fetchImpl = async (url, init) => {
    assert.equal(init.method, undefined);
    assert.equal(init.redirect, "error");
    urls.push(url);
    elapsed += options.latency ?? 0;
    if (url.endsWith("/app/")) return new Response('href="/app/manifest.webmanifest" https://tapso-api.vercel.app', { status: options.shell });
    if (url.endsWith("webmanifest")) return Response.json({ scope: "/app/", start_url: "/app/", display: "standalone" });
    if (url === collector) return Response.json(c);
    if (url !== "https://tapso-api.vercel.app/health") throw Error("unrecognized");
    return Response.json(h, { headers: { "access-control-allow-origin": options.cors } });
  };
  const rows = await probe({ fetchImpl, clock: () => now + elapsed, expected, collector: source });
  return { rows, urls, failed: rows.filter(row => row.status === "FAIL").map(row => row.label) };
}

test("disabled APNs is blocked even when the collector correctly pauses for five minutes", async () => {
  const { rows, failed, urls } = await exercise();
  assert.equal(urls.length, 4);
  assert.deepEqual(failed, []);
  assert.ok(rows.find(r => r.status === "BLOCKED"));
  assert.ok(rows.find(r => r.label.endsWith("KST days 6")));
});

test("one broken service never masks failures of the others", async () => {
  const { failed } = await exercise((h, c, options) => {
    options.shell = 503;
    options.cors = "*";
    h.matching.automaticMatchingEnabled = true;
    h.staticData.catalog.routes--;
    c.liveActivityTicker.last.at = "2026-12-26T12:00:00Z";
  });
  assert.equal(failed.length, 5);
  assert.ok(failed.some(label => label.includes("ticker")));
});

test("stale timetable, expired holiday calendar and instance-local rate limits stay distinct", async () => {
  const { rows, failed } = await exercise(h => {
    h.staticData.timetables.retrievedOn = "2026-01-01";
    h.staticData.holidays.validThrough = "2026-12-26";
    h.providerHealth = { outcomes: { PROVIDER_RATE_LIMITED: 1 } };
  });
  assert.equal(failed.length, 3);
  assert.equal(rows.filter(r => r.status === "WARN").length, 1);
});

test("a refused tick cannot pass after APNs is turned on", async () => {
  const { failed } = await exercise((h, c) => {
    h.liveActivityPush.enabled = true;
    c.liveActivityTicker.apnsPush = "enabled";
    c.liveActivityTicker.last = { at: new Date(now).toISOString(), outcome: "unauthorized" };
  });
  assert.equal(failed.length, 1);
  assert.match(failed[0], /ticker/);
});

test("optional collector configuration cannot redirect a read to another endpoint", async () => {
  for (const source of ["", "http://localhost/health", collector + "?token=secret"]) {
    const { urls, failed, rows } = await exercise(undefined, source);
    assert.equal(urls.length, 3);
    assert.equal(failed.length, source ? 1 : 0);
    assert.ok(!JSON.stringify(rows).includes("secret"));
    if (!source) assert.ok(rows.some(row => row.status === "SKIP"));
  }
});

test("a fresh heartbeat during earlier slow reads is not from the future", async () => {
  const { failed } = await exercise((_h, c, options) => {
    options.latency = 6_000;
    c.liveActivityTicker.last.at = new Date(now + 20_000).toISOString();
  });
  assert.deepEqual(failed, []);
});
