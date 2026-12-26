import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import test from "node:test";
import { nightGuardView } from "../src/nightGuard.ts";
import { routeTimetableView, validateTimetableBundle, withDayTypeEvidence, type OfficialTimetableDataset } from "../src/officialTimetable.ts";
import { validateHolidayCalendar } from "../src/serviceDay.ts";

const read = (path: string): unknown => JSON.parse(readFileSync(new URL(path, import.meta.url), "utf8"));
const calendar = validateHolidayCalendar(read("../data/kr-public-holidays.json"));
const main = validateTimetableBundle(read("../data/jeju-timetables.json")).bundle;
// Frozen, genuine 2026-12-21 parsed workbook rows, not synthetic schedules.
const datasets = read("./fixtures/airport-night-reviewed-20261221.json") as OfficialTimetableDataset[];
const bundle = { ...main, retrievedOn: "2026-12-21", retrievedAt: "2026-12-21T07:23:17+09:00", datasets };
const kst = (date: string, time: string) => new Date(`${date}T${time}:00+09:00`);
const cases = [
  ["101", "405187", "22:40", "고성", "24:22"],
  ["102", "405188", "22:40", "고산", "23:55"],
  ["121", "405189", "22:45", "남원읍사무소", "24:04"],
] as const;

for (const [route, id, departure, end, arrival] of cases) {
  test(`reviewed ${id}: weekdays, weekends and holidays, no extra rows`, () => {
    for (const date of ["2026-12-24", "2026-12-25", "2026-12-26", "2026-12-27"]) {
      const view = routeTimetableView(bundle, calendar, route, date);
      assert.equal(view.services.length, 1);
      assert.equal(view.today.length, 1);
      assert.equal(view.services[0]?.scheduleId, id);
      assert.equal(view.services[0]?.dayType, "daily");
      assert.equal(view.services[0]?.dayTypeEvidence?.originalDayType, "unstated");
      assert.equal(view.services[0]?.trips.length, 1);
      assert.equal(view.services[0]?.timepoints.at(-1), end);
      assert.equal(view.services[0]?.trips[0]?.times.at(-1), arrival);
      const night = nightGuardView(bundle, calendar, route, kst(date, "22:00"), { timepoint: "공항" });
      assert.equal(night.entries.length, 1);
      assert.equal(night.entries[0]?.next?.table, departure);
      assert.equal(night.entries[0]?.evidence, "OFFICIAL_DATED");
      assert.equal(night.entries[0]?.dayTypeEvidence?.originalDayType, "unstated");
      assert.equal(night.entries[0]?.claimsOperating, false);
    }
  });

  test(`reviewed ${id}: stale or before effective date is withheld`, () => {
    for (const date of ["2026-11-24", "2027-04-01"]) {
      assert.equal(routeTimetableView(bundle, calendar, route, date).today.length, 0);
      assert.equal(nightGuardView(bundle, calendar, route, kst(date, "22:00"), { timepoint: "공항" }).entries[0]?.next, null);
    }
  });

  test(`reviewed ${id}: changed checksum, reversed route, stated day or conflict falls closed`, () => {
    const dataset = datasets.find(d => d.source.scheduleId === id)!;
    const raw = dataset.services[0]!;
    assert.equal(raw.dayType, "unstated");
    assert.equal(withDayTypeEvidence({ ...dataset, source: { ...dataset.source, sha256: "0".repeat(64) } }, raw), raw);
    const reversed = { ...raw, timepoints: [...raw.timepoints].reverse() };
    assert.equal(withDayTypeEvidence(dataset, reversed), reversed);
    const stated = { ...raw, dayType: "weekday" as const, dayLabel: "평일" };
    assert.equal(withDayTypeEvidence(dataset, stated), stated);
    const conflict = { ...raw, status: "source_conflict" as const };
    assert.equal(withDayTypeEvidence(dataset, conflict), conflict);
    assert.equal(raw.dayType, "unstated", "raw source is not mutated");
  });
}

test("midnight: 101 and 121 terminal arrivals stay on the previous service day", () => {
  for (const [route, end, time] of [["101", "고성", "24:22"], ["121", "남원읍사무소", "24:04"]]) {
    const view = nightGuardView(bundle, calendar, route!, kst("2026-12-27", "00:01"), { timepoint: end });
    const previous = view.entries.find(e => e.serviceDate === "2026-12-26");
    assert.equal(previous?.next?.table, time);
    assert.equal(previous?.next?.date, "2026-12-27");
    assert.equal(previous?.claimsOperating, false);
  }
});

test("unrelated timetable rows remain unchanged, including snow-bus controls", () => {
  const seasonal = validateTimetableBundle(read("../data/jeju-snow-bus-2026-27.json")).bundle;
  for (const dataset of [...main.datasets, ...seasonal.datasets]) {
    if (cases.some(([, id]) => dataset.source.scheduleId === id)) continue;
    for (const service of dataset.services) assert.equal(withDayTypeEvidence(dataset, service), service);
  }
});
