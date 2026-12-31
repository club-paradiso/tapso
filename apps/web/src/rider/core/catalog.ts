import { romanKeys, latinRank } from "./romanization.ts";
/**
 * The canonical Jeju catalog (`tapso-jeju-catalog-v1`, `GET /v1/catalog`) and
 * the local search over it.
 *
 * A line-for-line port of `packages/transit-core/Sources/TapsoTransit/
 * JejuTransitCatalog.swift` (`DestinationSearchIndex`) and `StopNameMatcher`,
 * so the web and the iPhone app find the same places, list the same variants
 * and tell the same twins apart. Identity is the provider's and is never
 * collapsed: one variant per route ID, one stop per stop ID.
 *
 * Nothing here is live. The catalog is the route network, not a bus.
 */

export const CATALOG_SCHEMA_VERSION = "tapso-jeju-catalog-v1";

export interface CatalogStop {
  id: string;
  name: string;
  lat?: number;
  lng?: number;
}

export interface CatalogRoute {
  routeId: string;
  routeNo: string;
  routeType?: string;
  start?: string;
  end?: string;
  /** `linear`, `loop` or `repeating`. */
  topology: string;
  /** Indexes into `stops`, in provider order. */
  stops: number[];
  /** Provider sequences parallel to `stops`; absent means 1…n. */
  sequences?: number[];
}

export interface TransitCatalog {
  schemaVersion: string;
  label: string;
  catalogVersion: string;
  generatedAt: string;
  /** Where the network came from; `cityCode` is what every session is opened with. */
  source: { provider?: string; cityCode: string };
  stops: CatalogStop[];
  routes: CatalogRoute[];
}

export class CatalogInvalidError extends Error {}

/** The provider sequence of the stop at `position` on a variant. */
export function sequenceAt(route: CatalogRoute, position: number): number {
  return route.sequences?.[position] ?? position + 1;
}

/**
 * Checks a catalog the way the server validated it: the schema, every stop
 * index in range, sequences strictly ascending. A catalog that fails is never
 * used, and the cached one stays.
 */
export function decodeCatalog(value: unknown): TransitCatalog {
  if (!value || typeof value !== "object") throw new CatalogInvalidError("catalog is not an object");
  const catalog = value as Partial<TransitCatalog>;
  if (catalog.schemaVersion !== CATALOG_SCHEMA_VERSION || catalog.label !== "OFFICIAL_DERIVED") {
    throw new CatalogInvalidError(`unsupported catalog ${String(catalog.schemaVersion)}`);
  }
  if (typeof catalog.catalogVersion !== "string" || typeof catalog.generatedAt !== "string") {
    throw new CatalogInvalidError("catalog version missing");
  }
  if (!catalog.source || typeof catalog.source.cityCode !== "string" || !/^[0-9]{1,6}$/.test(catalog.source.cityCode)) {
    throw new CatalogInvalidError("catalog city code missing");
  }
  if (!Array.isArray(catalog.stops) || !Array.isArray(catalog.routes)) throw new CatalogInvalidError("catalog lists missing");
  for (const stop of catalog.stops) {
    if (!stop || typeof stop.id !== "string" || typeof stop.name !== "string") throw new CatalogInvalidError("stop malformed");
  }
  const stopCount = catalog.stops.length;
  for (const route of catalog.routes) {
    if (!route || typeof route.routeId !== "string" || typeof route.routeNo !== "string" || !Array.isArray(route.stops)) {
      throw new CatalogInvalidError("route malformed");
    }
    if (route.stops.length < 2 || !route.stops.every((index) => Number.isInteger(index) && index >= 0 && index < stopCount)) {
      throw new CatalogInvalidError(`route ${route.routeId} has an invalid stop list`);
    }
    if (route.sequences !== undefined) {
      const sequences = route.sequences;
      if (!Array.isArray(sequences) || sequences.length !== route.stops.length) throw new CatalogInvalidError(`route ${route.routeId} sequences`);
      for (let i = 1; i < sequences.length; i += 1) {
        if (!(sequences[i - 1]! < sequences[i]!)) throw new CatalogInvalidError(`route ${route.routeId} sequences not ascending`);
      }
    }
    if (typeof route.topology !== "string") (route as CatalogRoute).topology = "linear";
  }
  return catalog as TransitCatalog;
}

