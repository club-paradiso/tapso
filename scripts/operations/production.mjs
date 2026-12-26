// Read-only production signals. No operator credentials or session endpoints.
import { fileStaticTransitData } from "../../services/api/src/staticTransitData.ts";
import { pathToFileURL } from "node:url";
import { timetableRefreshNotice } from "../../services/api/src/officialTimetable.ts";
import { LIVE_ACTIVITY_TICK_INTERVAL_MS, LIVE_ACTIVITY_TICK_PAUSE_MS, LIVE_ACTIVITY_TICK_TIMEOUT_MS } from "../../services/api/src/liveActivityTicker.ts";

const web = "https://tapso-nu.vercel.app";
const api = "https://tapso-api.vercel.app";

export function checkedData() {
  // Use the same loader as production. The two expired BIS snow-bus entries
  // are removed before the bounded seasonal supplement is attached separately.
  const data = fileStaticTransitData();
  const routes = data.catalog();
  const schedule = data.timetables();
  if (!routes.ok || !schedule.ok) throw new Error("Local transit data is invalid");
  const catalog = routes.value;
  const bundle = schedule.value;
  return {
    catalogVersion: catalog.catalogVersion, routes: catalog.routes.length, stops: catalog.stops.length,
    bundleVersion: bundle.bundleVersion, retrievedOn: bundle.retrievedOn, datasets: bundle.datasets.length,
  };
}

export async function probe({ fetchImpl = fetch, clock = Date.now, expected = checkedData(), collector } = {}) {
  const signals = [];
  const report = (status, label) => signals.push({ status, label });
  const check = (ok, label) => report(ok ? "PASS" : "FAIL", label);
  const read = async (label, url, inspect, headers = {}) => {
    try {
      const res = await fetchImpl(url, { headers, redirect: "error", signal: AbortSignal.timeout(15_000) });
      if (res.status !== 200) {
        report("FAIL", label + " HTTP " + res.status);
        return;
      }
      await inspect(res);
    } catch {
      // Never print a response body, deployment hostname, header, or exception text.
      report("FAIL", label + " unavailable or malformed");
    }
  };
  await read("Rider shell", web + "/app/", async res => {
    const html = await res.text();
    check(html.includes('href="/app/manifest.webmanifest"') && html.includes(api), "Rider shell and API reference");
  });
  await read("Rider manifest", web + "/app/manifest.webmanifest", async res => {
    const manifest = await res.json();
    check(manifest.start_url === "/app/" && manifest.scope === "/app/" && manifest.display === "standalone", "PWA scope and start");
  });

  let push;
  await read("Transit API", api + "/health", async res => {
    const h = await res.json();
    check(res.headers.get("access-control-allow-origin") === web, "Rider CORS");
    check(h.ok === true && h.service === "tapso-transit-api" && h.build?.environment === "production" &&
      h.liveTransitConfigured === true && h.sessionStore === "redis", "Production API and durable session configuration");
    check(h.matching?.mode === "shadow" && h.matching?.automaticMatchingEnabled === false && h.hybridTracking?.enabled === false,
      "Manual vehicle confirmation and hybrid off");
    const { catalog, timetables, holidays } = h.staticData ?? {};
    check(catalog?.available === true && catalog.catalogVersion === expected.catalogVersion &&
      catalog.routes === expected.routes && catalog.stops === expected.stops, "Catalog version, route and stop counts");
    check(timetables?.available === true && timetables.bundleVersion === expected.bundleVersion &&
      timetables.retrievedOn === expected.retrievedOn && timetables.datasets === expected.datasets, "Official timetable version and coverage");
    const today = new Date(clock() + 9 * 3600_000).toISOString().slice(0, 10);
    const notice = timetableRefreshNotice(timetables?.retrievedOn ?? "", today);
    report(({ none: "PASS", warning: "WARN", error: "FAIL" })[notice.level], "Timetable age in KST days " + (notice.ageDays ?? "unknown"));
    check(holidays?.available === true && /^\d{4}-\d{2}-\d{2}$/.test(holidays.validThrough) &&
      holidays.validThrough >= today, "Korean holiday coverage");
    const outcomes = h.providerHealth?.outcomes ?? {};
    for (const name of ["PROVIDER_RATE_LIMITED", "PROVIDER_TIMEOUT", "PROVIDER_UNAVAILABLE", "PROVIDER_RESPONSE_INVALID", "BLOCKED_BY_CREDENTIALS"]) {
      if (outcomes[name] > 0) report("WARN", "One warm API instance observed " + name);
    }
    push = h.liveActivityPush?.enabled;
    report(push === true ? "INFO" : push === false ? "BLOCKED" : "FAIL",
      push === true ? "APNs configured, device delivery unverified" : "Remote Live Activity delivery unavailable");
  }, { Origin: web });

  if (!collector) report("SKIP", "Collector health URL absent");
  else if (!/^https:\/\/[a-z0-9-]+\.up\.railway\.app\/health$/.test(collector)) report("FAIL", "Invalid collector health URL");
  else await read("Collector", collector, async res => {
    const c = await res.json();
    check(c.ok === true && c.service === "tapso-ride-collector" && c.liveTransitConfigured === true, "Collector and transit configuration");
    check(c.fieldValidationStorage === "upstash" && c.betaRestartRecovery === "durable_journal", "Beta recovery journal configuration");
    const tick = c.liveActivityTicker;
    const age = clock() - Date.parse(tick?.last?.at);
    const waiting = push === false && tick?.apnsPush === "disabled" && tick?.last?.outcome === "push_unavailable";
    const active = push === true && tick?.apnsPush === "enabled" && tick?.last?.outcome === "ok";
    // Allow the documented APNs-off pause, one tick and the network deadline.
    const deadline = (waiting ? LIVE_ACTIVITY_TICK_PAUSE_MS : 0) + 2 * LIVE_ACTIVITY_TICK_INTERVAL_MS + LIVE_ACTIVITY_TICK_TIMEOUT_MS;
    check(tick?.state === "enabled" && (waiting || active) && age >= -LIVE_ACTIVITY_TICK_TIMEOUT_MS && age <= deadline,
      "Collector ticker recent and consistent with API push capability");
  });
  return signals;
}

if (process.argv[1] && import.meta.url === pathToFileURL(process.argv[1]).href) {
  const signals = await probe({ collector: process.env.COLLECTOR_HEALTH_URL });
  for (const { status, label } of signals) console.log(status + " " + label);
  if (signals.some(row => row.status === "FAIL")) process.exitCode = 1;
}
