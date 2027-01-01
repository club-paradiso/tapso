import { stopLabel } from "../core/catalog.ts";
import { useMemo } from "react";
import { useApp, useCatalog } from "../app/context.tsx";
import { routeVariants, variantEnds } from "../core/catalog.ts";
import { Banner, Empty, Loading, RouteBadge } from "../ui/parts.tsx";
import { NightGuardCard, TimetableCard } from "../ui/Schedule.tsx";

/**
 * One route number: its variants (never merged), one variant's ordered stops,
 * and the official timetable and NightGuard. The topology is the network; a
 * live bus appears only after a ride starts and the rider confirms it.
 */
export function RouteDetail({ routeNo, routeId }: { routeNo: string; routeId: string | null }) {
  const { t, navigate } = useApp();
  const catalog = useCatalog();
  const variants = useMemo(() => (catalog.catalog ? routeVariants(catalog.catalog, routeNo) : []), [catalog.catalog, routeNo]);
  const selected = variants.find((route) => route.routeId === routeId) ?? variants[0] ?? null;
  const stops = useMemo(() => (selected && catalog.index ? catalog.index.routeStops(selected) : []), [selected, catalog.index]);

  if (catalog.status === "loading") return <Loading label={t("search.catalog.loading")} />;
  if (!selected || !catalog.catalog) return <Empty title={t("web.route.notFound")} />;

  const groups = new Map<string, typeof variants>();
  for (const route of variants) {
    const ends = variantEnds(catalog.catalog, route);
    const key = stopLabel(ends.origin) + " → " + stopLabel(ends.terminus);
    groups.set(key, [...(groups.get(key) ?? []), route]);
  }
  return (
    <>
      <h1 className="plan-head" aria-label={t("web.route.title", routeNo)}>
        <span aria-hidden="true"><RouteBadge number={routeNo} large /></span>
        <span className="kicker" aria-hidden="true">
          {t("web.route.variants")} {variants.length}
        </span>
      </h1>

      <h2 className="section-title">{t("web.route.variants")} <small>{variants.length}</small></h2>
      <div role="radiogroup" aria-label={t("web.route.variants")} className="list">
        {[...groups].map(([key, members]) => {
          const choices = members.map(route => {
          const index = variants.indexOf(route);
          const interior = route.stops.slice(1, -1);
          const via = interior.find(i => members.every(r => r === route || !r.stops.includes(i))) ?? interior[Math.floor(interior.length/2)];
          const ends = variantEnds(catalog.catalog!, route);
          const twins = variants.filter((other) => variantEnds(catalog.catalog!, other).origin === ends.origin && variantEnds(catalog.catalog!, other).terminus === ends.terminus);
          const ordinal = twins.length > 1 ? twins.indexOf(route) + 1 : 0;
          const checked = route.routeId === selected.routeId;
          return (
            <button
              key={route.routeId}
              type="button"
              role="radio"
              aria-checked={checked}
              className="choice"
              onClick={() => navigate({ name: "route", routeNo, routeId: route.routeId }, { replace: true })}
              data-index={index}
            >
              <span className="ring" aria-hidden="true" />
              <span className="row-main">
                <span className="row-title">{t("web.options.direction", stopLabel(ends.terminus))}</span>
                <span className="row-sub">
                  {t("web.options.from", stopLabel(ends.origin))} · {t("web.route.stops", route.stops.length)}
                  {via != null && variants.length >= 6 ? " · " + t("web.options.via", stopLabel(catalog.catalog!.stops[via]!.name)) : ""}
                  {ordinal > 0 ? ` · ${t("web.options.twin", ordinal, twins.length)}` : ""}
                  {route.topology !== "linear" ? ` · ${t("web.route.loop")}` : ""}
                </span>
              </span>
            </button>
          );
          });
          return variants.length < 6 ? choices : (
            <details key={key} className="disclosure" open={members.includes(selected)}>
              <summary>{key} ({members.length})</summary>
              {choices}
            </details>
          );
        })}
      </div>

      <TimetableCard routeNo={routeNo} />
      <NightGuardCard routeNo={routeNo} />

      <h2 className="section-title">{t("web.ride.stops")} <small>{t("web.route.stops", stops.length)}</small></h2>
      <Banner>{t("web.route.liveNote")}</Banner>
      {selected.topology !== "linear" && <Banner tone="prepare">{t("live.stops.loopNote")}</Banner>}
      <ol className="rail" aria-label={t("web.ride.stops")}>
        {stops.map((stop) => (
          <li key={stop.sequence}>
            <span className="rail-node" aria-hidden="true" />
            <span className="rail-name">{stopLabel(stop.name)}</span>
            {stop.position > 0 ? (
              <button
                type="button"
                className="button small quiet"
                aria-label={`${stopLabel(stop.name)}: ${t("live.stops.destination")}`}
                onClick={() => navigate({ name: "board", routeId: selected.routeId, destination: stop.sequence, boarding: null })}
              >
                {t("web.boarding.destination")}
              </button>
            ) : <span />}
          </li>
        ))}
      </ol>
    </>
  );
}
