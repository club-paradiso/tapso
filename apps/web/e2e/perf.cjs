// Lab performance probe for the rider web app. Run with the synthetic API on :8790 and e2e/static-server.mjs on :4173:
//   node e2e/perf.cjs [runs] [out.json]
// Lab measurement: Chromium, Pixel-class viewport, CDP network "Slow 4G"-like
// (latency 150 ms, 1.6 Mbps down, 750 kbps up) and 4x CPU slowdown. Cold cache
// unless noted. Font CDN blocked (unreachable here), so system fonts render.
const { chromium } = require('playwright');
const APP = 'http://127.0.0.1:4173';
const runs = Number(process.argv[2] || 5);
async function measure(path, { warm = false } = {}) {
  const browser = await chromium.launch();
  const ctx = await browser.newContext({ viewport: { width: 412, height: 915 }, locale: 'ko-KR' });

  const page = await ctx.newPage();
  const cdp = await ctx.newCDPSession(page);
  await cdp.send('Network.enable');
  await cdp.send('Network.emulateNetworkConditions', { offline: false, latency: 150, downloadThroughput: 1.6 * 1024 * 1024 / 8, uploadThroughput: 750 * 1024 / 8 });
  await cdp.send('Emulation.setCPUThrottlingRate', { rate: 4 });
  await page.addInitScript(() => {
    window.__lcp = 0; window.__cls = 0; window.__long = 0; window.__longCount = 0; window.__inp = 0;
    new PerformanceObserver((l) => { for (const e of l.getEntries()) if (e.interactionId) window.__inp = Math.max(window.__inp, e.duration); }).observe({ type: 'event', durationThreshold: 16, buffered: true });
    new PerformanceObserver((l) => { for (const e of l.getEntries()) window.__lcp = e.startTime; }).observe({ type: 'largest-contentful-paint', buffered: true });
    new PerformanceObserver((l) => { for (const e of l.getEntries()) if (!e.hadRecentInput) window.__cls += e.value; }).observe({ type: 'layout-shift', buffered: true });
    new PerformanceObserver((l) => { for (const e of l.getEntries()) { window.__long += Math.max(0, e.duration - 50); window.__longCount += 1; } }).observe({ type: 'longtask', buffered: true });
  });
  if (warm) { await page.goto(APP + path, { waitUntil: 'networkidle' }); await page.waitForTimeout(500); }
  let transferred = 0;
  cdp.on('Network.loadingFinished', (e) => { transferred += e.encodedDataLength; });
  const t0 = Date.now();
  await page.goto(APP + path, { waitUntil: 'load' });
  const loaded = Date.now() - t0;
  // "usable search": the search results for a query render from the local catalog.
  let usable = null;
  if (path.includes('search')) { await page.getByRole('button', { name: /^제주대학교/ }).first().waitFor({ timeout: 120000 }); usable = Date.now() - t0; }
  else { await page.getByRole('heading').first().waitFor(); }
  await page.waitForTimeout(1500);
  const m = await page.evaluate(() => ({ lcp: window.__lcp, cls: window.__cls, tbt: window.__long, longTasks: window.__longCount }));
  // INP proxy: time from a tap to the next paint on the search field.
  let interaction = null;
  if (path.includes('search')) {
    const start = await page.evaluate(() => performance.now());
    await page.fill('#rider-search', ''); await page.click('#rider-search'); await page.keyboard.type('서귀포', { delay: 120 });
    await page.getByRole('button', { name: /^서귀포/ }).first().waitFor();
    await page.waitForTimeout(500);
    interaction = await page.evaluate(() => window.__inp);
  }
  await browser.close();
  return { path, warm, loadMs: loaded, usableSearchMs: usable, lcpMs: Math.round(m.lcp), cls: Number(m.cls.toFixed(4)), tbtMs: Math.round(m.tbt), longTasks: m.longTasks, interactionMs: interaction && Math.round(interaction), transferredKB: Math.round(transferred / 1024) };
}
(async () => {
  const out = [];
  for (const [path, warm] of [['/app/', false], ['/app/search?q=%EC%A0%9C%EC%A3%BC%EB%8C%80%ED%95%99%EA%B5%90', false], ['/app/search?q=%EC%A0%9C%EC%A3%BC%EB%8C%80%ED%95%99%EA%B5%90', true]]) {
    for (let i = 0; i < runs; i++) out.push(await measure(path, { warm }));
  }
  const med = (a) => { const s = [...a].sort((x, y) => x - y); return s[Math.floor(s.length / 2)]; };
  const groups = {};
  for (const r of out) (groups[`${r.path} ${r.warm ? 'warm' : 'cold'}`] ??= []).push(r);
  for (const [k, rs] of Object.entries(groups)) {
    console.log(k, JSON.stringify({ n: rs.length, lcpMs: med(rs.map((r) => r.lcpMs)), cls: med(rs.map((r) => r.cls)), tbtMs: med(rs.map((r) => r.tbtMs)), usableSearchMs: rs[0].usableSearchMs === null ? null : med(rs.map((r) => r.usableSearchMs)), interactionMs: rs[0].interactionMs === null ? null : med(rs.map((r) => r.interactionMs)), transferredKB: med(rs.map((r) => r.transferredKB)) }));
  }
  require('fs').writeFileSync(process.argv[3] || 'perf.json', JSON.stringify(out, null, 1));
})();
