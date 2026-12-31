/**
 * Official timetables and NightGuard, read the way the native app reads them
 * (`NightGuard.swift`, `OfficialTimetable.swift`). Schedule only: nothing
 * here says a bus is operating, and a departure is read where the table
 * publishes it (usually the trip's first stop), never at the rider's stop.
 */

export interface Run { time: string; from: string; to: string; start: number; end: number }
export interface Destination { to?: string; through?: Run }
export interface ScheduledTime extends Destination {
  catalogVersion?: string;
  spans?: { routeId: string; board: number; alight: number; time: string; from: string; to: string }[];
  reach?: { points: string[]; terminal: number; runs: Run[] };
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
 * Keep unanswerable directions visible, without a time.
 */
export function nightGuardLines(view: NightGuardWire): NightGuardLine[] {
  if (view.label !== "OFFICIAL_DATED") return [];
  const lines: NightGuardLine[] = [];
  for (const entry of view.entries) {
    if (entry.claimsOperating) continue;
    if (entry.evidence !== "OFFICIAL_DATED" || entry.status === "unknown" || entry.status === "uncertain") {
      if (!lines.some(l => l.direction === entry.direction && l.kind === "uncertain"))
        lines.push({ direction: entry.direction, kind: "uncertain" });
      continue;
    }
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

export interface TripEnd extends Destination {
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
export function timetableSummary(view: RouteTimetableWire) {
  const stale = !["fresh", "aging"].includes(view.freshness);
  const available = view.status === "available";
  const rows = available && !stale ? view.today : [];
  const undated = available ? view.services.filter(s =>
    s.status === "ok" && s.inEffect && s.applicability === "unstated" && (s.first || s.last)) : [];
  const withheld = [...new Set(view.services.filter(s => s.status === "source_conflict").map(s => s.direction))];
  const kind = view.status === "source_conflict" ? "withheld" : !available ? "unavailable"
    : rows.length ? "today" : undated.length ? "undated" : "otherDays";
  return { kind, rows, stale, undated, withheld };
}
