/**
 * The services every screen shares, created once per page: the API client,
 * the catalog on this device, the ride controller, the journey library and
 * the rider's settings (language and appearance).
 */
import { createContext, useCallback, useContext, useEffect, useMemo, useState, useSyncExternalStore, type ReactNode } from "react";
import { TransitApiClient } from "../core/api.ts";
import { htmlLang, LANGUAGES, negotiate, translator, type Language, type Translate } from "../core/i18n.ts";
import { RideController, type ControllerState } from "../core/rideController.ts";
import { ACTIVE_RIDE_STORAGE_KEY, forgetJourney, loadJourneys, setJourneySaved, type JourneyLibrary, type JourneyPlan } from "../core/rideStore.ts";
import { browserStore, type KeyValueStore } from "../core/storage.ts";
import { CatalogStore, type CatalogState } from "./catalogStore.ts";
import { href, parse, type Screen } from "./router.ts";

export type Appearance = "system" | "light" | "dark";

interface Settings {
  language: Language;
  appearance: Appearance;
}

const SETTINGS_KEY = "tapso.rider.settings.v1";

function readSettings(store: KeyValueStore): Settings {
  const fallback: Settings = { language: negotiate(typeof navigator === "undefined" ? [] : navigator.languages ?? [navigator.language]), appearance: "system" };
  try {
    const raw = JSON.parse(store.get(SETTINGS_KEY) ?? "null") as Partial<Settings> | null;
    if (!raw) return fallback;
    return {
      language: (LANGUAGES as readonly string[]).includes(raw.language ?? "") ? raw.language! : fallback.language,
      appearance: raw.appearance === "light" || raw.appearance === "dark" ? raw.appearance : "system",
    };
  } catch {
    return fallback;
  }
}

export function applyAppearance(appearance: Appearance): void {
  const root = document.documentElement;
  if (appearance === "system") delete root.dataset.theme;
  else root.dataset.theme = appearance;
}

export interface Services {
  api: TransitApiClient;
  catalog: CatalogStore;
  ride: RideController;
  store: KeyValueStore;
}

export function createServices(): Services {
  const store = browserStore("local");
  const api = new TransitApiClient({ baseUrl: __TAPSO_API_BASE__ });
  return { api, store, catalog: new CatalogStore(api), ride: new RideController({ api, store }) };
}

interface AppContextValue extends Services {
  t: Translate;
  language: Language;
  setLanguage(language: Language): void;
  appearance: Appearance;
  setAppearance(appearance: Appearance): void;
  screen: Screen;
  navigate(screen: Screen, options?: { replace?: boolean }): void;
  back(fallback: Screen): void;
  journeys: JourneyLibrary;
  toggleSaved(plan: JourneyPlan, saved: boolean): void;
  forget(plan: JourneyPlan): void;
  clearJourneys(): void;
  online: boolean;
  toast: string | null;
  showToast(message: string): void;
}

const AppContext = createContext<AppContextValue | null>(null);

export function useApp(): AppContextValue {
  const value = useContext(AppContext);
  if (!value) throw new Error("useApp outside AppProvider");
  return value;
}

export function useCatalog(): CatalogState {
  const { catalog } = useApp();
  return useSyncExternalStore(catalog.subscribe.bind(catalog), () => catalog.snapshot, () => catalog.snapshot);
}

export function useRide(): ControllerState {
  const { ride } = useApp();
  return useSyncExternalStore(ride.subscribe.bind(ride), () => ride.snapshot, () => ride.snapshot);
}

function currentScreen(): Screen {
  return parse(window.location.pathname, window.location.search);
}

export function AppProvider({ services, children }: { services: Services; children: ReactNode }) {
  const [settings, setSettings] = useState(() => readSettings(services.store));
  const [screen, setScreen] = useState<Screen>(currentScreen);
  const [journeys, setJourneys] = useState<JourneyLibrary>(() => loadJourneys(services.store));
  const [online, setOnline] = useState(() => navigator.onLine !== false);
  const [toast, setToast] = useState<string | null>(null);

  const persist = useCallback((next: Settings) => {
    setSettings(next);
    services.store.set(SETTINGS_KEY, JSON.stringify(next));
  }, [services.store]);

  useEffect(() => {
    document.documentElement.lang = htmlLang(settings.language);
  }, [settings.language]);

  useEffect(() => {
    applyAppearance(settings.appearance);
  }, [settings.appearance]);

  useEffect(() => {
    const onPop = () => setScreen(currentScreen());
    const onOnline = () => {
      setOnline(true);
      services.ride.setOnline(true);
      void services.catalog.load();
    };
    const onOffline = () => {
      setOnline(false);
      services.ride.setOnline(false);
    };
    const onVisibility = () => services.ride.setVisible(document.visibilityState === "visible");
    const onStorage = (event: StorageEvent) => {
      if (event.key === ACTIVE_RIDE_STORAGE_KEY || event.key === null) services.ride.syncFromStore();
      setJourneys(loadJourneys(services.store));
    };
    window.addEventListener("popstate", onPop);
    window.addEventListener("online", onOnline);
    window.addEventListener("offline", onOffline);
    window.addEventListener("storage", onStorage);
    document.addEventListener("visibilitychange", onVisibility);
    return () => {
      window.removeEventListener("popstate", onPop);
      window.removeEventListener("online", onOnline);
      window.removeEventListener("offline", onOffline);
      window.removeEventListener("storage", onStorage);
      document.removeEventListener("visibilitychange", onVisibility);
    };
  }, [services]);

  // A new ride or an ended one changes the journey library.
  useEffect(() => services.ride.subscribe(() => setJourneys(loadJourneys(services.store))), [services]);

  useEffect(() => {
    if (!toast) return;
    const timer = setTimeout(() => setToast(null), 2_800);
    return () => clearTimeout(timer);
  }, [toast]);

  const navigate = useCallback((next: Screen, options: { replace?: boolean } = {}) => {
    const url = href(next);
    // `depth` counts in-app steps, so "back" never leaves the app by surprise.
    const depth = typeof window.history.state?.depth === "number" ? window.history.state.depth : 0;
    if (options.replace) window.history.replaceState({ depth }, "", url);
    else window.history.pushState({ depth: depth + 1 }, "", url);
    setScreen(parse(window.location.pathname, window.location.search));
    window.scrollTo({ top: 0 });
  }, []);

  const value = useMemo<AppContextValue>(() => ({
    ...services,
    t: translator(settings.language),
    language: settings.language,
    setLanguage: (language) => persist({ ...settings, language }),
    appearance: settings.appearance,
    setAppearance: (appearance) => persist({ ...settings, appearance }),
    screen,
    navigate,
    back: (fallback) => {
      if (typeof window.history.state?.depth === "number" && window.history.state.depth > 0) window.history.back();
      else navigate(fallback, { replace: true });
    },
    journeys,
    toggleSaved: (plan, saved) => setJourneys(setJourneySaved(services.store, plan, saved, Date.now())),
    forget: (plan) => setJourneys(forgetJourney(services.store, plan)),
    clearJourneys: () => {
      services.store.remove("tapso.rider.journeys.v1");
      setJourneys(loadJourneys(services.store));
    },
    online,
    toast,
    showToast: setToast,
  }), [services, settings, persist, screen, navigate, journeys, online, toast]);

  return <AppContext.Provider value={value}>{children}</AppContext.Provider>;
}
