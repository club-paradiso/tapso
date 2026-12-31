import { useEffect, useState } from "react";
import { homeLastBus, type HomePath } from "../core/home.ts";
import { useApp } from "../app/context.tsx";
import { TransitFailure } from "../core/api.ts";
import {
  displayClock,
  nightGuardIsCurrent,
  nightGuardLines,
  nightGuardRefreshAt,
  tableClock,
  timetableSummary,
  type Destination,
  type NightGuardLine,
  type NightGuardWire,
  type RouteTimetableWire,
} from "../core/schedule.ts";
import { IconChevron, IconClock, IconMoonStars } from "./Icons.tsx";
import { Banner, FailureBanner } from "./parts.tsx";

type Load<T> = { status: "loading" } | { status: "ready"; value: T; at: number } | { status: "failed"; failure: TransitFailure };

function suffix(trip: Destination, time: string, t: ReturnType<typeof useApp>["t"]) {
  const end = trip.to ? " " + t("route.timetable.to", trip.to) : "";
  return trip.through && trip.through.time !== time
    ? end + " · " + t("route.timetable.through", trip.through.to, clockText(trip.through.time, t), trip.through.from) : end;
}

function clockText(table: string, t: ReturnType<typeof useApp>["t"]): string {
  const clock = tableClock(table);
  return clock.nextDay ? t("route.timetable.nextDay", clock.text) : clock.text;
}

/**
 * Today's first and last departures from the official timetable, with its date
 * and every limit: departures are from where the table measures them (usually
 * the first stop), and nothing here is live.
 */
export function TimetableCard({ routeNo }: { routeNo: string }) {
  const { t, api } = useApp();
  const [state, setState] = useState<Load<RouteTimetableWire>>({ status: "loading" });

  useEffect(() => {
    const controller = new AbortController();
    setState({ status: "loading" });
    api.timetable(routeNo, controller.signal)
      .then((response) => setState({ status: "ready", value: response.item as unknown as RouteTimetableWire, at: Date.now() }))
      .catch((error: unknown) => {
        if (!controller.signal.aborted) setState({ status: "failed", failure: error instanceof TransitFailure ? error : new TransitFailure("server") });
      });
    return () => controller.abort();
  }, [api, routeNo]);

  return (
    <section className="panel" aria-labelledby={`tt-${routeNo}`}>
      <h2 id={`tt-${routeNo}`}><IconClock size={16} />{t("route.timetable.sheet.title", routeNo)}</h2>
      {state.status === "loading" && <p className="fine" role="status">{t("route.timetable.loading")}</p>}
      {state.status === "failed" && <p className="fine" role="status">{t("route.timetable.failed")}</p>}
      {state.status === "ready" && <TimetableBody view={state.value} />}
    </section>
  );
}

