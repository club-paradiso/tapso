import { useEffect, useRef, useState } from "react";

interface WakeLockSentinelLike {
  released: boolean;
  release(): Promise<void>;
  addEventListener(type: "release", listener: () => void): void;
}

/**
 * The Screen Wake Lock API, opt-in. Browsers release the lock whenever the
 * page is hidden; it is asked for again when the page comes back. Where the
 * API does not exist, the toggle says so instead of pretending.
 */
export function useWakeLock(): { supported: boolean; wanted: boolean; active: boolean; setWanted(value: boolean): void } {
  const supported = typeof navigator !== "undefined" && "wakeLock" in navigator;
  const [wanted, setWanted] = useState(false);
  const [active, setActive] = useState(false);
  const sentinel = useRef<WakeLockSentinelLike | null>(null);

  useEffect(() => {
    if (!supported || !wanted) return;
    let cancelled = false;
    const acquire = async () => {
      if (document.visibilityState !== "visible") return;
      try {
        const lock = await (navigator as unknown as { wakeLock: { request(type: "screen"): Promise<WakeLockSentinelLike> } }).wakeLock.request("screen");
        if (cancelled) {
          void lock.release();
          return;
        }
        sentinel.current = lock;
        setActive(true);
        lock.addEventListener("release", () => setActive(false));
      } catch {
        setActive(false);
      }
    };
    const onVisibility = () => {
      if (document.visibilityState === "visible" && (!sentinel.current || sentinel.current.released)) void acquire();
    };
    void acquire();
    document.addEventListener("visibilitychange", onVisibility);
    return () => {
      cancelled = true;
      document.removeEventListener("visibilitychange", onVisibility);
      void sentinel.current?.release().catch(() => {});
      sentinel.current = null;
      setActive(false);
    };
  }, [supported, wanted]);

  return { supported, wanted, active, setWanted };
}
