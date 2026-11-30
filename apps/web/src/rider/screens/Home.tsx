import { useApp, useCatalog, useRide } from "../app/context.tsx";
import { planMatchesCatalog, type RememberedJourney } from "../core/rideStore.ts";
import { IconBus, IconChevron, IconSearch, IconStar } from "../ui/Icons.tsx";
import { Banner, RouteBadge, Status } from "../ui/parts.tsx";

export function Home() {
  const { t, navigate, journeys, toggleSaved, catalog: catalogStore } = useApp();
  const catalog = useCatalog();
  const ride = useRide();
  const hasJourneys = journeys.saved.length + journeys.recent.length > 0;

  return (
    <>
      <h1 className="display">{t("home.question")}</h1>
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
      <p style={{ marginTop: 12 }}>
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
      </p>

      {ride.ride && (
        <section aria-labelledby="active-ride-title">
          <h2 className="section-title" id="active-ride-title">{t("web.home.activeRide")}</h2>
          <a
            className="card row"
            href="/app/ride"
            onClick={(event) => {
              event.preventDefault();
              navigate({ name: "ride" });
            }}
            style={{ paddingInline: 16 }}
          >
            <RouteBadge number={ride.ride.plan.routeNo} />
            <span className="row-main">
              <span className="row-title">{ride.ride.plan.destination.name}</span>
              <span className="row-sub">{t("web.options.direction", ride.ride.plan.terminus)}</span>
            </span>
            <span className="row-trail">
              {ride.view?.selectedVehicleId ? <Status tone="live">{t("web.nav.ride")}</Status> : <Status tone="checking">{t("check.title")}</Status>}
              <IconChevron size={18} />
            </span>
          </a>
        </section>
      )}

      {!hasJourneys && !ride.ride && (
        <section className="intro" aria-labelledby="intro-title">
          <h2 className="section-title" id="intro-title">{t("web.home.intro.title")}</h2>
          <p className="muted" style={{ marginTop: 0 }}>{t("web.home.intro.body")}</p>
          <ol className="steps">
            <li><span className="step-n" aria-hidden="true">1</span>{t("web.home.intro.step1")}</li>
            <li><span className="step-n" aria-hidden="true">2</span>{t("web.home.intro.step2")}</li>
            <li><span className="step-n" aria-hidden="true">3</span>{t("web.home.intro.step3")}</li>
          </ol>
        </section>
      )}

      {hasJourneys && (
        <>
          {journeys.saved.length > 0 && (
            <JourneyList
              title={t("web.home.saved")}
              entries={journeys.saved}
              valid={(entry) => catalog.status !== "ready" || planMatchesCatalog(entry.plan, catalogStore.stopsOf)}
              onToggle={(entry) => toggleSaved(entry.plan, !entry.saved)}
            />
          )}
          {journeys.recent.length > 0 && (
            <JourneyList
              title={t("web.home.recent")}
              entries={journeys.recent}
              valid={(entry) => catalog.status !== "ready" || planMatchesCatalog(entry.plan, catalogStore.stopsOf)}
              onToggle={(entry) => toggleSaved(entry.plan, !entry.saved)}
            />
          )}
        </>
      )}

      <div style={{ marginTop: 32 }}>
        <Banner tone="neutral">{t("web.home.foreground")}</Banner>
      </div>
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
            <li key={key} style={{ display: "flex", alignItems: "center", gap: 8 }}>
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
                style={{ margin: 0 }}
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