function TimetableBody({ view }: { view: RouteTimetableWire }) {
  const { t } = useApp();
  const summary = timetableSummary(view);
  const holiday = typeof view.serviceDay?.publicHoliday === "object" && view.serviceDay.publicHoliday
    ? (view.serviceDay.publicHoliday as { name?: string }).name
    : undefined;
  return (
    <>
      {summary.kind === "withheld" && <p className="fine">{t("route.timetable.withheld")}</p>}
      {summary.kind === "unavailable" && <p className="fine">{t("route.timetable.unavailable")}</p>}
      {summary.kind === "otherDays" && <p className="fine">{t("route.timetable.otherDays")}</p>}
      {summary.withheld.map(d => <p className="fine" key={d}>{d} · {t("route.timetable.withheld")}</p>)}
      {([["today", summary.rows], ["undated", summary.undated]] as const).map(([key, rows]) => rows.length > 0 && (
        <div key={key}>
          <h3>{t(key === "today" ? "route.timetable.today" : "route.timetable.undated")}</h3>
          {key === "today" && holiday && <p className="fine">{t("route.timetable.holiday", holiday)}</p>}
          {rows.map((row, index) => (
            <div className="tt-row" key={`${row.direction}-${index}`}>
              <span>{row.direction}{row.dayLabel ? <span className="muted"> · {row.dayLabel}</span> : null}</span>
              <span className="tt-times">
                {row.first && row.last
                  ? row.first.time === row.last.time && row.dayLabel === "매일 (별도 운행 발표)"
                    ? t("route.timetable.extra", clockText(row.first.time, t), row.first.from) + suffix(row.last, row.last.time, t)
                    : t("route.timetable.firstLast", clockText(row.first.time, t) + " " + t("route.timetable.from", row.first.from) + suffix(row.first, row.first.time, t),
                    clockText(row.last.time, t) + " " + t("route.timetable.from", row.last.from) + suffix(row.last, row.last.time, t))
                  : "—"}
              </span>
            </div>
          ))}
        </div>
      ))}
      {summary.stale && <Banner tone="prepare">{t("route.timetable.stale", view.asOf)}</Banner>}
      <p className="fine" style={{ marginTop: 8 }}>{t("route.timetable.asOf", view.asOf)}</p>
      {view.services.some((service) => service.status === "ok" && service.inEffect) && <FullTimetable view={view} />}
    </>
  );
}

/** Every published departure, per direction and timepoint, conditional trips starred. */
function FullTimetable({ view }: { view: RouteTimetableWire }) {
  const { t } = useApp();
  const services = view.services.filter((service) => service.status === "ok" && service.inEffect);
  return (
    <details className="disclosure">
      <summary>{t("route.timetable.showAll")}<IconChevron size={18} /></summary>
      <p className="fine">{t("route.timetable.sheet.source", view.asOf)}</p>
      {services.map((service, index) => {
        const column = service.timepoints.length > 0 ? 0 : -1;
        return (
          <div key={`${service.direction}-${service.dayType}-${index}`} className="tt-service">
            <strong>{service.direction}</strong>
            <span className="muted"> · {service.dayLabel ?? t("route.timetable.sheet.noDay")}</span>
            {column >= 0 && <div className="fine">{t("route.timetable.sheet.timepoint")}: {service.timepoints[column]}</div>}
            <div className="tt-grid">
              {service.trips
                .filter((trip) => trip.routeNumber === null || trip.routeNumber === view.routeNo)
                .map((trip, tripIndex) => {
                  const time = (column >= 0 ? trip.times[column] : null) ?? (trip as { firstTime?: string | null }).firstTime ?? null;
                  if (!time) return null;
                  const conditional = Array.isArray(trip.conditions) && trip.conditions.length > 0;
                  const label = clockText(time, t);
                  return (
                    <span key={tripIndex} data-conditional={conditional} aria-label={conditional ? t("route.timetable.a11y.conditional", label) : label}>
                      {label}
                    </span>
                  );
                })}
            </div>
            {service.hasConditionalTrips && <p className="fine">{t("route.timetable.sheet.conditional")}</p>}
          </div>
        );
      })}
    </details>
  );
}

/**
 * NightGuard: what the official timetable says about the rest of tonight, read
 * by the server for this instant. Schedule only; it never says a bus is
 * running, and a departure is measured where the table measures it.
 */
function useNight(routeNo: string) {
  const { api } = useApp();
  const [state, setState] = useState<Load<NightGuardWire>>({ status: "loading" });
  const [now, setNow] = useState(() => Date.now());

  useEffect(() => {
    let timer: ReturnType<typeof setTimeout> | undefined;
    const controller = new AbortController();
    const read = () => {
      api.nightGuard(routeNo, controller.signal)
        .then((response) => {
          if (controller.signal.aborted) return;
          const view = response.item as unknown as NightGuardWire;
          const readAt = new Date();
          setNow(readAt.getTime());
          setState({ status: "ready", value: view, at: readAt.getTime() });
          timer = setTimeout(read, Math.max(0, nightGuardRefreshAt(view, readAt) - Date.now()));
        })
        .catch((error: unknown) => {
          if (controller.signal.aborted) return;
          setState({ status: "failed", failure: error instanceof TransitFailure ? error : new TransitFailure("server") });
          timer = setTimeout(read, 60_000);
        });
    };
    read();
    const tick = setInterval(() => setNow(Date.now()), 15_000);
    return () => {
      controller.abort();
      if (timer) clearTimeout(timer);
      clearInterval(tick);
    };
  }, [api, routeNo]);

  const view = state.status === "ready" && state.value.routeNo === routeNo ? state.value : null;
  return { view, state, now };
}

