import { useEffect, useRef, useState } from "react";
import { useApp, useRide } from "./app/context.tsx";
import { href, type Screen } from "./app/router.ts";
import { BrandMark, IconBack, IconBus, IconHome, IconOffline, IconSearch, IconSettings } from "./ui/Icons.tsx";
import { Banner, Empty } from "./ui/parts.tsx";
import { Home } from "./screens/Home.tsx";
import { Search } from "./screens/Search.tsx";
import { PlaceOptions } from "./screens/PlaceOptions.tsx";
import { Board } from "./screens/Board.tsx";
import { RouteDetail } from "./screens/RouteDetail.tsx";
import { Ride } from "./screens/Ride.tsx";
import { Settings } from "./screens/Settings.tsx";
import { useServiceWorker } from "./app/serviceWorker.ts";

function title(screen: Screen, t: ReturnType<typeof useApp>["t"]): string {
  switch (screen.name) {
    case "home": return t("web.nav.home");
    case "search": return t("web.nav.search");
    case "place": return screen.place;
    case "board": return t("web.boarding.title");
    case "route": return t("web.route.title", screen.routeNo);
    case "ride": return t("web.nav.ride");
    case "settings": return t("web.settings.title");
    case "notFound": return t("web.notFound");
  }
}

export function App() {
  const { t, screen, navigate, back, online, toast, catalog: catalogStore } = useApp();
  const ride = useRide();
  const update = useServiceWorker();
  const main = useRef<HTMLElement>(null);
  const [scrolled, setScrolled] = useState(false);
  const isTop = screen.name === "home" || screen.name === "settings" || screen.name === "ride" || screen.name === "search";

  useEffect(() => {
    void catalogStore.load();
  }, [catalogStore]);

  useEffect(() => {
    document.title = `${title(screen, t)} · 탑서`;
  }, [screen, t]);

  // Only a new page takes focus. The search field manages its own focus,
  // and a query replacement or network update must leave the rider in place.
  const path = href(screen).split("?")[0];
  const previousPath = useRef(path);
  useEffect(() => {
    if (previousPath.current === path) return;
    previousPath.current = path;
    if (screen.name !== "search") main.current?.focus({ preventScroll: true });
  }, [path, screen.name]);

  useEffect(() => {
    const onScroll = () => setScrolled(window.scrollY > 4);
    window.addEventListener("scroll", onScroll, { passive: true });
    return () => window.removeEventListener("scroll", onScroll);
  }, []);

  const tabs: Array<{ screen: Screen; label: string; icon: JSXIcon; current: boolean; live?: boolean }> = [
    { screen: { name: "home" }, label: t("web.nav.home"), icon: IconHome, current: screen.name === "home" },
    { screen: { name: "search", query: "", mode: "place" }, label: t("web.nav.search"), icon: IconSearch, current: ["search", "place", "board", "route"].includes(screen.name) },
    ...(ride.ride ? [{ screen: { name: "ride" } as Screen, label: t("web.nav.ride"), icon: IconBus, current: screen.name === "ride", live: true }] : []),
    { screen: { name: "settings" }, label: t("web.nav.settings"), icon: IconSettings, current: screen.name === "settings" },
  ];

  return (
    <div className="shell">
      <a className="skip-link" href="#main">{t("web.skip")}</a>
      <header className="topbar" data-scrolled={scrolled}>
        {isTop ? (
          <a className="brand" href="/app/" onClick={(event) => { event.preventDefault(); navigate({ name: "home" }); }} aria-label="TAPSO">
            <BrandMark />
            <span className="brand-word" aria-hidden="true">TAPSŌ</span>
          </a>
        ) : (
          <>
            <button type="button" className="icon-button" aria-label={t("web.back")} onClick={() => back({ name: "home" })}><IconBack /></button>
            <span className="topbar-title" aria-hidden="true">{title(screen, t)}</span>
          </>
        )}
        <span className="topbar-spacer" />
        <span className="beta">{t("web.beta")}</span>
      </header>

      <nav className="tabbar" aria-label="TAPSO">
        {tabs.map((tab) => (
          <a
            key={tab.label}
            className="tab"
            href={href(tab.screen)}
            aria-current={tab.current ? "page" : undefined}
            onClick={(event) => {
              event.preventDefault();
              navigate(tab.screen);
            }}
          >
            <tab.icon size={24} />
            <span>{tab.label}</span>
            {tab.live && <span className="tab-live-dot" aria-hidden="true" />}
          </a>
        ))}
      </nav>

      <main id="main" className="main" ref={main} tabIndex={-1}>
        {!online && (
          <div role="status">
            <Banner tone="degraded" icon={<IconOffline size={20} />}>{t("web.offline")}</Banner>
          </div>
        )}
        {update.waiting && (
          <div role="status">
            <Banner
              tone="checking"
              title={t("web.update.title")}
              action={ride.ride ? undefined : <button type="button" className="button small quiet" onClick={update.apply}>{t("web.update.action")}</button>}
            >
              {ride.ride ? t("web.update.afterRide") : null}
            </Banner>
          </div>
        )}
        <Route screen={screen} />
      </main>
      {toast && <div className="toast" role="status">{toast}</div>}
    </div>
  );
}

type JSXIcon = (props: { size?: number }) => ReturnType<typeof IconHome>;

function Route({ screen }: { screen: Screen }) {
  const { t } = useApp();
  switch (screen.name) {
    case "home": return <Home />;
    case "search": return <Search key={screen.mode} initialQuery={screen.query} mode={screen.mode} />;
    case "place": return <PlaceOptions place={screen.place} />;
    case "board": return <Board key={`${screen.routeId}:${screen.destination}`} routeId={screen.routeId} destination={screen.destination} boarding={screen.boarding} />;
    case "route": return <RouteDetail routeNo={screen.routeNo} routeId={screen.routeId} />;
    case "ride": return <Ride />;
    case "settings": return <Settings />;
    case "notFound": return <Empty title={t("web.notFound")} />;
  }
}
