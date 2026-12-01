/**
 * Official timetables and NightGuard, read the way the native app reads them
 * (`NightGuard.swift`, `OfficialTimetable.swift`). Schedule only: nothing
 * here says a bus is operating, and a departure is read where the table
 * publishes it (usually the trip's first stop), never at the rider's stop.
 */

export interface ScheduledTime {
  table: string;
  clock: string;
  date: string;
  at: string;
  minutesFromNow: number;
}

export interface NightGuardEntryWire {
  direction: string;
  serviceDate: string;
  dayType: string;
  dayLabel?: string;
  status: string;
  evidence: string;
  next: ScheduledTime | null;
  last: ScheduledTime | null;
  reasons: string[];
  claimsOperating: boolean;
}

export interface NightGuardWire {
  routeNo: string;
  label: string;
  evaluatedAt: string;
  localDate: string;
  localTime: string;
  asOf: string;
  freshness: string;
  validUntil: string | null;
  entries: NightGuardEntryWire[];
}

export type NightGuardLine =
  | { direction: string; kind: "departuresRemain"; time: ScheduledTime }
  | { direction: string; kind: "beforeFirst"; time: ScheduledTime }
  | { direction: string; kind: "lastDeparted"; time: ScheduledTime }
  | { direction: string; kind: "uncertain" };

/**
 * Lines for the entries the server answered from an official table. A
 * conflicting, stale, undated or not-yet-effective table gives no line, and an
 * entry that claims a bus is operating (never sent) is dropped.
 */
export function nightGuardLines(view: NightGuardWire): NightGuardLine[] {
  if (view.label !== "OFFICIAL_DATED") return [];
  const lines: NightGuardLine[] = [];
  for (const entry of view.entries) {
    if (entry.evidence !== "OFFICIAL_DATED" || entry.claimsOperating) continue;
    switch (entry.status) {
      case "scheduled_departures_remain":
        if (entry.next) lines.push({ direction: entry.direction, kind: "departuresRemain", time: entry.next });
        break;
      case "before_first_departure":
        if (entry.next) lines.push({ direction: entry.direction, kind: "beforeFirst", time: entry.next });
        break;
      case "last_scheduled_departed":
        if (entry.last) lines.push({ direction: entry.direction, kind: "lastDeparted", time: entry.last });
        break;
      case "uncertain":
        lines.push({ direction: entry.direction, kind: "uncertain" });
        break;
      default:
        break;
    }
  }
  return lines;
}

/** The answer holds until `validUntil`; past it (or unparseable), it is not shown. */
export function nightGuardIsCurrent(view: Pick<NightGuardWire, "validUntil">, now: Date): boolean {
  if (view.validUntil === null) return true;
  const until = Date.parse(view.validUntil);
  if (Number.isNaN(until)) return false;
  return now.getTime() < until;
}

export const NIGHT_GUARD_REFRESH_FALLBACK_MS = 60_000;
export const NIGHT_GUARD_REFRESH_FLOOR_MS = 5_000;

/** When to read again: at `validUntil`, never later than a minute, never sooner than five seconds. */
export function nightGuardRefreshAt(view: Pick<NightGuardWire, "validUntil">, readAt: Date): number {
  const floor = readAt.getTime() + NIGHT_GUARD_REFRESH_FLOOR_MS;
  const fallback = readAt.getTime() + NIGHT_GUARD_REFRESH_FALLBACK_MS;
  if (view.validUntil === null) return fallback;
  const until = Date.parse(view.validUntil);
  if (Number.isNaN(until)) return floor;
  return Math.max(floor, Math.min(until, fallback));
}

/** `HH:MM` as published, with 24:00–29:59 shown on the wall clock and marked next day. */
export function tableClock(table: string): { text: string; nextDay: boolean } {
  const match = /^(\d{1,2}):(\d{2})$/.exec(table);
  if (!match) return { text: table, nextDay: false };
  const hours = Number(match[1]);
  if (hours >= 24) return { text: `${String(hours - 24).padStart(2, "0")}:${match[2]}`, nextDay: true };
  return { text: `${String(hours).padStart(2, "0")}:${match[2]}`, nextDay: false };
}

function dayNumber(text: string): number | null {
  const match = /^(\d{4})-(\d{2})-(\d{2})$/.exec(text);
  if (!match) return null;
  return Date.UTC(Number(match[1]), Number(match[2]) - 1, Number(match[3])) / 86_400_000;
}

/**
 * The wall clock to show, read against the evaluation date: after midnight
 * yesterday's "24:10" is today's 00:10, not "next day". Only a time on the
 * following calendar day is marked as next day.
 */
export function displayClock(time: ScheduledTime, localDate: string): { text: string; nextDay: boolean } {
  const from = dayNumber(localDate);
  const to = dayNumber(time.date);
  if (from === null || to === null) return tableClock(time.table);
  return { text: tableClock(time.clock).text, nextDay: to - from >= 1 };
}

/* -------------------------------------------------------------- timetable */

export interface TripEnd {
  time: string;
  from: string;
}

export interface TimetableTrip {
  routeNumber: string;
  times: Array<string | null>;
  conditions?: string[];
  [key: string]: unknown;
}

export interface ServiceViewWire {
  direction: string;
  dayType: string;
  dayLabel?: string;
  applicability: string;
  effectiveFrom?: string;
  inEffect: boolean;
  status: "ok" | "source_conflict";
  timepoints: string[];
  trips: TimetableTrip[];
  first: TripEnd | null;
  last: TripEnd | null;
  laterConditional: Array<TripEnd & { conditions: string[] }>;
  hasConditionalTrips: boolean;
}

export interface RouteTimetableWire {
  routeNo: string;
  status: "available" | "source_conflict" | "no_timetable" | "not_published";
  label: string;
  asOf: string;
  freshness: "fresh" | "aging" | "stale" | "unknown";
  date: string;
  serviceDay: { date: string; holidayName?: string; [key: string]: unknown };
  today: Array<{ direction: string; first: TripEnd | null; last: TripEnd | null; dayLabel?: string; applicability: string }>;
  services: ServiceViewWire[];
}

/** What a timetable card may say about today, in the native card's order of precedence. */
export type TimetableSummary =
  | { kind: "today"; rows: RouteTimetableWire["today"]; stale: boolean }
  | { kind: "withheld" }
  | { kind: "unavailable" }
  | { kind: "otherDays" };

export function timetableSummary(view: RouteTimetableWire): TimetableSummary {
  if (view.status === "source_conflict") return { kind: "withheld" };
  if (view.status !== "available") return { kind: "unavailable" };
  if (view.freshness === "stale" || view.freshness === "unknown") {
    return view.today.length > 0 ? { kind: "today", rows: view.today, stale: true } : { kind: "unavailable" };
  }
  if (view.today.length === 0) return { kind: "otherDays" };
  return { kind: "today", rows: view.today, stale: false };
}