export function HomeCard({ routeNo, version, path }: { routeNo: string; version: string; path: HomePath }) {
  const { t } = useApp();
  const { view, state, now } = useNight(routeNo);
  const reading = view && homeLastBus(routeNo, [path], version, view, new Date(now));
  const date = reading && new Date(reading.date + 9 * 3600_000).toISOString().slice(0,10);
  const clock = reading && tableClock(reading.time).text;
  const time = date && view && date > view.localDate ? t("route.timetable.nextDay", clock!) : clock ?? "";
  return (
    <section className="panel" data-home="card" aria-live="polite">
      <h2>{t("home.lastBus.title")}</h2>
      {reading && view ? <>
        <strong>{reading.kind === "passed" ? t("web.home.passed", time)
          : t(reading.kind === "published" ? "home.lastBus.published" : "home.lastBus.scheduled", routeNo, time)}</strong>
        <p>{reading.from} → {reading.to}</p>
        <p className="fine">{t("home.lastBus.origin", reading.from)}</p>
        <p className="fine">{t("home.lastBus.asOf", view.asOf)}</p>
      </> : <p>{t(state.status === "loading" ? "home.lastBus.loading" : "home.lastBus.unknown")}</p>}
      <p className="fine">{t("web.home.note")}</p>
    </section>
  );
}

export function NightGuardCard({ routeNo }: { routeNo: string }) {
  const { t } = useApp();
  const { view, state, now } = useNight(routeNo);
  const lines = view && nightGuardIsCurrent(view, new Date(now)) ? nightGuardLines(view) : [];

  return (
    <section className="panel" aria-labelledby={`ng-${routeNo}`} aria-live="polite">
      <h2 id={`ng-${routeNo}`}><IconMoonStars size={16} />{t("nightGuard.title")}</h2>
      {state.status === "loading" && <p className="fine" role="status">{t("web.loading")}</p>}
      {state.status === "failed" && <FailureBanner failure={state.failure} t={t} />}
      {view && lines.length === 0 && <p className="fine">{t("nightGuard.uncertain", t("web.route.title", routeNo))}</p>}
      {view && lines.map((line, index) => (
        <p key={`${line.direction}-${index}`} className="tt-row">{nightGuardText(line, view, t)}</p>
      ))}
      {view && <p className="fine" style={{ marginTop: 8 }}>{t("nightGuard.footnote", view.asOf)}</p>}
    </section>
  );
}

function nightGuardText(line: NightGuardLine, view: NightGuardWire, t: ReturnType<typeof useApp>["t"]): string {
  if (line.kind === "uncertain") return t("nightGuard.uncertain", line.direction);
  const clock = displayClock(line.time, view.localDate);
  const text = clock.nextDay ? t("route.timetable.nextDay", clock.text) : clock.text;
  switch (line.kind) {
    case "departuresRemain": return t("nightGuard.remain", line.direction, text, line.time.at) + suffix(line.time, line.time.table, t);
    case "beforeFirst": return t("nightGuard.beforeFirst", line.direction, text, line.time.at) + suffix(line.time, line.time.table, t);
    case "lastDeparted": return t("nightGuard.lastDeparted", line.direction, text, line.time.at) + suffix(line.time, line.time.table, t);
  }
}
