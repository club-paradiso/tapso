/*
 * TAPSO rider service worker. Scope: /app/ only; the marketing page is never
 * controlled. Generated into dist/app/sw.js by scripts/build-rider-sw.mjs,
 * which replaces the two placeholders below with this build's version and the
 * exact files of the rider entry.
 *
 * What it caches, and what it never touches:
 * - the app shell (this build's HTML, scripts, styles, icons): cache-first,
 *   so the app opens offline;
 * - the Pretendard font from jsDelivr: cache-first after the first load;
 * - navigations under /app/: network first, the cached shell when offline;
 * - nothing from the transit API. Live positions, sessions and their bearer
 *   pass straight through: a cached live answer would be an old answer shown
 *   as new, and a cached session would put a credential on disk. The catalog
 *   is kept by the app itself (Cache "tapso-rider-data-v1"), which this worker
 *   leaves alone.
 *
 * A new version waits until the rider reloads from the app's banner
 * (SKIP_WAITING); it never takes over an open ride by itself.
 */
const VERSION = "__RIDER_VERSION__";
const PRECACHE = __RIDER_PRECACHE__;
const SHELL_CACHE = `tapso-rider-shell-${VERSION}`;
const FONT_CACHE = "tapso-rider-font-v1";
const SHELL_PREFIX = "tapso-rider-shell-";
const FONT_HOST = "cdn.jsdelivr.net";

self.addEventListener("install", (event) => {
  event.waitUntil(caches.open(SHELL_CACHE).then((cache) => cache.addAll(PRECACHE)));
});

self.addEventListener("activate", (event) => {
  event.waitUntil(
    caches.keys().then((keys) =>
      Promise.all(keys.filter((key) => key.startsWith(SHELL_PREFIX) && key !== SHELL_CACHE).map((key) => caches.delete(key))),
    ).then(() => self.clients.claim()),
  );
});

self.addEventListener("message", (event) => {
  if (event.data && event.data.type === "SKIP_WAITING") self.skipWaiting();
});

/** Which strategy a request gets; `null` means the network, untouched. */
function strategyFor(request) {
  if (request.method !== "GET") return null;
  const url = new URL(request.url);
  if (url.origin === self.location.origin) {
    if (request.mode === "navigate") return url.pathname === "/app" || url.pathname.startsWith("/app/") ? "shell-navigation" : null;
    if (PRECACHE.includes(url.pathname)) return "cache-first";
    return null;
  }
  if (url.hostname === FONT_HOST && url.pathname.startsWith("/npm/pretendard@")) return "font";
  return null;
}

self.addEventListener("fetch", (event) => {
  const strategy = strategyFor(event.request);
  if (strategy === null) return;
  if (strategy === "cache-first") {
    event.respondWith(caches.match(event.request, { cacheName: SHELL_CACHE }).then((hit) => hit || fetch(event.request)));
  } else if (strategy === "font") {
    event.respondWith(
      caches.open(FONT_CACHE).then(async (cache) => {
        const hit = await cache.match(event.request);
        if (hit) return hit;
        const response = await fetch(event.request);
        if (response.ok) await cache.put(event.request, response.clone());
        return response;
      }),
    );
  } else {
    event.respondWith(
      fetch(event.request).catch(async () => {
        const shell = await caches.match("/app/index.html", { cacheName: SHELL_CACHE });
        return shell || Response.error();
      }),
    );
  }
});

// Exposed for the unit test, which loads this file in a sandbox.
self.__riderStrategyFor = strategyFor;
