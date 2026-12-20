/**
 * The reviewed, committed data the API serves as files rather than fetching:
 * the canonical transit catalog, the official timetable bundle, the
 * public-holiday calendar and the live coverage, all under `services/api/data/` (bundled into every
 * Vercel function by `vercel.json` → `includeFiles`).
 *
 * Each is read and validated once per process. A file that is missing or fails
 * validation is reported as unavailable with its reason; it is never served
 * half-checked, and its absence never stops the live endpoints.
 */

import { readFileSync } from "node:fs";

import { validateLiveCoverage, type LiveCoverage } from "./liveCoverage.ts";
import { validateTimetableBundle, type TimetableBundle } from "./officialTimetable.ts";
import { validateHolidayCalendar, type HolidayCalendar } from "./serviceDay.ts";
import { validateCatalog, type TransitCatalog } from "./transitCatalog.ts";

export type Loaded<T> = { ok: true; value: T; bytes: string } | { ok: false; reason: string };

export interface StaticTransitData {
  catalog(): Loaded<TransitCatalog>;
  timetables(): Loaded<TimetableBundle>;
  holidays(): Loaded<HolidayCalendar>;
  /** Route numbers never seen with a bus (`liveCoverage.ts`). */
  liveCoverage(): Loaded<LiveCoverage>;
}

// These BIS entries were explicitly seasonal, not year-round. Never fall
// back to them if the replacement cannot be loaded or validated.
const EXPIRED_SNOW_BUS_SCHEDULES = new Set(["405155", "405156"]);

const DATA = new URL("../data/", import.meta.url);

export function fileStaticTransitData(base: URL = DATA): StaticTransitData {
  const memo = new Map<string, Loaded<unknown>>();
  const load = <T>(name: string, validate: (raw: unknown) => T): Loaded<T> => {
    const cached = memo.get(name);
    if (cached) return cached as Loaded<T>;
    let result: Loaded<T>;
    try {
      const bytes = readFileSync(new URL(name, base), "utf8");
      result = { ok: true, value: validate(JSON.parse(bytes)), bytes };
    } catch (error) {
      const code = (error as NodeJS.ErrnoException).code;
      result = { ok: false, reason: code === "ENOENT" ? `${name} is not deployed` : `${name}: ${(error as Error).message}` };
    }
    memo.set(name, result);
    return result;
  };
  return {
    catalog: () => load("jeju-transit-catalog.json", validateCatalog),
    timetables: () => load("jeju-timetables.json", (raw) => {
      const { bundle } = validateTimetableBundle(raw);
      const datasets = bundle.datasets.filter(dataset => !EXPIRED_SNOW_BUS_SCHEDULES.has(dataset.source.scheduleId ?? ""));
      const seasonal = load("jeju-snow-bus-2026-27.json", (source) => {
        const { bundle: supplement, rejected } = validateTimetableBundle(source);
        if (rejected.length > 0 || supplement.datasets.length === 0 ||
            supplement.datasets.some(dataset => dataset.routeNumbers.some(routeNo => routeNo !== "1100" && routeNo !== "1100-1") ||
              dataset.services.some(service => service.effectiveFrom === undefined || service.effectiveThrough === undefined))) {
          throw new Error("Invalid or unbounded snow-bus schedule");
        }
        return supplement;
      });
      return { ...bundle, datasets, ...(seasonal.ok ? { seasonal: seasonal.value } : {}) };
    }),
    holidays: () => load("kr-public-holidays.json", validateHolidayCalendar),
    liveCoverage: () => load("jeju-live-coverage.json", validateLiveCoverage),
  };
}

/** For tests and local runs: data given directly. */
export function inMemoryStaticTransitData(values: { catalog?: TransitCatalog; timetables?: TimetableBundle; holidays?: HolidayCalendar; liveCoverage?: LiveCoverage }): StaticTransitData {
  const wrap = <T>(value: T | undefined, name: string): Loaded<T> =>
    value === undefined ? { ok: false, reason: `${name} is not deployed` } : { ok: true, value, bytes: JSON.stringify(value) };
  return {
    catalog: () => wrap(values.catalog, "jeju-transit-catalog.json"),
    timetables: () => wrap(values.timetables, "jeju-timetables.json"),
    holidays: () => wrap(values.holidays, "kr-public-holidays.json"),
    liveCoverage: () => wrap(values.liveCoverage, "jeju-live-coverage.json"),
  };
}