/* ------------------------------------------------------------ normalisation */

/**
 * `StopNameMatcher.normalized`: lower case, without whitespace, punctuation,
 * symbols or the middle dots riders type between words.
 */
export function normalized(text: string): string {
  return text.toLowerCase().replace(/[\s\p{P}\p{S}·•ㆍ]/gu, "");
}

const INITIALS = ["ㄱ", "ㄲ", "ㄴ", "ㄷ", "ㄸ", "ㄹ", "ㅁ", "ㅂ", "ㅃ", "ㅅ", "ㅆ", "ㅇ", "ㅈ", "ㅉ", "ㅊ", "ㅋ", "ㅌ", "ㅍ", "ㅎ"];

/** Initial consonants of Hangul syllables, other characters kept as normalized. */
export function initials(name: string): string {
  let out = "";
  for (const char of normalized(name)) {
    const code = char.codePointAt(0)!;
    out += code >= 0xac00 && code <= 0xd7a3 ? INITIALS[Math.floor((code - 0xac00) / 588)] : char;
  }
  return out;
}

function isInitialsOnly(text: string): boolean {
  for (const char of text) {
    const code = char.codePointAt(0)!;
    if (code < 0x3131 || code > 0x314e) return false;
  }
  return text.length > 0;
}

/**
 * The name a rider searches: the provider's, without a trailing compass
 * marker ("[동]", "[서]", "[남]", "[북]") that tells two poles of one place
 * apart. Any other bracket ("색달동[야크마을]") is part of the name.
 */
export function placeName(providerName: string): string {
  const name = providerName.trim().replace(/\s*\[(동|서|남|북)\]$/u, "");
  return name === "" ? providerName : name;
}

/** Only for display. Keep the original pole and sequence in each trip. */
export function stopLabel(raw: string): string {
  return raw.replace(/\s*\[([동서남북])\]$/u, " · $1쪽");
}

/** "101" before "102" before "102-1" before "1100"; anything unnumbered after, by text. */
export function compareRouteNumbers(left: string, right: string): number {
  const parse = (text: string): [number, number] | null => {
    const [head, tail] = text.split(/-(.*)/s);
    if (!/^\d+$/.test(head ?? "")) return null;
    const base = Number(head);
    if (tail === undefined) return [base, -1];
    return [base, /^\d+$/.test(tail) ? Number(tail) : Number.MAX_SAFE_INTEGER];
  };
  const l = parse(left);
  const r = parse(right);
  if (l && r) {
    if (l[0] !== r[0]) return l[0] - r[0];
    if (l[1] !== r[1]) return l[1] - r[1];
    return compareText(left, right);
  }
  if (l) return -1;
  if (r) return 1;
  return compareText(left, right);
}

/** Code-unit order, like Swift's `<` on ASCII and Hangul names. */
export function compareText(left: string, right: string): number {
  return left < right ? -1 : left > right ? 1 : 0;
}

/* ------------------------------------------------------------------- search */

/** A stop name as a rider would search it: one entry per name, gathering the poles that share it. */
export interface DestinationPlace {
  name: string;
  /** Indexes into the catalog's stops, every pole with this name. */
  stopIndexes: number[];
  /** How many variants can drop a rider here (the stop is not their first). */
  routeCount: number;
}

export interface DestinationRouteOption {
  id: string;
  route: CatalogRoute;
  /** Position of the destination in the variant's stop list (0-based). */
  destinationPosition: number;
  /** The provider sequence of the destination: what the session is created with. */
  destinationSequence: number;
  destinationStopId: string;
  destinationName: string;
  origin: string;
  terminus: string;
  /** Stops before the destination: where the rider can board. */
  boardingCount: number;
  /** A stop that tells this variant apart from another with the same ends; `null` when its ends already do. */
  via: string | null;
  /** Set when no stop tells this variant apart from a same-ended one. */
  twin: { ordinal: number; count: number } | null;
  /** Other posted route numbers sharing this exact ordered list of poles. */
  otherRouteNumbersWithSameStops: string[];
}

