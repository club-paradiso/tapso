import { stopLabel } from "../core/catalog.ts";
import { HOME_KEY } from "../core/home.ts";
import { useMemo, useState } from "react";
import { useApp, useCatalog } from "../app/context.tsx";
import type { DestinationRouteOption } from "../core/catalog.ts";
import { blurb, guideFor } from "../core/tourist.ts";
import { Chevron, Empty, Loading, RouteBadge } from "../ui/parts.tsx";

/**
 * Every variant that can drop the rider at the place, grouped by route number
 * and never merged (`DestinationSearchIndex.routeOptions`). Twins and same-stop
 * numbers are labelled so the rider can tell which bus is which.
 */
export function PlaceOptions({ place }: { place: string }) {
  const { t, navigate, language, store, showToast } = useApp();
  const [home, setHome] = useState(() => store.get(HOME_KEY));
  const catalog = useCatalog();
  const found = catalog.index?.placeByName(place) ?? null;
  const groups = useMemo(() => (found && catalog.index ? catalog.index.routeOptions(found) : []), [found, catalog.index]);
  const guide = found ? guideFor(found) : undefined;

  const pick = (option: DestinationRouteOption) => navigate({ name: "board", routeId: option.route.routeId, destination: option.destinationSequence, boarding: null });

  if (catalog.status === "loading") return <Loading label={t("search.catalog.loading")} />;
  if (!found) return <Empty title={t("web.search.place.empty.title")} />;

  return (
    <>
      <h1 className="page-title">{t("web.options.title", found.name)}</h1>
      <button type="button" className="text-button" data-home="save" onClick={() => {
        const remove = home === found.name;
        if (remove) store.remove(HOME_KEY);
        else store.set(HOME_KEY, found.name);
        const saved = store.get(HOME_KEY);
        if (saved !== (remove ? null : found.name)) showToast(t("web.home.failed"));
        setHome(saved);
      }}>
        {home === found.name ? t("home.place.remove") : home ? t("home.place.change") + " · " + found.name : t("home.place.add.title")}
      </button>
      <p className="fine">{t("web.home.local")}</p>
      {guide && blurb(guide, language) && <p className="fine">{blurb(guide, language)}</p>}
      {groups.length === 0 && <Empty title={t("web.options.empty")} />}
      {groups.length > 0 && <p className="fine">{t("web.options.count", groups.length)}</p>}
      <ul className="list ruled">
        {groups.map((group) => {
          const termini = [...new Set(group.options.map((option) => stopLabel(option.terminus)))];
          const summary = termini.map((terminus) => t("web.options.direction", terminus)).join(" · ");
          if (group.options.length === 1) {
            const option = group.options[0]!;
            return (
              <li key={group.routeNo}>
                <button type="button" className="row" onClick={() => pick(option)}>
                  <RouteBadge number={group.routeNo} />
                  <span className="row-main">
                    <span className="row-title">{t("web.options.direction", stopLabel(option.terminus))}</span>
                    <span className="row-sub">{optionDetail(option, t)}</span>
                  </span>
                  <span className="row-trail"><Chevron /></span>
                </button>
              </li>
            );
          }
          return (
            <li key={group.routeNo}>
              <details className="disclosure group">
                <summary className="row">
                  <RouteBadge number={group.routeNo} />
                  <span className="row-main">
                    <span className="row-title">{summary}</span>
                    <span className="row-sub">{t("web.options.variants", group.options.length)}</span>
                  </span>
                  <span className="row-trail"><Chevron /></span>
                </summary>
                <ul className="list nested">
                  {group.options.map((option) => (
                    <li key={option.id}>
                      <button type="button" className="row" onClick={() => pick(option)}>
                        <span className="row-main">
                          <span className="row-title">{t("web.options.direction", stopLabel(option.terminus))}</span>
                          <span className="row-sub">{optionDetail(option, t)}</span>
                        </span>
                        <span className="row-trail"><Chevron /></span>
                      </button>
                    </li>
                  ))}
                </ul>
              </details>
            </li>
          );
        })}
      </ul>
    </>
  );
}

function optionDetail(option: DestinationRouteOption, t: ReturnType<typeof useApp>["t"]): string {
  const parts = [t("web.options.from", stopLabel(option.origin))];
  if (option.via) parts.push(t("web.options.via", stopLabel(option.via)));
  if (option.twin) parts.push(t("web.options.twin", option.twin.ordinal, option.twin.count));
  parts.push(t("web.options.boardingCount", option.boardingCount));
  if (option.otherRouteNumbersWithSameStops.length > 0) parts.push(t("web.options.sameStops", option.otherRouteNumbersWithSameStops.join(", ")));
  if (option.route.topology !== "linear") parts.push(t("web.route.loop"));
  return parts.join(" · ");
}
