/**
 * GET /v1/catalog and GET /v1/timetables: reviewed files served as-is. The
 * catalog here is SYNTHETIC; the timetable bundle and calendar are the
 * committed real files.
 */

import assert from "node:assert/strict";
import { copyFileSync, mkdtempSync, readFileSync, rmSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { pathToFileURL } from "node:url";
import test from "node:test";

import { readTransitApiConfig } from "../src/apiConfig.ts";
import { createTransitApiHandler, type TransitApiHandler } from "../src/apiRouter.ts";
import { CachedTransitProvider } from "../src/cachedTransitProvider.ts";
import { validateTimetableBundle } from "../src/officialTimetable.ts";
import { validateHolidayCalendar } from "../src/serviceDay.ts";
import { fileStaticTransitData, inMemoryStaticTransitData, type StaticTransitData } from "../src/staticTransitData.ts";
import { buildCatalog } from "../src/transitCatalog.ts";

const read = (path: string): unknown => JSON.parse(readFileSync(new URL(path, import.meta.url), "utf8"));
const timetables = validateTimetableBundle(read("../data/jeju-timetables.json")).bundle;
const holidays = validateHolidayCalendar(read("../data/kr-public-holidays.json"));
const catalog = buildCatalog({
  generatedAt: "2026-10-03T00:00:00.000Z",
  cityCode: "39",
  via: "https://synthetic.invalid",
  discovery: [{ method: "all_routes", query: "", routeIds: 1 }],
  routes: [{ routeId: "SYN1", routeNumber: "999" }],
  stopsByRoute: new Map([["SYN1", [
    { stopId: "SYN-S1", name: "합성정류장1", sequence: 1, latitude: 33.4, longitude: 126.5 },
    { stopId: "SYN-S2", name: "합성정류장2", sequence: 2, latitude: 33.41, longitude: 126.51 },
  ]]]),
});

function handler(staticData?: StaticTransitData, now = new Date("2026-10-07T01:00:00Z")): TransitApiHandler {
  const config = readTransitApiConfig({}, { nodeVersion: "v22.0.0" });
  return createTransitApiHandler({
    config,
    provider: new CachedTransitProvider({ async stops() { return []; }, async vehicles() { return []; } }, { stopTtlMs: 1, vehicleTtlMs: 1 }),
    discovery: { async cities() { return []; }, async routes() { return []; } },
    log: () => {},
    now: () => now,
    ...(staticData ? { staticData } : {}),
  });
}

const get = (h: TransitApiHandler, path: string, headers: Record<string, string> = {}) => h(new Request(`http://transit.invalid${path}`, { headers }));

test("the catalog is served whole, tagged by its version, and a client holding it gets 304", async () => {
  const h = handler(inMemoryStaticTransitData({ catalog, timetables, holidays }));
  const response = await get(h, "/v1/catalog");
  assert.equal(response.status, 200);
  assert.equal(response.headers.get("etag"), `"${catalog.catalogVersion}"`);
  assert.deepEqual(await response.json(), catalog);
  const again = await get(h, "/v1/catalog", { "if-none-match": `"${catalog.catalogVersion}"` });
  assert.equal(again.status, 304);
  assert.equal(await again.text(), "");
});

test("without a deployed catalog the endpoint says so, and nothing else breaks", async () => {
  const h = handler(inMemoryStaticTransitData({ timetables, holidays }));
  const response = await get(h, "/v1/catalog");
  assert.equal(response.status, 503);
  assert.equal((await response.json()).error, "CATALOG_UNAVAILABLE");
  assert.equal((await get(h, "/v1/timetables?routeNo=365")).status, 200);
  assert.equal((await get(handler(), "/v1/timetables")).status, 503, "no data source at all");
});

/** The first Wednesday after the bundle's download date that is not a holiday: an ordinary weekday it may still answer for. */
function weekdayAfterDownload(): string {
  let date = timetables.retrievedOn;
  do date = new Date(Date.parse(`${date}T00:00:00Z`) + 86_400_000).toISOString().slice(0, 10);
  while (new Date(`${date}T00:00:00Z`).getUTCDay() !== 3 || holidays.holidays.some((entry) => entry.date === date));
  return date;
}

test("timetables: the index, one route for today in Korea, and a stated date", async () => {
  // Dates follow the committed bundle's download date: a re-import must not break this test.
  const wednesday = weekdayAfterDownload();
  const h = handler(inMemoryStaticTransitData({ timetables, holidays }), new Date(`${wednesday}T10:00:00+09:00`));
  const index = await (await get(h, "/v1/timetables")).json();
  assert.equal(index.meta.label, "OFFICIAL_DATED");
  assert.equal(index.meta.asOf, timetables.retrievedOn);
  assert.ok(index.items.some((item: { routeNo: string; status: string }) => item.routeNo === "365" && item.status === "available"));

  const today = await get(h, "/v1/timetables?routeNo=365");
  assert.equal(today.status, 200);
  assert.match(today.headers.get("cache-control") ?? "", /s-maxage=600/);
  const body = await today.json();
  assert.equal(body.item.date, wednesday, "10:00 KST on a Wednesday");
  assert.deepEqual(body.item.today.map((entry: { dayLabel: string }) => entry.dayLabel), ["평일", "평일"]);
  // The first weekday public holiday after the download, inside the 90-day window.
  const weekdayHoliday = holidays.holidays.find((entry) => entry.date > timetables.retrievedOn && ![0, 6].includes(new Date(`${entry.date}T00:00:00Z`).getUTCDay()));
  assert.ok(weekdayHoliday, "the holiday calendar covers a weekday holiday after the download");
  const holiday = await (await get(h, `/v1/timetables?routeNo=365&date=${weekdayHoliday.date}`)).json();
  assert.deepEqual(holiday.item.today.map((entry: { dayLabel: string }) => entry.dayLabel), ["토,공휴일", "토,공휴일"]);
});

test("timetables refuse malformed input", async () => {
  const h = handler(inMemoryStaticTransitData({ timetables, holidays }));
  for (const path of ["/v1/timetables?routeNo=36%205", "/v1/timetables?routeNo=365&date=2026-02-30", "/v1/timetables?routeNo=365&date=tomorrow"]) {
    assert.equal((await get(h, path)).status, 400, path);
  }
});

test("the committed data files load through the file loader, and health reports their versions", async () => {
  const data = fileStaticTransitData();
  assert.ok(data.timetables().ok);
  assert.ok(data.holidays().ok);
  const health = await (await get(handler(data), "/health")).json();
  assert.equal(health.staticData.timetables.available, true);
  assert.equal(health.staticData.timetables.parser.version, "3");
  assert.equal(health.staticData.holidays.available, true);
  const catalogLoaded = data.catalog();
  assert.equal(health.staticData.catalog.available, catalogLoaded.ok);
});

test("night guard: one route read for this instant, cached no longer than its next status change", async () => {
  // 2026-10-07T01:00Z is 10:00 KST on a Wednesday.
  const h = handler(inMemoryStaticTransitData({ timetables, holidays }));
  const response = await get(h, "/v1/night-guard?routeNo=365");
  assert.equal(response.status, 200);
  const { item } = await response.json();
  assert.equal(item.schemaVersion, "tapso-night-guard-v1");
  assert.equal(item.label, "OFFICIAL_DATED");
  assert.equal(item.localDate, "2026-10-07");
  assert.equal(item.localTime, "10:00");
  assert.ok(item.entries.length > 0);
  assert.ok(item.entries.every((entry: { claimsOperating: boolean }) => entry.claimsOperating === false));
  const maxAge = Number(/s-maxage=(\d+)/.exec(response.headers.get("cache-control") ?? "")?.[1]);
  assert.ok(maxAge >= 0 && maxAge <= 60, `s-maxage ${maxAge}`);
  assert.equal((await get(h, "/v1/night-guard")).status, 400, "routeNo is required");
  assert.equal((await get(h, "/v1/night-guard?routeNo=365&timepoint=%3Cscript%3E")).status, 400);
  assert.equal((await get(handler(), "/v1/night-guard?routeNo=365")).status, 503);
});

test("official 2026–27 snow buses never advertise last season or a non-service day", async () => {
  const data = fileStaticTransitData();
  const index = await (await get(handler(data), "/v1/timetables")).json();
  for (const routeNo of ["1100", "1100-1"] as const) {
    assert.ok(index.items.some((item: { routeNo: string }) => item.routeNo === routeNo));
    const last = routeNo === "1100" ? ["16:20", "17:30"] : ["16:50"];
    for (const [date, runs] of [
      ["2026-12-21", false], // Monday before weekday service.
      ["2026-12-25", true],  // Christmas, a weekday holiday.
      ["2027-01-03", true],  // End of phase 1, inclusive.
      ["2027-01-04", false],
      ["2027-01-07", false], // Gap between the published phases.
      ["2027-01-08", true], // Start of phase 2.
      ["2027-03-01", true], // Public holiday, end of phase 2 inclusive.
      ["2027-03-02", false],
    ] as const) {
      const h = handler(data, new Date(`${date}T11:00:00+09:00`));
      const req = await get(h, `/v1/timetables?routeNo=${routeNo}&date=${date}`);
      const ng = await get(h, `/v1/night-guard?routeNo=${routeNo}`);
      assert.equal(req.status, 200);
      assert.equal(ng.status, 200);
      const { item: timetable, meta } = await req.json();
      const { item: night } = await ng.json();
      assert.deepEqual(timetable.today.map((entry: { last: { time: string } }) => entry.last.time), runs ? last : [], `${routeNo} ${date}`);
      assert.deepEqual(night.entries.map((entry: { last: { clock: string } }) => entry.last.clock), runs ? last : [], `${routeNo} ${date}`);
      assert.equal(timetable.services.length, runs ? last.length : 0, "no off-day full table to mistake for today's schedule");
      assert.match(timetable.source.page, /ijto\.or\.kr/);
      assert.equal(night.provenance.page, timetable.source.page);
      assert.equal(meta.bundleVersion, timetable.source.bundleVersion);
      assert.equal(meta.asOf, "2026-12-20");
      assert.ok(night.entries.every((entry: { claimsOperating: boolean }) => entry.claimsOperating === false));
      if (runs && date === "2027-01-08") {
        assert.ok(timetable.services.every((s: { dayType: string }) => s.dayType === (routeNo === "1100" ? "weekday" : "daily")));
      }
    }
  }
  const control = await (await get(handler(data, new Date("2026-12-21T11:00:00+09:00")), "/v1/timetables?routeNo=365")).json();
  assert.equal(control.item.source.bundleVersion, timetables.bundleVersion);
  assert.ok(control.item.today.length > 0, "the normal weekday timetable still answers");
});

test("a missing snow-bus supplement cannot revive the expired BIS departures", async () => {
  const directory = mkdtempSync(join(tmpdir(), "tapso-missing-snow-bus-"));
  try {
    for (const filename of ["jeju-timetables.json", "kr-public-holidays.json"]) {
      copyFileSync(new URL(`../data/${filename}`, import.meta.url), join(directory, filename));
    }
    const data = fileStaticTransitData(pathToFileURL(directory + "/"));
    const h = handler(data, new Date("2026-12-21T11:00:00+09:00"));
    for (const routeNo of ["1100", "1100-1"]) {
      const timetable = await (await get(h, `/v1/timetables?routeNo=${routeNo}`)).json();
      const night = await (await get(h, `/v1/night-guard?routeNo=${routeNo}`)).json();
      assert.deepEqual(timetable.item.services, []);
      assert.deepEqual(night.item.entries, []);
    }
    const control = await (await get(h, "/v1/timetables?routeNo=365")).json();
    assert.ok(control.item.today.length > 0);
  } finally {
    rmSync(directory, { recursive: true, force: true });
  }
});