export interface DestinationRouteGroup {
  routeNo: string;
  options: DestinationRouteOption[];
}

export class DestinationSearchIndex {
  readonly catalog: TransitCatalog;
  readonly places: DestinationPlace[];
  private readonly latin = new Map<string, string[]>();
  private readonly keys: Array<{ normalized: string; initials: string }>;
  // For pole i, route indexes occupy [routeOffsets[i], routeOffsets[i+1]).
  private readonly routeOffsets: Uint32Array;
  private readonly reachingRoutes: Uint32Array;
  private readonly numbersByStopList: Map<string, Set<string>>;

  constructor(catalog: TransitCatalog) {
    this.catalog = catalog;
    const numbers = new Map<string, Set<string>>();
    for (const route of catalog.routes) {
      const key = route.stops.join(",");
      const set = numbers.get(key) ?? new Set<string>();
      set.add(route.routeNo);
      numbers.set(key, set);
    }
    this.numbersByStopList = numbers;

    const byName = new Map<string, number[]>();
    catalog.stops.forEach((stop, index) => {
      const name = placeName(stop.name);
      const list = byName.get(name) ?? [];
      list.push(index);
      byName.set(name, list);
    });
    // A place can be a destination only where some variant stops there after its first stop.
    // Counted with route indexes and a stamp array: the catalog has ~40k such
    // (variant, stop) pairs, and string sets made this the slowest step on phones.
    const reachingRoutes: number[][] = Array.from({ length: catalog.stops.length }, () => []);
    catalog.routes.forEach((route, routeIndex) => {
      for (let position = 1; position < route.stops.length; position += 1) reachingRoutes[route.stops[position]!]!.push(routeIndex);
    });
    // Compact once so thousands of growable arrays can be reclaimed on phones.
    this.routeOffsets = new Uint32Array(reachingRoutes.length + 1);
    let entries = 0;
    reachingRoutes.forEach((routes, i) => {
      entries += routes.length;
      this.routeOffsets[i + 1] = entries;
    });
    this.reachingRoutes = new Uint32Array(entries);
    reachingRoutes.forEach((routes, i) => this.reachingRoutes.set(routes, this.routeOffsets[i]));
    // Two provider route IDs may share one variant's stop list but never one route ID: count by ID.
    const routeIdIndex = new Map<string, number>();
    const routeKey = catalog.routes.map((route) => {
      const existing = routeIdIndex.get(route.routeId);
      if (existing !== undefined) return existing;
      routeIdIndex.set(route.routeId, routeIdIndex.size);
      return routeIdIndex.size - 1;
    });
    const stamp = new Int32Array(routeIdIndex.size).fill(-1);
    const places: DestinationPlace[] = [];
    let placeNumber = 0;
    for (const [name, indexes] of byName) {
      let count = 0;
      for (const index of indexes) {
        for (const routeIndex of reachingRoutes[index]!) {
          const key = routeKey[routeIndex]!;
          if (stamp[key] !== placeNumber) {
            stamp[key] = placeNumber;
            count += 1;
          }
        }
      }
      placeNumber += 1;
      if (count > 0) places.push({ name, stopIndexes: indexes, routeCount: count });
    }
    places.sort((a, b) => compareText(a.name, b.name));
    this.places = places;
    this.keys = places.map((place) => ({ normalized: normalized(place.name), initials: initials(place.name) }));
  }

