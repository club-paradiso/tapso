// Offline benchmark. Same official-shaped synthetic route, independent rides and no network transport.
import { performance } from "node:perf_hooks";
import { setTimeout as sleep } from "node:timers/promises";
import { ActiveRideSnapshotProvider } from "../../services/api/src/activeRideSnapshot.ts";
import { JourneySessionCoordinator } from "../../services/api/src/journeySession.ts";
import { CachedTransitProvider } from "../../services/api/src/cachedTransitProvider.ts";

const input = {cityCode: "39", routeId: "SYN-ROUTE", boardingStopSequence: 1, destinationStopSequence: 3};
async function batch<T>(count: number, action: (i: number) => Promise<T>) {
  const times: number[] = [];
  const result = await Promise.all(Array.from({length: count}, async (_, i) => {
    const start = performance.now();
    const value = await action(i);
    times.push(performance.now() - start);
    return value;
  }));
  times.sort((a, b) => a - b);
  return { result, p50: times[Math.ceil(count * .5) - 1], p95: times[Math.ceil(count * .95) - 1] };
}
for (const count of [1, 10, 25, 50, 100]) {
  for (let repeat = 1; repeat <= 5; repeat++) {
    let now = Date.now(), stops = 0, vehicles = 0;
    const upstream = {
      async stops() {
        stops++;
        await sleep(3);
        return [1, 2, 3].map(sequence => ({stopId: "SYN-" + sequence, name: "Synthetic " + sequence, sequence}));
      },
      async vehicles() { vehicles++; await sleep(5); return []; },
    };
    const topology = new CachedTransitProvider(upstream);
    const provider = new ActiveRideSnapshotProvider({stops: request => topology.stops(request), vehicles: upstream.vehicles}, {now: () => now});
    const sessions = new JourneySessionCoordinator(provider);
    const create = await batch(count, () => sessions.create(input));
    now += 6_000;
    const read = await batch(count, i => sessions.refresh(create.result[i]!.id));
    const warm = await batch(count, i => sessions.refresh(create.result[i]!.id));
    await Promise.all(create.result.map(ride => sessions.end(ride.id)));
    console.log(JSON.stringify({count, repeat, stops, vehicles, stats: provider.stats(), createP95: create.p95,
      readP95: read.p95, warmP95: warm.p95, rssMiB: process.memoryUsage().rss / 1048576}));
  }
}
