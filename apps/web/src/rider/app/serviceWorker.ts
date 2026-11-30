import { useCallback, useEffect, useState } from "react";

/**
 * Registers the rider service worker (`/app/sw.js`, scope `/app/`) in
 * production builds and reports when a new version is waiting. A waiting
 * version is never forced: the rider chooses when to reload, and the banner
 * holds the reload back while a ride is open.
 */
export function useServiceWorker(): { waiting: boolean; apply(): void } {
  const [registration, setRegistration] = useState<ServiceWorkerRegistration | null>(null);
  const [waiting, setWaiting] = useState(false);

  useEffect(() => {
    if (!import.meta.env.PROD || !("serviceWorker" in navigator)) return;
    let cancelled = false;
    const track = (reg: ServiceWorkerRegistration) => {
      if (reg.waiting && navigator.serviceWorker.controller) setWaiting(true);
      reg.addEventListener("updatefound", () => {
        const installing = reg.installing;
        installing?.addEventListener("statechange", () => {
          // A first install has no controller: nothing to replace, nothing to announce.
          if (installing.state === "installed" && navigator.serviceWorker.controller) setWaiting(true);
        });
      });
    };
    navigator.serviceWorker
      .register("/app/sw.js", { scope: "/app/", updateViaCache: "none" })
      .then((reg) => {
        if (cancelled) return;
        setRegistration(reg);
        track(reg);
      })
      .catch(() => {
        // No worker: the app still works online, without the offline shell.
      });
    const onVisible = () => {
      if (document.visibilityState === "visible") void navigator.serviceWorker.getRegistration("/app/").then((reg) => reg?.update()).catch(() => {});
    };
    document.addEventListener("visibilitychange", onVisible);
    return () => {
      cancelled = true;
      document.removeEventListener("visibilitychange", onVisible);
    };
  }, []);

  const apply = useCallback(() => {
    const next = registration?.waiting;
    if (!next) {
      window.location.reload();
      return;
    }
    navigator.serviceWorker.addEventListener("controllerchange", () => window.location.reload(), { once: true });
    next.postMessage({ type: "SKIP_WAITING" });
  }, [registration]);

  return { waiting, apply };
}
