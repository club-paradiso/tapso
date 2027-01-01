import { stopLabel } from "../core/catalog.ts";
import { useDeferredValue, useEffect, useMemo, useRef, useState } from "react";
import { useApp, useCatalog } from "../app/context.tsx";
import { searchRouteNumbers, variantEnds, type DestinationPlace } from "../core/catalog.ts";
import { blurb, guideFor, spotName, touristSearch } from "../core/tourist.ts";
import { IconClose, IconSearch } from "../ui/Icons.tsx";
import { Banner, Chevron, Empty, FailureBanner, Loading, RouteBadge } from "../ui/parts.tsx";

export function Search({ initialQuery, mode }: { initialQuery: string; mode: "place" | "number" }) {
  const { t, navigate, language, catalog: store } = useApp();
  const catalog = useCatalog();
  const [query, setQuery] = useState(initialQuery);
  const deferred = useDeferredValue(query);
  const input = useRef<HTMLInputElement>(null);

  useEffect(() => {
    input.current?.focus();
  }, [mode]);

  // Keep the query in the URL (replace, not push) so reload and back restore it.
  useEffect(() => {
    const timer = setTimeout(() => navigate({ name: "search", query, mode }, { replace: true }), 300);
    return () => clearTimeout(timer);
  }, [query, mode, navigate]);

  const places = useMemo(() => {
    if (!catalog.index || mode !== "place") return { places: [] as DestinationPlace[], tourist: [] as DestinationPlace[] };
    const local = catalog.index.search(deferred);
    const local_ = new Set(local.map((place) => place.name));
    const tourist = touristSearch(catalog.index, deferred).filter((place) => !local_.has(place.name));
    return { places: local, tourist };
  }, [catalog.index, deferred, mode]);

  const numbers = useMemo(() => (catalog.catalog && mode === "number" ? searchRouteNumbers(catalog.catalog, deferred) : []), [catalog.catalog, deferred, mode]);

  const setMode = (next: "place" | "number") => {
    setQuery("");
    navigate({ name: "search", query: "", mode: next }, { replace: true });
  };

  const trimmed = deferred.trim();
  // Origin-only poles must not become selectable drop-offs.
  const airportStarts = catalog.catalog && /^(공항|제주국제공항|airport|jeju international airport|空港|机场|済州国際空港|济州国际机场)$/i.test(trimmed)
    ? catalog.catalog.routes.filter(r => {
        const name = catalog.catalog!.stops[r.stops[0]!]!.name;
        return name.startsWith("제주국제공항") && !name.includes("입구") && !name.includes("하차전용");
      }) : [];
  const resultsId = "search-results";

  return (
    <>
      <div className="segmented" role="tablist" aria-label={t("web.nav.search")}>
        <button type="button" role="tab" aria-selected={mode === "place"} onClick={() => setMode("place")}>{t("web.search.tab.place")}</button>
        <button type="button" role="tab" aria-selected={mode === "number"} onClick={() => setMode("number")}>{t("web.search.tab.number")}</button>
      </div>
      <form className="search" role="search" onSubmit={(event) => event.preventDefault()}>
        <IconSearch className="lead" />
        <label htmlFor="rider-search" className="sr-only">{mode === "place" ? t("web.home.search.placeholder") : t("web.search.number.placeholder")}</label>
        <input
          id="rider-search"
          ref={input}
          type="search"
          enterKeyHint="search"
          autoComplete="off"
          autoCorrect="off"
          spellCheck={false}
          inputMode={mode === "number" ? "numeric" : "search"}
          placeholder={mode === "place" ? t("web.home.search.placeholder") : t("web.search.number.placeholder")}
          value={query}
          onChange={(event) => setQuery(event.target.value)}
          aria-controls={resultsId}
        />
        {query && (
          <button type="button" className="icon-button clear" aria-label={t("web.search.clear")} onClick={() => { setQuery(""); input.current?.focus(); }}>
            <IconClose size={18} />
          </button>
        )}
      </form>

      {catalog.status === "loading" && <Loading label={t("search.catalog.loading")} />}
      {catalog.status === "failed" && catalog.error && (
        <FailureBanner failure={catalog.error} t={t} action={<button type="button" className="button small quiet" onClick={() => void store.load()}>{t("common.retry")}</button>} />
      )}

      {catalog.status === "ready" && catalog.catalog && (
        <div id={resultsId}>
          {trimmed === "" && (
            <p className="fine">
              {mode === "place" ? t("search.catalog.hint", catalog.catalog.stops.length) : t("web.search.number.hint")}
            </p>
          )}

          {mode === "place" && trimmed !== "" && (
            <>
              <p className="sr-only" role="status" aria-live="polite">{t("web.search.results", places.places.length + places.tourist.length)}</p>
              {places.places.length + places.tourist.length === 0 ? (
                <Empty title={t("web.search.place.empty.title")}>{t("web.search.place.empty.body")}</Empty>
              ) : (
                <>
                  <PlaceList places={places.places} onPick={(place) => navigate({ name: "place", place: place.name })} />
                  {airportStarts.length > 0 && (
                    <details className="disclosure">
                      <summary>{t("web.options.from", "제주국제공항")}</summary>
                      {airportStarts.map(r => (
                        <button key={r.routeId} type="button" className="row" onClick={() => navigate({name:"route", routeNo:r.routeNo, routeId:r.routeId})}>
                          <RouteBadge number={r.routeNo} />
                          <span className="row-main">{stopLabel(catalog.catalog!.stops[r.stops[0]!]!.name)} → {stopLabel(variantEnds(catalog.catalog!,r).terminus)}</span>
                        </button>
                      ))}
                    </details>
                  )}
                  {places.tourist.length > 0 && (
                    <section>
                      <h2 className="section-title">{t("web.search.tourist")}</h2>
                      <ul className="list">
                        {places.tourist.map((place) => {
                          const guide = guideFor(place, catalog.index ?? undefined);
                          return (
                            <li key={place.name}>
                              <button type="button" className="row" onClick={() => navigate({ name: "place", place: place.name })}>
                                <span className="row-main">
                                  <span className="row-title">{guide && !place.name.includes("입구") ? spotName(guide, language) : place.name}</span>
                                  <span className="row-sub">{place.name}{guide && !place.name.includes("입구") && blurb(guide, language) ? ` · ${blurb(guide, language)}` : ""}</span>
                                </span>
                                <span className="row-trail"><Chevron /></span>
                              </button>
                            </li>
                          );
                        })}
                      </ul>
                    </section>
                  )}
                </>
              )}
            </>
          )}

          {mode === "number" && trimmed !== "" && (
            numbers.length === 0 ? (
              <Empty title={t("web.search.number.empty")} />
            ) : (
              <ul className="list">
                {numbers.map((match) => {
                  const ends = variantEnds(catalog.catalog!, match.variants[0]!);
                  return (
                    <li key={match.routeNo}>
                      <button type="button" className="row" onClick={() => navigate({ name: "route", routeNo: match.routeNo, routeId: null })}>
                        <RouteBadge number={match.routeNo} />
                        <span className="row-main">
                          <span className="row-title">{stopLabel(ends.origin)} ↔ {stopLabel(ends.terminus)}</span>
                          <span className="row-sub">{t("web.route.variants")} {match.variants.length}</span>
                        </span>
                        <span className="row-trail"><Chevron /></span>
                      </button>
                    </li>
                  );
                })}
              </ul>
            )
          )}

          {catalog.refreshFailed && <Banner tone="degraded">{t("search.catalog.asOfStale", catalog.catalog.generatedAt.slice(0, 10))}</Banner>}
        </div>
      )}
    </>
  );
}

function PlaceList({ places, onPick }: { places: DestinationPlace[]; onPick: (place: DestinationPlace) => void }) {
  const { t, language } = useApp();
  const catalog = useCatalog();
  return (
    <ul className="list">
      {places.map((place) => {
        const guide = guideFor(place, catalog.index ?? undefined);
        return (
          <li key={place.name}>
            <button type="button" className="row" onClick={() => onPick(place)}>
              <span className="row-main">
                <span className="row-title">{place.name}</span>
                <span className="row-sub">
                  {t("search.catalog.routes", place.routeCount)}
                  {guide && language !== "ko" ? ` · ${spotName(guide, language)}` : ""}
                </span>
              </span>
              <span className="row-trail"><Chevron /></span>
            </button>
          </li>
        );
      })}
    </ul>
  );
}