  /**
   * Places whose name contains the query: exact first, then prefix, then
   * anywhere, then by initial consonants ("ㅈㅈㄷ" finds 제주대); ties by how
   * many routes reach the place. Whitespace and punctuation never matter.
   */
  search(query: string, limit = 40): DestinationPlace[] {
    const needle = normalized(query);
    if (needle === "") return [];
    const initialsOnly = isInitialsOnly(needle);
    const alphabetic = /^[a-z0-9]{3,}$/.test(needle);
    const needleLength = [...needle].length;
    const scored: Array<{ rank: number; place: DestinationPlace }> = [];
    this.places.forEach((place, index) => {
      const key = this.keys[index]!;
      let rank: number | null = null;
      if (needle === "공항" && place.name.startsWith("제주국제공항") && !place.name.includes("입구")) rank = -1;
      else if (key.normalized === needle) rank = 0;
      else if (key.normalized.startsWith(needle)) rank = 1;
      else if (key.normalized.includes(needle)) rank = 2;
      else if (initialsOnly && needleLength >= 2 && key.initials.includes(needle)) rank = 3;
      if (rank === null && alphabetic && needle !== "airport") {
        const keys = this.latin.get(place.name) ?? romanKeys(key.normalized);
        this.latin.set(place.name, keys);
        rank = latinRank(needle, place.name, keys);
      }
      if (rank !== null) scored.push({ rank, place });
    });
    scored.sort((left, right) => {
      if (left.rank !== right.rank) return left.rank - right.rank;
      if (left.place.routeCount !== right.place.routeCount) return right.place.routeCount - left.place.routeCount;
      return compareText(left.place.name, right.place.name);
    });
    return scored.slice(0, limit).map((entry) => entry.place);
  }

  placeByName(name: string): DestinationPlace | undefined {
    return this.places.find((place) => place.name === name);
  }

  /**
   * Every variant that can drop the rider at the place, grouped by route
   * number. A variant where the place is its first stop is left out (nowhere
   * to board before it); a variant that stops there twice offers each stop.
   */
  routeOptions(place: DestinationPlace): DestinationRouteGroup[] {
    const targets = new Set(place.stopIndexes);
    const options: DestinationRouteOption[] = [];
    const { stops } = this.catalog;
    // Reuse the reverse index built for routeCount. A variant may reach
    // several poles here or return to one pole. Scan it once, keep every visit.
    const candidates = new Set<number>();
    for (const target of targets) {
      for (let i = this.routeOffsets[target]!; i < this.routeOffsets[target + 1]!; i++) {
        candidates.add(this.reachingRoutes[i]!);
      }
    }
    for (const routeIndex of candidates) {
      const route = this.catalog.routes[routeIndex]!;
      for (let position = 1; position < route.stops.length; position += 1) {
        const stopIndex = route.stops[position]!;
        if (!targets.has(stopIndex)) continue;
        const stop = stops[stopIndex]!;
        options.push({
          id: `${route.routeId}#${position}`,
          route,
          destinationPosition: position,
          destinationSequence: sequenceAt(route, position),
          destinationStopId: stop.id,
          destinationName: stop.name,
          origin: route.start ?? stops[route.stops[0]!]!.name,
          terminus: route.end ?? stops[route.stops[route.stops.length - 1]!]!.name,
          boardingCount: position,
          via: null,
          twin: null,
          otherRouteNumbersWithSameStops: [],
        });
      }
    }
    const grouped = new Map<string, DestinationRouteOption[]>();
    for (const option of options) {
      const list = grouped.get(option.route.routeNo) ?? [];
      list.push(option);
      grouped.set(option.route.routeNo, list);
    }
    const groups: DestinationRouteGroup[] = [];
    for (const [routeNo, list] of grouped) {
      const variants = this.disambiguate([...list].sort(optionOrder)).map((option) => ({
        ...option,
        otherRouteNumbersWithSameStops: [...(this.numbersByStopList.get(option.route.stops.join(",")) ?? [])]
          .filter((number) => number !== routeNo)
          .sort(compareRouteNumbers),
      }));
      groups.push({ routeNo, options: variants });
    }
    return groups.sort((a, b) => compareRouteNumbers(a.routeNo, b.routeNo));
  }

  /** The ordered stops of one variant, with provider sequences. */
  routeStops(route: CatalogRoute): Array<{ stopId: string; name: string; sequence: number; position: number; lat?: number; lng?: number }> {
    return route.stops.map((index, position) => {
      const stop = this.catalog.stops[index]!;
      return {
        stopId: stop.id,
        name: stop.name,
        sequence: sequenceAt(route, position),
        position,
        ...(stop.lat !== undefined && stop.lng !== undefined ? { lat: stop.lat, lng: stop.lng } : {}),
      };
    });
  }

