/**
 * Browser tests for the rider web app, against the real API handler with a
 * SYNTHETIC provider (services/api/scripts/synthetic-rider-server.ts) and the
 * built app served like Vercel serves it (e2e/static-server.mjs).
 *
 *   node e2e/run.mjs                 build against the synthetic API, then test
 *   node e2e/run.mjs --no-build      reuse dist/ (must be built with VITE_TAPSO_API_BASE=http://127.0.0.1:8790)
 *   node e2e/run.mjs --shots=DIR     also write the screenshot matrix to DIR
 *
 * Add --webkit to run the same checks in WebKit. Both engines use
 * synthetic vehicles and emulation. Mobile Safari requires device validation.
 * Keep --shots on Chromium. Playwright injects inline CSS when taking a
 * WebKit screenshot, which violates our CSP. Never loosen CSP for tests.
 */
import { spawn, spawnSync } from "node:child_process";
import { createRequire } from "node:module";
import { mkdirSync, readFileSync, writeFileSync } from "node:fs";
import { join } from "node:path";
import { fileURLToPath } from "node:url";
import { startStaticServer } from "./static-server.mjs";

const require = createRequire(import.meta.url);
const { chromium, webkit, devices } = require("playwright");

const web = join(fileURLToPath(new URL(".", import.meta.url)), "..");
const api = join(web, "..", "..", "services", "api");
const API = "http://127.0.0.1:8790";
const APP = "http://127.0.0.1:4173";
const args = new Set(process.argv.slice(2));
const shotsArg = process.argv.find((arg) => arg.startsWith("--shots="));
const SHOTS = shotsArg ? shotsArg.slice("--shots=".length) : null;
if (SHOTS) mkdirSync(SHOTS, { recursive: true });

if (!args.has("--no-build")) {
  const built = spawnSync("npm", ["run", "build"], { cwd: web, env: { ...process.env, VITE_TAPSO_API_BASE: API }, stdio: "inherit" });
  if (built.status !== 0) process.exit(built.status ?? 1);
}

