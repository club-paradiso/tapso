// Offline. Run from the repo root with Node 22+ and --experimental-strip-types
// --expose-gc. Compare fresh processes on the same machine and catalog.
// Heap and CPU describe this process only. They do not measure device power.
import { readFileSync } from "node:fs";
import { performance } from "node:perf_hooks";
import { DestinationSearchIndex, searchRouteNumbers } from "../../apps/web/src/rider/core/catalog.ts";

const catalog = JSON.parse(readFileSync(process.argv[2] ?? "services/api/data/jeju-transit-catalog.json", "utf8"));
const baseline = process.cpuUsage();
function retained() {
  if (!global.gc) throw Error("Use --expose-gc to measure retained memory");
  global.gc();
  const { heapUsed, arrayBuffers } = process.memoryUsage();
  return heapUsed + arrayBuffers;
}
const before = retained();
const start = performance.now();
const index = new DestinationSearchIndex(catalog);
const initMs = performance.now() - start;
const retainedBytes = retained() - before;

function measure(values, op) {
  const times = [];
  let results = 0;
  for (const value of values) {
    const t = performance.now();
    results += op(value).length;
    times.push(performance.now() - t);
  }
  times.sort((a, b) => a - b);
  const percentile = p => times[Math.ceil(times.length * p) - 1];
  return { calls: times.length, results, p50ms: percentile(.5), p95ms: percentile(.95) };
}

console.log(JSON.stringify({
  catalogVersion: catalog.catalogVersion, initMs, retainedBytes,
  place: measure(index.places, place => index.search(place.name.slice(0, 2))),
  number: measure(catalog.routes, route => searchRouteNumbers(catalog, route.routeNo.slice(0, 2))),
  options: measure(index.places, place => index.routeOptions(place)),
  cpuMicroseconds: process.cpuUsage(baseline),
}));
