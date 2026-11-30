import { useApp, useCatalog, useRide } from "../app/context.tsx";
import { planMatchesCatalog, type RememberedJourney } from "../core/rideStore.ts";
import { IconBus, IconChevron, IconSearch, IconStar } from "../ui/Icons.tsx";
import { RouteBadge } from "../ui/parts.tsx";

/**
 * Home is a stop sign, not a landing page: the question and the search box
 * first, then the ride that is open, then the rider's own journeys as a
 * ruled list. First visits get three plain lines of how it works.
 */
export function Home() {
  const { t, navigate, journeys, toggleSaved, catalog: catalogStore } = useApp();
  const catalog = useCatalog();
  const ride = useRide();
  const hasJourneys = journeys.saved.length + journeys.recent.length > 0;
  const valid = (entry: RememberedJourney) => catalog.status !== "ready" || planMatchesCatalog(entry.plan, catalogStore.stopsOf);

  return (
    <>
      <h1 className="page-title">{t("home.question")}</h1>
      <a
        className="search-launch"
        href="/app/search"
        onClick={(event) => {
          event.preventDefault();
          navigate({ name: "search", query: "", mode: "place" });
        }}
      >
        <IconSearch />
        <span>{t("web.home.search.placeholder")}</span>
      </a>
      <div className="home-links">
        <a
          className="text-button"
          href="/app/search?by=number"
          onClick={(event) => {
            event.preventDefault();
            navigate({ name: "search", query: "", mode: "number" });
          }}
        >
          <IconBus size={18} />
          {t("web.home.byNumber")}
        </a>
      </div>

      {ride.ride && (
        <section aria-labelledby="active-ride-title">
          <h2 className="section-title" id="active-ride-title">{t("web.home.activeRide")}</h2>
          <a
            className="row"
            href="/app/ride"
            onClick={(event) => {
              event.preventDefault();
              navigate({ name: "ride" });
            }}
          >
            <RouteBadge number={ride.ride.plan.routeNo} />
            <span className="row-main">
              <span className="row-title">{ride.ride.plan.destination.name}</span>
              <span className="row-sub">
                {ride.view?.selectedVehicleId ? t("web.nav.ride") : t("check.title")} · {t("web.options.direction", ride.ride.plan.terminus)}
              </span>
            </span>
            <span className="row-trail"><IconChevron size={18} /></span>
          </a>
        </section>
      )}

      {journeys.saved.length > 0 && <JourneyList title={t("web.home.saved")} entries={journeys.saved} valid={valid} onToggle={(entry) => toggleSaved(entry.plan, !entry.saved)} />}
      {journeys.recent.length > 0 && <JourneyList title={t("web.home.recent")} entries={journeys.recent} valid={valid} onToggle={(entry) => toggleSaved(entry.plan, !entry.saved)} />}

      {!hasJourneys && !ride.ride && (
        <section aria-labelledby="intro-title">
          <h2 className="section-title" id="intro-title">{t("web.home.intro.title")}</h2>
          <ol className="steps">
            <li>{t("web.home.intro.step1")}</li>
            <li>{t("web.home.intro.step2")}</li>
            <li>{t("web.home.intro.step3")}</li>
          </ol>
        </section>
      )}

      <p className="fine" style={{ marginTop: 24 }}>{t("web.home.foreground")}</p>
    </>
  );
}

function JourneyList({ title, entries, valid, onToggle }: { title: string; entries: RememberedJourney[]; valid: (entry: RememberedJourney) => boolean; onToggle: (entry: RememberedJourney) => void }) {
  const { t, navigate } = useApp();
  return (
    <section>
      <h2 className="section-title">{title}</h2>
      <ul className="list">
        {entries.map((entry) => {
          const ok = valid(entry);
          const key = `${entry.plan.routeId}:${entry.plan.boarding.sequence}:${entry.plan.destination.sequence}`;
          return (
            <li key={key} className="list-row">
              <a
                className="row"
                href={`/app/board/${entry.plan.routeId}/${entry.plan.destination.sequence}?from=${entry.plan.boarding.sequence}`}
                onClick={(event) => {
                  event.preventDefault();
                  navigate({ name: "board", routeId: entry.plan.routeId, destination: entry.plan.destination.sequence, boarding: entry.plan.boarding.sequence });
                }}
              >
                <RouteBadge number={entry.plan.routeNo} />
                <span className="row-main">
                  <span className="row-title">{entry.plan.destination.name}</span>
                  <span className="row-sub">
                    {ok ? `${entry.plan.boarding.name} → ${t("web.options.direction", entry.plan.terminus)}` : t("live.savedChanged.title")}
                  </span>
                </span>
              </a>
              <button
                type="button"
                className="icon-button"
                aria-pressed={entry.saved}
                aria-label={`${entry.plan.routeNo} ${entry.plan.destination.name}: ${t("web.home.saved")}`}
                onClick={() => onToggle(entry)}
              >
                <IconStar size={20} filled={entry.saved} />
              </button>
            </li>
          );
        })}
      </ul>
    </section>
  );
}