// Refuse stale or production dist before any network access, even with --no-build.
const rider = readFileSync(join(web, "dist/app/index.html"), "utf8");
const connect = rider.match(/connect-src ([^;"]+)/)?.[1]?.split(/\s+/) ?? [];
if (!connect.includes(API) || connect.some((origin) => !["'self'", API, "https://cdn.jsdelivr.net"].includes(origin))) {
  throw new Error("Rebuild the rider against the loopback SYNTHETIC API before running E2E");
}
const engine = args.has("--webkit") ? webkit : chromium;
const synthetic = spawn(process.execPath, ["--experimental-strip-types", "scripts/synthetic-rider-server.ts", "--port=8790", `--origin=${APP}`], { cwd: api, stdio: ["ignore", "pipe", "inherit"] });
await new Promise((resolve, reject) => {
  synthetic.stdout.on("data", (chunk) => { if (String(chunk).includes("SYNTHETIC rider API")) resolve(); });
  synthetic.on("exit", (code) => reject(new Error(`synthetic API exited ${code}`)));
});
const staticServer = await startStaticServer(4173);
const browser = await engine.launch().catch((error) => {
  synthetic.kill();
  staticServer.close();
  throw error;
});

const control = (path, body = {}) => fetch(API + path, { method: "POST", body: JSON.stringify(body) }).then((response) => response.json());
const results = [];
const shots = [];

async function check(name, run) {
  const started = Date.now();
  try {
    await run();
    results.push({ name, ok: true, ms: Date.now() - started });
    console.log(`ok   ${name}`);
  } catch (error) {
    results.push({ name, ok: false, ms: Date.now() - started, error: String(error?.stack ?? error) });
    console.log(`FAIL ${name}\n     ${String(error?.message ?? error).split("\n")[0]}`);
  }
}

function assert(condition, message) {
  if (!condition) throw new Error(message);
}

async function context(options = {}) {
  const ctx = await browser.newContext({ viewport: { width: 390, height: 844 }, locale: "ko-KR", ...options });
  // Fonts come from jsDelivr, which this sandbox cannot reach: fail fast instead of waiting.
  await ctx.route("https://cdn.jsdelivr.net/**", (route) => route.abort());
  return ctx;
}

async function open(ctx, path) {
  const page = await ctx.newPage();
  const problems = [];
  page.on("pageerror", (error) => problems.push(`pageerror: ${error.message}`));
  page.on("console", (message) => {
    const text = message.text();
    if (message.type() === "error" && !/cdn\.jsdelivr|ERR_FAILED|ERR_INTERNET_DISCONNECTED|Failed to load resource/.test(text)) problems.push(text);
    if (/Content Security Policy/.test(text)) problems.push(`csp: ${text}`);
  });
  page.problems = problems;
  await page.goto(APP + path, { waitUntil: "networkidle" });
  return page;
}

async function shot(page, name, meta) {
  if (!SHOTS) return;
  const file = `${name}.png`;
  await page.screenshot({ path: join(SHOTS, file), fullPage: meta.fullPage ?? false });
  shots.push({ file, ...meta });
}

async function noOverflow(page) {
  const overflow = await page.evaluate(() => document.documentElement.scrollWidth - window.innerWidth);
  assert(overflow <= 0, `horizontal overflow ${overflow}px`);
}

/** Opens a ride on a real catalog variant: search → place → variant → boarding → start. */
async function startRide(page, { place = "제주대학교", busBefore = 2, boardingFromEnd = 4 } = {}) {
  if (new URL(page.url()).pathname === "/app/") {
    await page.locator("a.search-launch").click();
    await page.fill("#rider-search", place);
  } else {
    await page.goto(`${APP}/app/search?q=${encodeURIComponent(place)}`, { waitUntil: "networkidle" });
  }
  await page.getByRole("button", { name: new RegExp(`^${place}\\s`) }).first().click();
  const first = page.locator("main .list > li").first();
  if (await first.locator("details").count()) {
    await first.locator("summary").click();
    await first.locator(".nested button.row").first().click();
  } else {
    await first.locator("button.row").click();
  }
  await page.waitForURL("**/app/board/**");
  const [, , , routeId, destination] = new URL(page.url()).pathname.split("/");
  const radios = page.locator('input[name="boarding"]');
  const target = radios.nth(Math.max(0, (await radios.count()) - boardingFromEnd));
  await target.check();
  const boarding = Number(await target.getAttribute("value"));
  await control("/__synthetic/place", { routeId, sequence: boarding, before: busBefore });
  await page.getByRole("button", { name: "이 정류장에서 타기" }).click();
  await page.waitForURL("**/app/ride");
  return { routeId, destination: Number(destination), boarding };
}

async function confirmFirstBus(page) {
  await page.locator('[role=radiogroup] button.vehicle').first().waitFor();
  await page.locator('[role=radiogroup] button.vehicle').first().click();
  await page.getByRole("button", { name: "이 버스 확인하기" }).click();
  await page.locator(".sign").waitFor();
}

async function poll(page, times, { seconds = 6, stops = 0 } = {}) {
  for (let i = 0; i < times; i += 1) {
    await control("/__synthetic/advance", { seconds, stops });
    await page.getByRole("button", { name: "지금 확인" }).click();
    await page.waitForTimeout(250);
  }
}

/* ------------------------------------------------------------- scenarios */

await check("first visit: intro, search, no console errors or CSP violations", async () => {
  const ctx = await context();
  const page = await open(ctx, "/app/");
  assert(await page.getByRole("heading", { name: "어디서 내릴까요?" }).isVisible(), "home question");
  assert(await page.getByText("내릴 곳만 정하세요").isVisible(), "first-visit intro");
  assert(await page.getByText("웹에서는 이 화면을 켜 둔 동안만 안내해요").isVisible(), "foreground limit disclosed");
  await noOverflow(page);
  await shot(page, "home-ko-light-390", { screen: "Home (first visit)", viewport: "390×844", appearance: "light", language: "ko", scenario: "empty library" });
  assert(page.problems.length === 0, page.problems.join("; "));
  await ctx.close();
});

await check("stop search: name, spacing, initials, empty result", async () => {
  const ctx = await context();
  const page = await open(ctx, "/app/search?q=%EC%A0%9C%EC%A3%BC%20%EB%8C%80");
  await page.getByRole("button", { name: /^제주대학교/ }).first().waitFor();
  await shot(page, "search-place-ko-390", { screen: "Search results", viewport: "390×844", appearance: "light", language: "ko", scenario: "query 제주 대" });
  await page.fill("#rider-search", "ㅈㅈㄷ");
  await page.getByRole("button", { name: /^제주대학교/ }).first().waitFor();
  await page.fill("#rider-search", "존재하지않는정류장");
  await page.getByText("이 이름의 버스 정류장이 없어요").waitFor();
  await shot(page, "search-empty-ko-390", { screen: "Search empty", viewport: "390×844", appearance: "light", language: "ko", scenario: "no match" });
  assert(page.problems.length === 0, page.problems.join("; "));
  await ctx.close();
});

await check("tourist search in English resolves to official Korean stop names", async () => {
  const ctx = await context({ locale: "en-US" });
  const page = await open(ctx, "/app/search?q=Seongsan");
  await page.getByText("Seongsan Ilchulbong").first().waitFor();
  await shot(page, "search-tourist-en-390", { screen: "Search (tourist)", viewport: "390×844", appearance: "light", language: "en", scenario: "query Seongsan" });
  await ctx.close();
});

await check("route number search, variants, official timetable and NightGuard", async () => {
  const ctx = await context();
  const page = await open(ctx, "/app/search?by=number&q=365");
  await page.getByRole("button", { name: /^365/ }).first().click();
  await page.waitForURL("**/app/route/365**");
  await page.getByRole("radio").first().waitFor();
  const collapsed = page.locator('[role="radiogroup"] details:not([open]) > summary');
  while (await collapsed.count()) await collapsed.first().click();
  assert((await page.getByRole("radio").count()) === 6, "365 keeps all six variants after expanding directions");
  assert(!/\[[동서남북]\]/u.test(await page.locator("main").innerText()), "compass codes in the route");
  await page.getByText("공식 시간표(", { exact: false }).waitFor();
  await page.getByText("실시간 정보가 아니에요", { exact: false }).waitFor();
  await shot(page, "route-365-ko-390", { screen: "Route detail + timetable + NightGuard", viewport: "390×844", appearance: "light", language: "ko", scenario: "route 365, real official timetable bundle", fullPage: true });
  if (await page.locator("#rider-search").count()) await page.fill("#rider-search", "");
  await page.goto(`${APP}/app/search?by=number&q=9999`, { waitUntil: "networkidle" });
  await page.getByText("그 번호로 시작하는 제주 버스 노선이 없어요").waitFor();
  assert(page.problems.length === 0, page.problems.join("; "));
  await ctx.close();
});

await check("place options are grouped by number and collapsed", async () => {
  const ctx = await context();
  const page = await open(ctx, `/app/to/${encodeURIComponent("제주대학교")}`);
  const height = await page.evaluate(() => document.documentElement.scrollHeight);
  assert(height < 6000, `options page is ${height}px tall`);
  await shot(page, "place-options-ko-390", { screen: "Route options for a place", viewport: "390×844", appearance: "light", language: "ko", scenario: "제주대학교" });
  await ctx.close();
});

let created = 0;
await check("full ride: duplicate start, confirm, waiting, riding, prepare, next, arrived, end", async () => {
  await control("/__synthetic/reset");
  const ctx = await context();
  const page = await open(ctx, "/app/");
  // Follow the in-app search link. Two back-to-back document loads
  // would abort the first catalog fetch and worker registration on WebKit.
  await startRide(page);
  const before = (await control("/__synthetic/advance", { seconds: 0, stops: 0 })).stats;
  created = before.created;
  assert(before.created === 1, `created ${before.created} sessions`);
  await shot(page, "ride-check-ko-390", { screen: "Vehicle confirmation", viewport: "390×844", appearance: "light", language: "ko", scenario: "SYNTHETIC buses", fullPage: true });
  await confirmFirstBus(page);
  await poll(page, 3);
  await page.locator("#ride-headline", { hasText: "버스가 오고 있어요" }).waitFor();
  await shot(page, "ride-waiting-ko-390", { screen: "Ride: bus coming", viewport: "390×844", appearance: "light", language: "ko", scenario: "SYNTHETIC, 2 stops before boarding" });
  const seen = new Set();
  for (let i = 0; i < 6; i += 1) {
    await poll(page, 1, { seconds: 15, stops: 1 });
    const eyebrow = await page.locator(".sign .sign-moment").first().innerText();
    seen.add(eyebrow.trim());
    if (eyebrow.includes("내릴 준비")) await shot(page, "ride-prepare-ko-390", { screen: "Ride: prepare", viewport: "390×844", appearance: "light", language: "ko", scenario: "SYNTHETIC, 2 stops left" });
    if (eyebrow.includes("다음 정류장")) await shot(page, "ride-next-ko-390", { screen: "Ride: next stop", viewport: "390×844", appearance: "light", language: "ko", scenario: "SYNTHETIC, 1 stop left" });
    if (eyebrow.includes("도착")) {
      await shot(page, "ride-arrived-ko-390", { screen: "Ride: arrived", viewport: "390×844", appearance: "light", language: "ko", scenario: "SYNTHETIC, at destination" });
      break;
    }
  }
  for (const expected of ["타고 가는 중", "내릴 준비", "다음 정류장", "도착"]) assert([...seen].some((value) => value.includes(expected)), `never showed ${expected}: ${[...seen].join(", ")}`);
  await page.getByRole("button", { name: "내렸어요" }).click();
  await page.getByText("잘 내리셨어요").waitFor();
  await page.getByText("오늘 밤 시간표").waitFor();
  await shot(page, "ride-end-ko-390", { screen: "Ride ended + NightGuard", viewport: "390×844", appearance: "light", language: "ko", scenario: "after the synthetic ride", fullPage: true });
  assert(!(await page.evaluate(() => localStorage.getItem("tapso.rider.activeRide.v1"))), "bearer deleted after end");
  assert(page.problems.length === 0, page.problems.join("; "));
  await ctx.close();
});

await check("double tap on start opens exactly one ride", async () => {
  await control("/__synthetic/reset");
  const ctx = await context();
  const page = await open(ctx, "/app/");
  await page.goto(`${APP}/app/search?q=${encodeURIComponent("제주대학교")}`, { waitUntil: "networkidle" });
  await page.getByRole("button", { name: /^제주대학교\s/ }).first().click();
  const first = page.locator("main .list > li").first();
  if (await first.locator("details").count()) { await first.locator("summary").click(); await first.locator(".nested button.row").first().click(); }
  else await first.locator("button.row").click();
  const radios = page.locator('input[name="boarding"]');
  await radios.nth(Math.max(0, (await radios.count()) - 3)).check();
  await page.getByRole("button", { name: "이 정류장에서 타기" }).dblclick();
  await page.waitForURL("**/app/ride");
  await page.waitForTimeout(500);
  const { stats } = await control("/__synthetic/advance", { seconds: 0, stops: 0 });
  assert(stats.created === 1, `double tap created ${stats.created}`);
  await page.getByRole("button", { name: "여정 취소" }).click();
  await page.getByRole("dialog").getByRole("button", { name: "여정 취소" }).click();
  await page.getByText("잘 내리셨어요").waitFor();
  await ctx.close();
});

await check("provider outage and recovery: rechecking, never a false alert", async () => {
  await control("/__synthetic/reset");
  const ctx = await context();
  const page = await open(ctx, "/app/");
  await startRide(page, { busBefore: 0, boardingFromEnd: 8 });
  await confirmFirstBus(page);
  await poll(page, 3);
  await control("/__synthetic/mode", { mode: "outage" });
  await poll(page, 2, { seconds: 15, stops: 1 });
  const eyebrow = await page.locator(".sign .sign-moment").first().innerText();
  assert(/위치 늦음|위치 확인 중|버스 찾는 중/.test(eyebrow), `outage showed ${eyebrow}`);
  await shot(page, "ride-outage-ko-390", { screen: "Ride: provider outage", viewport: "390×844", appearance: "light", language: "ko", scenario: "SYNTHETIC provider 502" });
  // Recovery needs changing provider content (the server's cadence rule).
  await control("/__synthetic/mode", { mode: "normal" });
  await poll(page, 3, { seconds: 15, stops: 1 });
  const recovered = page.locator(".sign .sign-moment").first().filter({ hasText: /타고 가는 중|버스 오는 중|내릴 준비|다음 정류장|도착/ });
  await recovered.waitFor({ timeout: 8_000 }).catch(async () => {
    const debug = await page.evaluate(() => {
      const ride = JSON.parse(localStorage.getItem("tapso.rider.activeRide.v1") ?? "null");
      return { state: ride?.lastView?.state, progress: ride?.lastView?.progress, reliability: ride?.lastView?.reliability, integrity: ride?.lastView?.trackingIntegrity, plan: ride?.plan };
    });
    throw new Error(`not recovered: ${await page.locator(".sign .sign-moment").first().innerText()} ${JSON.stringify(debug)}`);
  });
  await page.getByRole("button", { name: "여정 끝내기" }).click();
  await page.getByRole("dialog").getByRole("button", { name: "여정 끝내기" }).click();
  await ctx.close();
});

await check("offline: banner and offline moment; reconnect resumes", async () => {
  await control("/__synthetic/reset");
  const ctx = await context();
  const page = await open(ctx, "/app/");
  await startRide(page, { busBefore: 0, boardingFromEnd: 8 });
  await confirmFirstBus(page);
  await poll(page, 3);
  await ctx.setOffline(true);
  await page.evaluate(() => window.dispatchEvent(new Event("offline")));
  await page.getByText("오프라인이에요").waitFor();
  await page.locator(".sign .sign-moment").first().filter({ hasText: "연결 끊김" }).waitFor();
  await shot(page, "ride-offline-ko-390", { screen: "Ride: offline", viewport: "390×844", appearance: "light", language: "ko", scenario: "browser offline" });
  await ctx.setOffline(false);
  await page.evaluate(() => window.dispatchEvent(new Event("online")));
  await page.locator(".sign .sign-moment").first().filter({ hasNotText: "연결 끊김" }).waitFor();
  await ctx.close();
});

await check("reload restores the ride; a second tab follows; ending in one ends both", async () => {
  await control("/__synthetic/reset");
  const ctx = await context();
  const page = await open(ctx, "/app/");
  await startRide(page);
  await confirmFirstBus(page);
  await page.reload({ waitUntil: "networkidle" });
  await page.locator(".sign").waitFor();
  const second = await ctx.newPage();
  await second.goto(`${APP}/app/ride`, { waitUntil: "networkidle" });
  await second.locator(".sign").waitFor();
  const { stats } = await control("/__synthetic/advance", { seconds: 0, stops: 0 });
  assert(stats.created === 1, "no second ride from reload or tab");
  await page.getByRole("button", { name: "여정 끝내기" }).click();
  await page.getByRole("dialog").getByRole("button", { name: "여정 끝내기" }).click();
  await second.getByText(/지금 따라가는 여정이 없어요|잘 내리셨어요/).waitFor();
  await ctx.close();
});

await check("an invalid stored credential ends the ride and deletes it (401)", async () => {
  await control("/__synthetic/reset");
  const ctx = await context();
  const page = await open(ctx, "/app/");
  await startRide(page);
  // Tamper from a same-origin page where the app is not running, so it cannot write the ride back.
  await page.goto(`${APP}/app/manifest.webmanifest`);
  await page.evaluate(() => {
    const ride = JSON.parse(localStorage.getItem("tapso.rider.activeRide.v1"));
    ride.token = "0".repeat(64);
    localStorage.setItem("tapso.rider.activeRide.v1", JSON.stringify(ride));
  });
  await page.goto(`${APP}/app/ride`, { waitUntil: "networkidle" });
  await page.getByText("이 여정은 더 이상 따라갈 수 없어요").waitFor();
  assert(!(await page.evaluate(() => localStorage.getItem("tapso.rider.activeRide.v1"))), "credential removed");
  const { stats } = await control("/__synthetic/advance", { seconds: 0, stops: 0 });
  assert(stats.unauthorized >= 1, "the server refused the tampered bearer");
  await ctx.close();
});

await check("an expired session ends the ride", async () => {
  await control("/__synthetic/reset");
  const ctx = await context();
  const page = await open(ctx, "/app/");
  await startRide(page);
  await control("/__synthetic/advance", { seconds: 5 * 3600, stops: 0 });
  const refresh = page.getByRole("button", { name: "지금 확인" });
  if (await refresh.isVisible()) await refresh.click().catch(() => {});
  await page.getByText("이 여정은 더 이상 따라갈 수 없어요").waitFor();
  await control("/__synthetic/reset");
  await ctx.close();
});

await check("corrupted local data never breaks the app", async () => {
  const ctx = await context();
  await ctx.addInitScript(() => {
    localStorage.setItem("tapso.rider.journeys.v1", "{oops");
    localStorage.setItem("tapso.rider.activeRide.v1", "[1,2,3]");
    localStorage.setItem("tapso.rider.settings.v1", "nope");
  });
  const page = await open(ctx, "/app/");
  await page.getByRole("heading", { name: "어디서 내릴까요?" }).waitFor();
  assert(page.problems.length === 0, page.problems.join("; "));
  await ctx.close();
});

await check("saved journeys: recent ride appears, can be saved, re-opens boarding", async () => {
  const ctx = await context();
  const page = await open(ctx, "/app/");
  await control("/__synthetic/reset");
  await startRide(page);
  await page.getByRole("button", { name: "여정 취소" }).click();
  await page.getByRole("dialog").getByRole("button", { name: "여정 취소" }).click();
  await page.goto(`${APP}/app/`, { waitUntil: "networkidle" });
  await page.getByRole("heading", { name: "최근 여정" }).waitFor();
  await page.locator("button[aria-pressed]").first().click();
  await page.getByRole("heading", { name: "저장한 여정" }).waitFor();
  await shot(page, "home-saved-ko-390", { screen: "Home with saved ride", viewport: "390×844", appearance: "light", language: "ko", scenario: "one saved journey" });
  await page.locator("main .list a.row").first().click();
  await page.waitForURL("**/app/board/**?from=*");
  assert(await page.locator('input[name="boarding"]:checked').count() === 1, "boarding preselected");
  await ctx.close();
});

for (const [language, locale, heading] of [["en", "en-US", "Where are you getting off?"], ["ja", "ja-JP", "どこで降りますか？"], ["zh-Hans", "zh-CN", "您要在哪里下车？"]]) {
  await check(`language ${language}: shared copy and layout`, async () => {
    const ctx = await context({ locale });
    const page = await open(ctx, "/app/");
    await page.getByRole("heading", { name: heading }).waitFor();
    // The initial HTML is Korean. React updates lang after rendering the translated page.
    await page.waitForFunction((lang) => document.documentElement.lang === lang, language, { timeout: 5_000 });
    assert(await page.evaluate(() => document.documentElement.lang) === language, "html lang");
    await noOverflow(page);
    await shot(page, `home-${language}-light-390`, { screen: "Home", viewport: "390×844", appearance: "light", language, scenario: "first visit" });
    await ctx.close();
  });
}

await check("dark appearance", async () => {
  const ctx = await context({ colorScheme: "dark" });
  const page = await open(ctx, "/app/route/365");
  await page.getByText("공식 시간표(", { exact: false }).waitFor();
  await shot(page, "route-365-ko-dark-390", { screen: "Route detail", viewport: "390×844", appearance: "dark", language: "ko", scenario: "route 365" });
  await control("/__synthetic/reset");
  await startRide(page);
  await confirmFirstBus(page);
  await poll(page, 3);
  await shot(page, "ride-waiting-ko-dark-390", { screen: "Ride: bus coming", viewport: "390×844", appearance: "dark", language: "ko", scenario: "SYNTHETIC" });
  await page.getByRole("button", { name: "여정 끝내기" }).click();
  await page.getByRole("dialog").getByRole("button", { name: "여정 끝내기" }).click();
  await ctx.close();
});

await check("keyboard: updating the search URL keeps the insertion point", async () => {
  const ctx = await context();
  const page = await open(ctx, "/app/search?by=number");
  const input = page.locator("#rider-search");
  await input.fill("10");
  await page.waitForURL((url) => url.searchParams.get("q") === "10");
  await page.evaluate(() => new Promise((done) => requestAnimationFrame(() => requestAnimationFrame(() => done()))));
  assert(await input.evaluate((node) => document.activeElement === node), "focus after query replace");
  await page.keyboard.type("1");
  assert(await input.inputValue() === "101", "next digit reaches input");
  await ctx.close();
});

await check("keyboard: skip link, visible focus, dialog traps and returns focus", async () => {
  const ctx = await context();
  const page = await open(ctx, "/app/");
  await page.keyboard.press("Tab");
  assert(await page.evaluate(() => document.activeElement?.className === "skip-link"), "skip link first");
  await page.keyboard.press("Enter");
  assert(await page.evaluate(() => document.activeElement?.id === "main"), "skip moves to main");
  await control("/__synthetic/reset");
  await startRide(page);
  const cancel = page.getByRole("button", { name: "여정 취소" });
  await cancel.focus();
  await page.keyboard.press("Enter");
  await page.getByRole("dialog").waitFor();
  assert(await page.evaluate(() => !!document.activeElement?.closest("[role=dialog]")), "focus inside dialog");
  const secondary = page.getByRole("dialog").getByRole("button").last();
  await secondary.focus();
  for (const event of ["offline", "online"]) {
    await page.evaluate((name) => window.dispatchEvent(new Event(name)), event);
    await page.getByText("오프라인이에요").waitFor({ state: event === "offline" ? "visible" : "hidden" });
    assert(await secondary.evaluate((node) => document.activeElement === node), `dialog keeps selection on ${event}`);
  }
  for (let i = 0; i < 5; i += 1) await page.keyboard.press("Tab");
  assert(await page.evaluate(() => !!document.activeElement?.closest("[role=dialog]")), "focus trapped");
  await page.keyboard.press("Escape");
  assert(await page.evaluate(() => document.activeElement?.textContent?.includes("여정 취소")), "focus returned");
  await cancel.click();
  await page.getByRole("dialog").getByRole("button", { name: "여정 취소" }).click();
  await ctx.close();
});

await check("axe-core WCAG 2.2 A/AA rules on main screens (automated subset only)", async () => {
  const axe = readFileSync(require.resolve("axe-core/axe.min.js"), "utf8");
  const failures = [];
  for (const [path, colorScheme] of [["/app/", "light"], ["/app/search?q=%EC%A0%9C%EC%A3%BC", "light"], ["/app/route/365", "light"], ["/app/route/365", "dark"], ["/app/settings", "light"]]) {
    const ctx = await context({ bypassCSP: true, colorScheme });
    const page = await open(ctx, path);
    await page.waitForTimeout(400);
    await page.evaluate(axe);
    const report = await page.evaluate(() => window.axe.run(document, { runOnly: { type: "tag", values: ["wcag2a", "wcag2aa", "wcag21a", "wcag21aa", "wcag22aa"] } }));
    for (const violation of report.violations) failures.push(`${path} [${colorScheme}] ${violation.id} (${violation.impact}): ${violation.nodes.length} node(s) e.g. ${violation.nodes[0]?.target?.join(" ")}`);
    await ctx.close();
  }
  assert(failures.length === 0, failures.join("\n"));
});

await check("ride screen passes axe in light and dark", async () => {
  const axe = readFileSync(require.resolve("axe-core/axe.min.js"), "utf8");
  const failures = [];
  for (const colorScheme of ["light", "dark"]) {
    await control("/__synthetic/reset");
    const ctx = await context({ bypassCSP: true, colorScheme });
    const page = await open(ctx, "/app/");
    await startRide(page);
    await page.evaluate(axe);
    let report = await page.evaluate(() => window.axe.run(document, { runOnly: { type: "tag", values: ["wcag2a", "wcag2aa", "wcag21aa", "wcag22aa"] } }));
    for (const violation of report.violations) failures.push(`check [${colorScheme}] ${violation.id}: ${violation.nodes[0]?.target?.join(" ")}`);
    await confirmFirstBus(page);
    await poll(page, 3);
    report = await page.evaluate(() => window.axe.run(document, { runOnly: { type: "tag", values: ["wcag2a", "wcag2aa", "wcag21aa", "wcag22aa"] } }));
    for (const violation of report.violations) failures.push(`ride [${colorScheme}] ${violation.id}: ${violation.nodes[0]?.target?.join(" ")}`);
    await page.getByRole("button", { name: "여정 끝내기" }).click();
    await page.getByRole("dialog").getByRole("button", { name: "여정 끝내기" }).click();
    await ctx.close();
  }
  assert(failures.length === 0, failures.join("\n"));
});

await check("audited departures on a fixed weekday and city/campus coverage", async () => {
  const ctx = await context();
  // Use the real transit handler. Advance its isolated clock to the same
  // service day as the browser on every document, including hard navigations.
  const instant = Date.parse("2027-01-04T18:00:00+09:00");
  await control("/__synthetic/reset");
  await control("/__synthetic/advance", { seconds: (instant - Date.now()) / 1000, stops: 0 });
  await ctx.addInitScript(ms => {
    const SystemDate = Date;
    window.Date = class extends SystemDate {
      constructor(...args) { super(...(args.length ? args : [ms])); }
      static now() { return ms; }
    };
  }, instant);
  try {
    const page = await open(ctx, "/app/");
    for (const [n, times] of [
      ["101", ["06:05","21:38","06:00","21:44","22:40"]],
      ["102", ["05:30","21:25","22:40"]],
      ["121", ["05:05","21:35","06:05","22:45","19:15"]],
      ["320", ["21:40","하귀하나로","20:23"]],
      ["360", ["22:02","제주대병원","21:47"]]
    ]) {
      await page.goto(APP + "/app/route/" + n);
      const card = page.locator('section[aria-labelledby="tt-' + n + '"]');
      await card.locator(".tt-row").first().waitFor();
      const content = await card.innerText();
      assert(times.every(t => content.includes(t)), n + " incomplete coverage: " + content);
      if (n.startsWith("1")) assert(content.includes("요일 구분 없음") && content.includes("심야 추가 운행"), n + " mixed tables");
    }
    for (const [name, sequence, expected] of [["제주대학교",40,"21:47"], ["제주시청(아라방면)",25,"22:02"]]) {
      await page.goto(APP + "/app/to/" + encodeURIComponent(name));
      await page.locator('[data-home="save"]').click();
      await page.getByRole("button", { name: "집 등록 지우기" }).waitFor();
      const response = page.waitForResponse(res => res.url().includes("/v1/night-guard?routeNo=360"));
      await page.goto(APP + "/app/board/JEB405136001/" + sequence + "?from=1");
      const item = (await (await response).json()).item;
      assert(item.localDate === "2027-01-04" && await page.evaluate(() => Date.now()) === instant, "service clock drift");
      const home = page.locator('[data-home="card"]');
      await home.getByText("웹에서는 막차 알림을 보내지 않아요.").waitFor();
      await page.waitForFunction(() => !document.querySelector('[data-home="card"]').textContent.includes("막차 시간표 확인 중"));
      const content = await home.innerText();
      assert(content.includes(expected), name + " departure missing: " + content);
      await home.getByText(new RegExp(expected)).waitFor();
      await shot(page, "home-360-" + sequence, { screen: "Last departure home", viewport: "390×844", appearance: "light", language: "ko", scenario: name, fullPage: true });
    }
    assert(page.problems.length === 0, page.problems.join("; "));
  } finally {
    await control("/__synthetic/reset");
    await ctx.close();
  }
});

await check("home stays local and uses the selected boarding path", async () => {
  const ctx = await context();
  const page = await open(ctx, "/app/to/" + encodeURIComponent("제주대학교"));
  await page.locator('[data-home="save"]').click();
  await page.goto(APP + "/app/");
  await page.getByRole("button", { name: /집으로 가기.*제주대학교/ }).click();
  await page.locator('[data-home="save"]').waitFor();
  await page.goto(APP + "/app/board/JEB405136001/40?from=1");
  const card = page.locator('[data-home="card"]');
  await card.getByText("집으로 가는 막차").waitFor();
  assert(await card.locator("button").count() === 0, "no web alerts");
  await page.goto(APP + "/app/");
  await page.getByRole("button", { name: "집 등록 지우기" }).click();
  await page.reload();
  await page.getByRole("button", { name: "집 등록하기" }).waitFor();
  assert(page.problems.length === 0, page.problems.join("; "));
  await ctx.close();
});

await check("responsive: 320–1440 px without horizontal overflow", async () => {
  for (const width of [320, 375, 390, 430, 768, 1024, 1440]) {
    const ctx = await context({ viewport: { width, height: width < 768 ? 800 : 900 } });
    for (const path of ["/app/", "/app/search?q=%EC%A0%9C%EC%A3%BC", "/app/route/365"]) {
      const page = await open(ctx, path);
      await page.waitForTimeout(200);
      await noOverflow(page);
      if (width === 320 && path === "/app/route/365") {
        await page.evaluate(() => { document.documentElement.style.fontSize = "200%"; });
        await page.getByRole("radio").first().waitFor();
        await noOverflow(page);
      }
      if (path === "/app/" || (path === "/app/route/365" && width >= 1024)) await shot(page, `${path === "/app/" ? "home" : "route-365"}-ko-light-${width}`, { screen: path === "/app/" ? "Home" : "Route detail", viewport: `${width}`, appearance: "light", language: "ko", scenario: "layout" });
      await page.close();
    }
    await ctx.close();
  }
});

await check("desktop ride layout (1440)", async () => {
  await control("/__synthetic/reset");
  const ctx = await context({ viewport: { width: 1440, height: 900 } });
  const page = await open(ctx, "/app/");
  await startRide(page);
  await confirmFirstBus(page);
  await poll(page, 3);
  await noOverflow(page);
  await shot(page, "ride-waiting-ko-light-1440", { screen: "Ride (desktop)", viewport: "1440×900", appearance: "light", language: "ko", scenario: "SYNTHETIC" });
  await page.getByRole("button", { name: "여정 끝내기" }).click();
  await page.getByRole("dialog").getByRole("button", { name: "여정 끝내기" }).click();
  await ctx.close();
});

await check("no permission is ever requested (location, notifications)", async () => {
  const ctx = await context();
  await ctx.addInitScript(() => {
    window.__asked = [];
    if (navigator.geolocation) {
      navigator.geolocation.getCurrentPosition = () => window.__asked.push("geolocation");
      navigator.geolocation.watchPosition = () => { window.__asked.push("geolocation"); return 0; };
    }
    if (window.Notification) window.Notification.requestPermission = () => { window.__asked.push("notification"); return Promise.resolve("default"); };
  });
  const page = await open(ctx, "/app/");
  await control("/__synthetic/reset");
  await startRide(page);
  await confirmFirstBus(page);
  await poll(page, 3);
  const asked = await page.evaluate(() => window.__asked);
  assert(asked.length === 0, `asked for ${asked.join(", ")}`);
  await page.getByRole("button", { name: "여정 끝내기" }).click();
  await page.getByRole("dialog").getByRole("button", { name: "여정 끝내기" }).click();
  await ctx.close();
});

await check("PWA: manifest, service worker scope, offline start with the device catalog", async () => {
  const ctx = await context();
  const page = await open(ctx, "/app/");
  const manifest = await (await fetch(`${APP}/app/manifest.webmanifest`)).json();
  assert(manifest.scope === "/app/" && manifest.start_url === "/app/" && manifest.icons.some((icon) => icon.purpose === "maskable"), "manifest scope and icons");
  await page.waitForFunction(() => navigator.serviceWorker?.controller !== null || navigator.serviceWorker.ready.then(() => true), null, { timeout: 10_000 });
  const scope = await page.evaluate(async () => (await navigator.serviceWorker.ready).scope);
  assert(scope === `${APP}/app/`, `scope ${scope}`);
  // Let the app cache the catalog, then reload offline.
  await page.goto(`${APP}/app/search?q=%EC%A0%9C%EC%A3%BC`, { waitUntil: "networkidle" });
  await page.getByRole("button", { name: /^제주/ }).first().waitFor();
  await page.reload({ waitUntil: "networkidle" });
  // WebKit's offline emulation blocks the navigation before it reaches
  // the service worker. Disconnect the actual origin and API instead.
  if (engine === webkit) {
    await ctx.route(API + "/**", (route) => route.abort());
    await new Promise((resolve) => {
      staticServer.close(resolve);
      staticServer.closeAllConnections();
    });
  } else {
    await ctx.setOffline(true);
  }
  try {
    const navigation = await page.goto(`${APP}/app/search?q=%EC%8B%9C%EC%B2%AD`, { waitUntil: "domcontentloaded" });
    assert(navigation?.fromServiceWorker(), "offline document came from the rider worker");
    await page.getByRole("button", { name: /시청/ }).first().waitFor({ timeout: 10_000 });
    await page.evaluate(() => window.dispatchEvent(new Event("offline")));
    await page.getByText("오프라인이에요").waitFor();
    await shot(page, "search-offline-ko-390", { screen: "Search offline (device catalog)", viewport: "390×844", appearance: "light", language: "ko", scenario: "offline start via service worker" });
  } finally {
    if (engine === webkit) {
      await new Promise((resolve) => staticServer.listen(4173, "127.0.0.1", resolve));
      await ctx.unroute(API + "/**");
    }
  }
  const marketing = await ctx.newPage().then(async (other) => {
    await ctx.setOffline(false);
    await other.goto(`${APP}/`, { waitUntil: "networkidle" });
    return other.evaluate(() => navigator.serviceWorker.controller === null);
  });
  assert(marketing, "the marketing page is not controlled by the rider worker");
  await ctx.close();
});

await check("PWA update: a waiting worker is announced and never forces a reload during a ride", async () => {
  const ctx = await context();
  const page = await open(ctx, "/app/");
  await page.evaluate(() => navigator.serviceWorker.ready);
  await page.reload({ waitUntil: "networkidle" });
  await control("/__synthetic/reset");
  await startRide(page);
  const swPath = join(web, "dist", "app", "sw.js");
  const original = readFileSync(swPath, "utf8");
  writeFileSync(swPath, original.replace(/const VERSION = "[^"]+"/, 'const VERSION = "e2e-next"'));
  try {
    await page.evaluate(async () => (await navigator.serviceWorker.getRegistration("/app/"))?.update());
    await page.getByText("새 버전이 있어요").waitFor({ timeout: 10_000 });
    await page.getByText("타고 있는 여정이 끝나면 새로고침해 주세요").waitFor();
    assert(await page.getByRole("button", { name: "새로고침" }).count() === 0, "no reload button during a ride");
    await shot(page, "update-during-ride-ko-390", { screen: "Update waiting during a ride", viewport: "390×844", appearance: "light", language: "ko", scenario: "new worker installed" });
  } finally {
    writeFileSync(swPath, original);
  }
  await page.getByRole("button", { name: "여정 취소" }).click();
  await page.getByRole("dialog").getByRole("button", { name: "여정 취소" }).click();
  await ctx.close();
});

await check(`emulated iPhone 15 (${engine.name()}): home and ride render`, async () => {
  await control("/__synthetic/reset");
  const ctx = await browser.newContext({ ...devices["iPhone 15"], locale: "ko-KR" });
  await ctx.route("https://cdn.jsdelivr.net/**", (route) => route.abort());
  const page = await open(ctx, "/app/");
  await noOverflow(page);
  await startRide(page);
  await confirmFirstBus(page);
  await poll(page, 3);
  await shot(page, "ride-waiting-iphone15-emulated", { screen: `Ride (iPhone 15 emulation, ${engine.name()})`, viewport: "393×659 @3x", appearance: "light", language: "ko", scenario: "SYNTHETIC" });
  await page.getByRole("button", { name: "여정 끝내기" }).click();
  await page.getByRole("dialog").getByRole("button", { name: "여정 끝내기" }).click();
  await ctx.close();
});

/* ---------------------------------------------------------------- report */

await browser.close();
staticServer.close();
synthetic.kill();
const failed = results.filter((result) => !result.ok);
const summary = { when: new Date().toISOString(), browser: `${engine.name()} ${browser.version?.() ?? ""}`.trim(), passed: results.length - failed.length, failed: failed.length, results, screenshots: shots, sessionsCreatedInFullRide: created };
if (SHOTS) writeFileSync(join(SHOTS, "e2e-results.json"), `${JSON.stringify(summary, null, 2)}\n`);
console.log(`\n${summary.passed} passed, ${summary.failed} failed`);
for (const failure of failed) console.log(`\n--- ${failure.name}\n${failure.error}`);
process.exit(failed.length > 0 ? 1 : 0);
