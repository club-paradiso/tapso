import { nightGuardIsCurrent, type NightGuardWire } from "./schedule.ts";

export const HOME_KEY = "tapso.rider.home.v1";
export type HomePath = { routeId: string; board: number; home: number };
type Departure = { time: string; from: string; to: string; date: number; kind: "scheduled" | "passed" | "published" };

/** Same path proof as HomeReturn.lastBus. Neither a name nor a route number proves service. */
export function homeLastBus(routeNo: string, paths: HomePath[], version: string, view: NightGuardWire, now: Date): Departure | null {
  if (!version || view.routeNo !== routeNo || view.label !== "OFFICIAL_DATED" ||
      !["fresh", "aging"].includes(view.freshness) || !nightGuardIsCurrent(view, now)) return null;
  const today = new Date(now.getTime() + 9 * 3600_000).toISOString().slice(0,10);
  if (view.localDate !== today || !view.validUntil) return null;
  const yesterday = new Date(now.getTime() - 15 * 3600_000).toISOString().slice(0,10);
  const candidates: Departure[] = [];
  for (const entry of view.entries) {
    const last = entry.last;
    if (entry.claimsOperating || last?.catalogVersion !== version || !last.spans ||
        view.entries.some(e => e.serviceDate === entry.serviceDate && e.direction === entry.direction && e.evidence === "CONFLICTED")) continue;
    const midnight = Date.parse(entry.serviceDate + "T00:00:00+09:00");
    if (!Number.isFinite(midnight)) continue;
    const confirmed = entry.evidence === "OFFICIAL_DATED" &&
      ["scheduled_departures_remain", "before_first_departure", "last_scheduled_departed"].includes(entry.status);
    const advisory = entry.status === "unknown" && entry.evidence === "UNKNOWN" && entry.serviceDate === view.localDate &&
      entry.reasons.includes("day_type_unstated") && entry.reasons.every(r => ["measured_from_trip_start", "day_type_unstated"].includes(r));
    if (!confirmed && !advisory) continue;
    for (const span of last.spans) {
      if (!paths.some(p => p.routeId === span.routeId && p.board < p.home && span.board <= p.board && p.home <= span.alight)) continue;
      const { time, from, to } = span;
      if (!/^([0-2]?\d):[0-5]\d$/.test(time)) continue;
      if (entry.serviceDate !== today && (entry.serviceDate !== yesterday || Number(time.split(":")[0]) < 24)) continue;
      const date = midnight + (Number(time.split(":")[0]) * 60 + Number(time.slice(-2))) * 60_000;
      candidates.push({ time, from, to, date, kind: advisory ? "published" : date > now.getTime() ? "scheduled" : "passed" });
    }
  }
  const known = candidates.filter(c => c.kind !== "published");
  const overnight = known.filter(c => c.kind === "scheduled" && Number(c.time.split(":")[0]) >= 24);
  const pool = overnight.length ? overnight : known.length ? known : candidates;
  return pool.sort((a,b) => b.date - a.date)[0] ?? null;
}
