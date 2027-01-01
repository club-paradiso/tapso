import { stopLabel } from "../core/catalog.ts";
import { useMemo, useState } from "react";
import { useApp, useCatalog, useRide } from "../app/context.tsx";
import { HomeCard } from "../ui/Schedule.tsx";
import { HOME_KEY } from "../core/home.ts";
import { normalized, placeName, variantEnds } from "../core/catalog.ts";
import type { Language } from "../core/i18n.ts";
import type { JourneyPlan } from "../core/rideStore.ts";
import { IconSearch } from "../ui/Icons.tsx";
import { Banner, Empty, FailureBanner, Loading, RouteBadge } from "../ui/parts.tsx";

/**
 * "어디서 타요?": the stops of one variant before the destination, in route
 * order. Only the stop the rider boards at is asked for; the rider confirms
 * the physical bus on the next screen.
 */
export function Board({ routeId, destination, boarding }: { routeId: string; destination: number; boarding: number | null }) {
  const { t, navigate, ride: controller, language, store } = useApp();
  const catalog = useCatalog();
  const ride = useRide();
  const [filter, setFilter] = useState("");
  const [selected, setSelected] = useState<number | null>(boarding);
  const [onBoard, setOnBoard] = useState(false);

  const model = useMemo(() => {
    const index = catalog.index;
    const route = index?.routeById(routeId);
    if (!index || !route) return null;
    const stops = index.routeStops(route);
    const destinationStop = stops.find((stop) => stop.sequence === destination);
    if (!destinationStop || destinationStop.position === 0) return null;
    return { route, stops, destinationStop, ends: variantEnds(index.catalog, route) };
  }, [catalog.index, routeId, destination]);

  if (catalog.status === "loading") return <Loading label={t("search.catalog.loading")} />;
  if (!model) return <Empty title={t("live.stops.catalogMoved.title")}>{t("live.stops.catalogMoved.body")}</Empty>;

  const candidates = model.stops.slice(0, model.destinationStop.position);
  const needle = normalized(filter);
  const visible = needle ? candidates.filter((stop) => normalized(stop.name).includes(needle)) : candidates;
  const chosen = candidates.find((stop) => stop.sequence === selected) ?? null;
  const creating = ride.phase === "creating";

  const start = async () => {
    if (!chosen) return;
    if (ride.ride) {
      navigate({ name: "ride" });
      return;
    }
    const plan: JourneyPlan = {
      routeId: model.route.routeId,
      routeNo: model.route.routeNo,
      cityCode: catalog.catalog!.source.cityCode,
      origin: model.ends.origin,
      terminus: model.ends.terminus,
      boarding: { sequence: chosen.sequence, name: chosen.name, stopId: chosen.stopId },
      destination: { sequence: model.destinationStop.sequence, name: model.destinationStop.name, stopId: model.destinationStop.stopId },
    };
    const opened = await controller.start(plan, { riderState: onBoard ? "on_board" : "waiting_at_stop", language: language as Language });
    if (opened) navigate({ name: "ride" });
  };

  return (
    <>
      <div className="plan-head">
        <RouteBadge number={model.route.routeNo} large />
        <div>
          <p className="kicker">{t("web.options.direction", stopLabel(model.ends.terminus))}</p>
          <strong>{t("live.stops.fixedDestination", stopLabel(model.destinationStop.name))}</strong>
        </div>
      </div>
      <h1 className="page-title" style={{ marginTop: 28 }}>{t("web.boarding.title")}</h1>
      <p className="fine" style={{ marginTop: 4 }}>{t("boarding.explain")}</p>
      {model.route.topology !== "linear" && <Banner tone="prepare">{t("live.stops.loopNote")}</Banner>}

      <div className="search" style={{ marginTop: 16 }}>
        <IconSearch className="lead" />
        <label htmlFor="board-filter" className="sr-only">{t("web.boarding.filter")}</label>
        <input id="board-filter" type="search" autoComplete="off" placeholder={t("web.boarding.filter")} value={filter} onChange={(event) => setFilter(event.target.value)} />
      </div>

      <fieldset className="plain">
        <legend className="sr-only">{t("web.boarding.title")}</legend>
        <ul className="list" role="list">
          {visible.map((stop) => {
            const toGo = model.destinationStop.position - stop.position;
            const id = `board-${stop.sequence}`;
            return (
              <li key={stop.sequence}>
                <label className="choice" htmlFor={id}>
                  <input
                    id={id}
                    type="radio"
                    name="boarding"
                    value={stop.sequence}
                    checked={selected === stop.sequence}
                    onChange={() => setSelected(stop.sequence)}
                  />
                  <span className="row-main">
                    <span className="row-title">{stopLabel(stop.name)}</span>
                    <span className="row-sub">{t("web.boarding.order", stop.position + 1)} · {t("boarding.stopsToDestination", toGo)}</span>
                  </span>
                </label>
                {chosen && chosen.sequence === stop.sequence && store.get(HOME_KEY) === placeName(model.destinationStop.name) && (
                  <HomeCard routeNo={model.route.routeNo} version={catalog.catalog!.catalogVersion}
                    path={{routeId, board:chosen.position, home:model.destinationStop.position}} />
                )}
              </li>
            );
          })}
        </ul>
      </fieldset>
      {visible.length === 0 && <Empty title={t("web.search.place.empty.title")} />}

      <div className="sticky-actions">
        {ride.fatal && !creating && <FailureBanner failure={ride.fatal} t={t} />}
        {ride.ride && <Banner tone="checking">{t("web.home.activeRide")}: {ride.ride.plan.routeNo} → {stopLabel(ride.ride.plan.destination.name)}</Banner>}
        <label className="toggle">
          <span>{t("web.boarding.onBoard")}</span>
          <input type="checkbox" checked={onBoard} onChange={(event) => setOnBoard(event.target.checked)} />
        </label>
        <button type="button" className="button block" disabled={!chosen || creating} aria-busy={creating} onClick={() => void start()}>
          {creating ? (<><span className="spinner" aria-hidden="true" />{ride.creationReplaying ? t("web.start.retrying") : t("web.start.creating")}</>) : ride.ride ? t("web.home.activeRide.open") : t("web.boarding.start")}
        </button>
        {chosen && <p className="fine summary">{stopLabel(chosen.name)} → {stopLabel(model.destinationStop.name)} · {t("boarding.stopsToDestination", model.destinationStop.position - chosen.position)}</p>}
      </div>
    </>
  );
}
