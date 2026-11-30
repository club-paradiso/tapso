/**
 * The rider web app's platform contracts: copy in four languages, shared copy
 * identical to the iPhone app's, the service worker's caching boundaries, the
 * Content Security Policy, routing that never carries a credential, and the
 * deployment configuration.
 */
import assert from "node:assert/strict";
import { readdirSync, readFileSync } from "node:fs";
import test from "node:test";
import vm from "node:vm";
import { allKeys, format, hasKey, LANGUAGES, negotiate, translator } from "../src/rider/core/i18n.ts";
import { WEB_COPY } from "../src/rider/core/webCopy.ts";
import { href, parse } from "../src/rider/app/router.ts";
// @ts-expect-error plain ESM build helper without types
import { rendered } from "../scripts/native-copy.mjs";
// @ts-expect-error plain ESM build helper without types
import { riderCsp } from "../scripts/rider-csp.mjs";
// @ts-expect-error plain ESM build helper without types
import { renderServiceWorker, riderPrecache } from "../scripts/build-rider-sw.mjs";

const SRC = new URL("../src/rider/", import.meta.url);

function sources(dir: URL): string[] {
  const out: string[] = [];
  for (const entry of readdirSync(dir, { withFileTypes: true })) {
    const url = new URL(entry.name + (entry.isDirectory() ? "/" : ""), dir);
    if (entry.isDirectory()) out.push(...sources(url));
    else if (/\.(ts|tsx)$/.test(entry.name)) out.push(readFileSync(url, "utf8"));
  }
  return out;
}

test("shared copy is exactly the iPhone app's (no drift)", () => {
  const files = rendered() as Record<string, string>;
  for (const [name, text] of Object.entries(files)) {
    assert.equal(readFileSync(new URL(`../src/rider/generated/${name}`, import.meta.url), "utf8"), text, `${name} drifted: run npm run copy:native`);
  }
});

test("web-only copy has the same keys in every language", () => {
  const ko = Object.keys(WEB_COPY.ko).sort();
  for (const language of LANGUAGES) assert.deepEqual(Object.keys(WEB_COPY[language]).sort(), ko, language);
  for (const language of LANGUAGES) assert.deepEqual(allKeys(language).sort(), allKeys("ko").sort(), `${language} has a gap`);
});

