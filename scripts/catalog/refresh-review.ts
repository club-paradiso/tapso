import { readFileSync } from "node:fs";
import { routeStops, validateCatalog, type TransitCatalog } from "../../services/api/src/transitCatalog.ts";

const [previousFile, nextFile] = process.argv.slice(2);
if (!previousFile || !nextFile) throw new Error("provide previous and refreshed catalog files");
const read = (file: string) => validateCatalog(JSON.parse(readFileSync(file, "utf8")));
const previous = read(previousFile);
const next = read(nextFile);

function routes(catalog: TransitCatalog) {
  return new Map(catalog.routes.map((route) => [route.routeId, {
    identity: [route.routeNo, route.routeType, route.start, route.end],
    topology: route.topology,
    sequence: routeStops(catalog, route).map((stop) => [stop.stopId, stop.sequence, stop.directionCode]),
  }]));
}

function difference(left: Iterable<string>, right: Iterable<string>): string[] {
  const known = new Set(right);
  return [...new Set(left)].filter((value) => !known.has(value)).sort();
}

function report(label: string, values: string[]): void {
  console.log(`- ${label} (${values.length}): ${values.slice(0, 40).join(", ") || "none"}${values.length > 40 ? " …" : ""}`);
}

const before = routes(previous);
const after = routes(next);
const common = [...before.keys()].filter((id) => after.has(id));
const beforeStops = new Map(previous.stops.map((stop) => [stop.id, stop]));
const afterStops = new Map(next.stops.map((stop) => [stop.id, stop]));
console.log(`Catalog review — ${previous.catalogVersion} → ${next.catalogVersion}`);
report("Added route numbers", difference(next.routes.map((r) => r.routeNo), previous.routes.map((r) => r.routeNo)));
report("Removed route numbers", difference(previous.routes.map((r) => r.routeNo), next.routes.map((r) => r.routeNo)));
report("Added variants", difference(after.keys(), before.keys()));
report("Removed variants", difference(before.keys(), after.keys()));
report("Changed route number, type or terminals", common.filter((id) => JSON.stringify(before.get(id)!.identity) !== JSON.stringify(after.get(id)!.identity)));
report("Changed stop sequence or direction", common.filter((id) => JSON.stringify(before.get(id)!.sequence) !== JSON.stringify(after.get(id)!.sequence)));
report("Changed topology", common.filter((id) => before.get(id)!.topology !== after.get(id)!.topology));
report("Added stops", difference(afterStops.keys(), beforeStops.keys()));
report("Removed stops", difference(beforeStops.keys(), afterStops.keys()));
report("Changed stop metadata", [...beforeStops.keys()].filter((id) => afterStops.has(id) && JSON.stringify(beforeStops.get(id)) !== JSON.stringify(afterStops.get(id))));
report("Unavailable variants in candidate", next.unavailable.map((r) => r.routeId));