  routeById(routeId: string): CatalogRoute | undefined {
    return this.catalog.routes.find((route) => route.routeId === routeId);
  }

  private disambiguate(options: DestinationRouteOption[]): DestinationRouteOption[] {
    const { stops } = this.catalog;
    const named = options.map((option) => {
      const twins = options.filter((other) => other.id !== option.id && other.origin === option.origin && other.terminus === option.terminus);
      if (twins.length === 0) return option;
      const mine = option.route.stops.map((index) => stops[index]!.name);
      const theirs = new Set(twins.flatMap((twin) => twin.route.stops.map((index) => stops[index]!.name)));
      const via = mine.find((name) => !theirs.has(name)) ?? null;
      return { ...option, via };
    });
    // Same ends and no stop of their own: number them, in route ID order.
    const unresolved = named.filter((option) =>
      option.via === null && named.some((other) => other.id !== option.id && other.origin === option.origin && other.terminus === option.terminus));
    const clusters = new Map<string, DestinationRouteOption[]>();
    for (const option of unresolved) {
      const key = `${option.origin}\u001f${option.terminus}`;
      const list = clusters.get(key) ?? [];
      list.push(option);
      clusters.set(key, list);
    }
    return named.map((option) => {
      // A stop visited twice on one variant is not a twin: only distinct route IDs count.
      const cluster = clusters.get(`${option.origin}\u001f${option.terminus}`);
      if (!cluster || !cluster.some((member) => member.id === option.id)) return option;
      const routeIds = [...new Set(cluster.map((member) => member.route.routeId))].sort(compareText);
      const position = routeIds.indexOf(option.route.routeId);
      if (routeIds.length <= 1 || position < 0) return option;
      return { ...option, twin: { ordinal: position + 1, count: routeIds.length } };
    });
  }
}

function optionOrder(left: DestinationRouteOption, right: DestinationRouteOption): number {
  return compareText(left.terminus, right.terminus)
    || compareText(left.origin, right.origin)
    || compareText(left.route.routeId, right.route.routeId)
    || left.destinationPosition - right.destinationPosition;
}

/* --------------------------------------------------------- route numbers */

export interface RouteNumberMatch {
  routeNo: string;
  variants: CatalogRoute[];
}

/**
 * Route numbers that start with the typed digits ("36" → 360, 365, …), exact
 * first. A route number is official text: nothing is guessed from a partial
 * number beyond prefix order.
 */
export function searchRouteNumbers(catalog: TransitCatalog, query: string, limit = 24): RouteNumberMatch[] {
  const needle = query.trim().replace(/\s+/g, "").replace(/번$/u, "");
  if (!/^[0-9]{1,4}(-[0-9]{0,2})?$/.test(needle)) return [];
  const byNumber = new Map<string, CatalogRoute[]>();
  for (const route of catalog.routes) {
    if (!route.routeNo.startsWith(needle)) continue;
    const list = byNumber.get(route.routeNo) ?? [];
    list.push(route);
    byNumber.set(route.routeNo, list);
  }
  return [...byNumber.entries()]
    .sort(([a], [b]) => (a === needle ? -1 : b === needle ? 1 : compareRouteNumbers(a, b)))
    .slice(0, limit)
    .map(([routeNo, variants]) => ({ routeNo, variants: variants.sort((a, b) => compareText(a.routeId, b.routeId)) }));
}

/** Variants of one exact route number, by route ID. */
export function routeVariants(catalog: TransitCatalog, routeNo: string): CatalogRoute[] {
  return catalog.routes.filter((route) => route.routeNo === routeNo).sort((a, b) => compareText(a.routeId, b.routeId));
}

/** What labels a variant: where it starts and where it ends. */
export function variantEnds(catalog: TransitCatalog, route: CatalogRoute): { origin: string; terminus: string } {
  return {
    origin: route.start ?? catalog.stops[route.stops[0]!]!.name,
    terminus: route.end ?? catalog.stops[route.stops[route.stops.length - 1]!]!.name,
  };
}