test("every literal copy key the screens use exists", () => {
  const used = new Set<string>();
  for (const text of sources(SRC)) {
    for (const match of text.matchAll(/\bt\(\s*"([a-zA-Z][\w.]+)"/g)) used.add(match[1]!);
  }
  const missing = [...used].filter((key) => !hasKey("ko", key) && !hasKey("ko", `${key}.one`));
  assert.deepEqual(missing, []);
  assert.ok(used.size > 80, `only ${used.size} keys found: the scan is broken`);
});

test("placeholders keep their count across languages", () => {
  const count = (text: string) => (text.match(/%(?:\d+\$)?(?:@|ld|d)/g) ?? []).length;
  for (const key of Object.keys(WEB_COPY.ko)) {
    const expected = count(WEB_COPY.ko[key]!);
    for (const language of LANGUAGES) assert.equal(count(WEB_COPY[language][key]!), expected, `${language} ${key}`);
  }
});

test("formatting follows Swift placeholders, plurals use .one", () => {
  assert.equal(format("%1$@ → %2$@", ["A", "B"]), "A → B");
  assert.equal(format("%ld정거장 · %@", [3, "x"]), "3정거장 · x");
  assert.equal(format("100%%", []), "100%");
  assert.equal(translator("en")("check.position.away", 1), "1 stop away");
  assert.equal(negotiate(["zh-CN"]), "zh-Hans");
  assert.equal(negotiate(["fr-FR", "ja-JP"]), "ja");
  assert.equal(negotiate(["fr-FR"]), "ko");
});

test("web copy makes no promise the web cannot keep", () => {
  const forbidden = [/잠금\s*화면에서\s*(계속|알려)/, /앱을\s*닫아도/, /백그라운드에서도\s*(계속|알려)/, /자동으로\s*(버스를\s*)?(찾아|골라)/, /\d+\s*%/];
  for (const [key, text] of Object.entries(WEB_COPY.ko)) for (const pattern of forbidden) assert.ok(!pattern.test(text), `${key}: ${pattern}`);
  assert.match(WEB_COPY.ko["web.ride.foreground"]!, /켜 둔 동안만/);
});

test("paths never carry a session id or a credential, and round-trip", () => {
  for (const screen of [
    { name: "home" as const },
    { name: "search" as const, query: "제주 시청", mode: "place" as const },
    { name: "search" as const, query: "365", mode: "number" as const },
    { name: "place" as const, place: "색달동[야크마을]" },
    { name: "board" as const, routeId: "JEB405136521", destination: 10, boarding: 7 },
    { name: "route" as const, routeNo: "202-1", routeId: null },
    { name: "ride" as const },
    { name: "settings" as const },
  ]) {
    const url = new URL(href(screen), "https://x.test");
    assert.deepEqual(parse(url.pathname, url.search), screen);
    assert.ok(!/r2_|token|bearer|session/i.test(url.href), url.href);
  }
  assert.equal(parse("/app/board/../../x/1", "").name, "notFound");
  assert.equal(parse("/somewhere", "").name, "notFound");
});

test("the CSP allows only this origin, the API and the font CDN; no inline script", () => {
  const csp = riderCsp("https://tapso-api.vercel.app/");
  assert.match(csp, /script-src 'self'(;|$)/);
  assert.match(csp, /connect-src 'self' https:\/\/tapso-api\.vercel\.app https:\/\/cdn\.jsdelivr\.net/);
  assert.ok(!/unsafe-inline|unsafe-eval|\*/.test(csp), csp);
  const html = readFileSync(new URL("../app/index.html", import.meta.url), "utf8");
  assert.ok(html.includes("<!--rider-csp-->"), "the CSP placeholder is in the page");
  assert.ok(!/<script(?![^>]*\bsrc=)[^>]*>/.test(html), "no inline script in the rider page");
  assert.match(html, /noindex/);
});

test("the service worker caches the shell and the font, never the API", () => {
  const manifest = {
    "app/index.html": { file: "assets/app-x.js", src: "app/index.html", isEntry: true, css: ["assets/app-x.css"], imports: ["_client.js"] },
    "_client.js": { file: "assets/client-y.js" },
    "index.html": { file: "assets/main-z.js", src: "index.html", isEntry: true },
  };
  const precache = riderPrecache(manifest) as string[];
  assert.ok(precache.includes("/assets/app-x.js") && precache.includes("/assets/client-y.js") && precache.includes("/assets/app-x.css"));
  assert.ok(!precache.includes("/assets/main-z.js"), "the marketing bundle is not the rider's to cache");
  const source = renderServiceWorker(readFileSync(new URL("../scripts/rider-sw.template.js", import.meta.url), "utf8"), precache, "<html>");
  const self: Record<string, unknown> = { location: { origin: "https://tapso-nu.vercel.app" }, addEventListener() {} };
  vm.runInNewContext(source, { self, URL, caches: {}, fetch() {}, Response, console });
  const strategy = self.__riderStrategyFor as (request: { method: string; url: string; mode: string }) => string | null;
  const get = (url: string, mode = "cors") => strategy({ method: "GET", url, mode });
  assert.equal(get("https://tapso-nu.vercel.app/app/ride", "navigate"), "shell-navigation");
  assert.equal(get("https://tapso-nu.vercel.app/", "navigate"), null, "the marketing page is not served by this worker");
  assert.equal(get("https://tapso-nu.vercel.app/assets/app-x.js"), "cache-first");
  assert.equal(get("https://tapso-nu.vercel.app/assets/main-z.js"), null);
  assert.equal(get("https://tapso-api.vercel.app/v1/sessions/r2_abc"), null, "sessions pass through");
  assert.equal(get("https://tapso-api.vercel.app/v1/vehicles?routeId=x"), null, "live data passes through");
  assert.equal(get("https://tapso-api.vercel.app/v1/catalog"), null, "the app keeps the catalog itself");
  assert.equal(get("https://cdn.jsdelivr.net/npm/pretendard@1.3.9/dist/x.woff2"), "font");
  assert.equal(strategy({ method: "POST", url: "https://tapso-nu.vercel.app/app/", mode: "navigate" }), null);
  assert.match(source, /SKIP_WAITING/);
  assert.ok(!/skipWaiting\(\)[^;]*;\s*\}\);\s*$/.test(source.split("install")[1]!.split("activate")[0]!), "install never skips waiting by itself");
});

test("deployment: SPA rewrite, security headers, no new function", () => {
  const vercel = JSON.parse(readFileSync(new URL("../vercel.json", import.meta.url), "utf8"));
  assert.deepEqual(vercel.rewrites, [{ source: "/app/:path*", destination: "/app/index.html" }]);
  const appHeaders = Object.fromEntries(vercel.headers.find((rule: { source: string }) => rule.source === "/app/(.*)").headers.map((h: { key: string; value: string }) => [h.key, h.value]));
  assert.equal(appHeaders["x-frame-options"], "DENY");
  assert.match(appHeaders["content-security-policy"], /frame-ancestors 'none'/);
  assert.match(appHeaders["permissions-policy"], /geolocation=\(\)/);
  const assets = vercel.headers.find((rule: { source: string }) => rule.source === "/assets/(.*)");
  assert.equal(assets.headers[0].value, "public, max-age=31536000, immutable", "hashed bundles are cached for good");
  const functions = readdirSync(new URL("../api/", import.meta.url), { recursive: true }).filter((name) => /\.ts$/.test(String(name)) && !String(name).includes("_lib"));
  assert.equal(functions.length, 5, "the web project keeps its five functions");
  const manifest = JSON.parse(readFileSync(new URL("../public/app/manifest.webmanifest", import.meta.url), "utf8"));
  assert.equal(manifest.scope, "/app/");
  assert.equal(manifest.start_url, "/app/");
});

test("the rider app never imports the marketing site, and never logs", () => {
  for (const text of sources(SRC)) {
    assert.ok(!/from\s+"\.\.\/\.\.\/(components|sections|content|story|demo)\//.test(text), "marketing import");
    assert.ok(!/console\.(log|info|debug|warn|error)\(/.test(text), "console call in rider source");
    assert.ok(!/dangerouslySetInnerHTML|innerHTML\s*=/.test(text), "raw HTML injection");
    assert.ok(!/sessionToken[^}]*\b(URL|href|search|pushState|replaceState)\b/.test(text), "token near a URL");
  }
});
