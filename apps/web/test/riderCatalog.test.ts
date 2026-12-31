/**
 * Parity with `JejuTransitCatalogTests.swift`: the same SYNTHETIC catalog and
 * the same expectations, so the web finds and labels exactly what the iPhone
 * app does. Then the real catalog the API serves, read-only.
 */
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import test from "node:test";
import {
  compareRouteNumbers,
  decodeCatalog,
  DestinationSearchIndex,
  initials,
  normalized,
  placeName,
  routeVariants,
  searchRouteNumbers,
  type TransitCatalog,
} from "../src/rider/core/catalog.ts";
import { touristSearch } from "../src/rider/core/tourist.ts";

function catalog(): TransitCatalog {
  const names = ["합성터미널", "합성시청[동]", "합성시청[서]", "합성대학교", "합성공항", "합성마을", "합성오일장", "색달동[야크마을]", "합성순환", "합성기점"];
  return {
    schemaVersion: "tapso-jeju-catalog-v1",
    label: "OFFICIAL_DERIVED",
    catalogVersion: "0123456789abcdef",
    generatedAt: "2026-10-03T00:00:00.000Z",
    source: { provider: "SYNTHETIC", cityCode: "39" },
    stops: names.map((name, index) => ({ id: `SYN-${index}`, name, lat: 33.4 + index / 1000, lng: 126.5 })),
    routes: [
      { routeId: "SYN202A", routeNo: "202", start: "합성터미널", end: "합성대학교", topology: "linear", stops: [0, 1, 3] },
      { routeId: "SYN202B", routeNo: "202", start: "합성대학교", end: "합성터미널", topology: "linear", stops: [3, 2, 0] },
      { routeId: "SYN2021", routeNo: "202-1", start: "합성터미널", end: "합성대학교", topology: "linear", stops: [0, 4, 3] },
      { routeId: "SYN2021X", routeNo: "202-1", start: "합성터미널", end: "합성대학교", topology: "linear", stops: [0, 5, 3] },
      { routeId: "SYN440", routeNo: "440", topology: "repeating", stops: [8, 6, 5, 6, 8], sequences: [3, 4, 5, 6, 7] },
      { routeId: "SYN1100", routeNo: "1100", start: "합성기점", end: "색달동[야크마을]", topology: "linear", stops: [9, 4, 7] },
      { routeId: "SYN510B", routeNo: "510", start: "합성기점", end: "합성마을", topology: "linear", stops: [9, 6, 5] },
      { routeId: "SYN510A", routeNo: "510", start: "합성기점", end: "합성마을", topology: "linear", stops: [9, 6, 5] },
    ],
  };
}

test("decoding checks what the server checked", () => {
  assert.equal(decodeCatalog(JSON.parse(JSON.stringify(catalog()))).routes.length, 8);
  assert.throws(() => decodeCatalog({ ...catalog(), schemaVersion: "tapso-jeju-catalog-v0" }));
  const broken = catalog();
  broken.routes[0]!.stops = [0, 99];
  assert.throws(() => decodeCatalog(broken));
  const descending = catalog();
  descending.routes[4]!.sequences = [3, 4, 4, 6, 7];
  assert.throws(() => decodeCatalog(descending));
  assert.throws(() => decodeCatalog(null));
  assert.throws(() => decodeCatalog({ ...catalog(), label: "SYNTHETIC" }));
  assert.throws(() => decodeCatalog({ ...catalog(), source: { cityCode: "jeju" } }), "a session needs a real city code");
});

test("places gather two poles but keep other brackets", () => {
  const index = new DestinationSearchIndex(catalog());
  assert.deepEqual(index.places.find((place) => place.name === "합성시청")?.stopIndexes, [1, 2]);
  assert.ok(index.places.find((place) => place.name === "색달동[야크마을]"), "a bracket that is not a compass marker is part of the name");
  assert.equal(index.places.find((place) => place.name === "합성기점"), undefined, "only ever a first stop: not a destination");
  assert.ok(index.places.find((place) => place.name === "합성순환"), "a loop reaches its start again at the end");
  assert.equal(placeName("시청[북]"), "시청");
  assert.equal(placeName("  [동]"), "  [동]");
});

test("search ranks exact, prefix, contains and initials", () => {
  const index = new DestinationSearchIndex(catalog());
  assert.deepEqual(index.search("합성시청").map((place) => place.name), ["합성시청"]);
  assert.deepEqual(index.search(" 합성 시 청 ").map((place) => place.name), ["합성시청"], "whitespace never matters");
  assert.deepEqual(index.search("대학").map((place) => place.name), ["합성대학교"]);
  assert.deepEqual(index.search("ㅎㅅㄷ").map((place) => place.name), ["합성대학교"]);
  assert.deepEqual(index.search("없는정류장"), []);
  assert.deepEqual(index.search(""), []);
  assert.equal(normalized("제주·시청 (동)"), "제주시청동");
  assert.equal(initials("제주대"), "ㅈㅈㄷ");
});

test("route options keep variants and refuse impossible journeys", () => {
  const index = new DestinationSearchIndex(catalog());
  const city = index.places.find((place) => place.name === "합성시청")!;
  const groups = index.routeOptions(city);
  assert.deepEqual(groups.map((group) => group.routeNo), ["202"]);
  assert.deepEqual(groups[0]!.options.map((option) => option.route.routeId).sort(), ["SYN202A", "SYN202B"]);
  assert.ok(groups[0]!.options.every((option) => option.boardingCount >= 1));

  const university = index.places.find((place) => place.name === "합성대학교")!;
  const reaching = index.routeOptions(university);
  assert.deepEqual(reaching.map((group) => group.routeNo), ["202", "202-1"], "202 and 202-1 are different routes");
  assert.deepEqual(reaching[0]!.options.map((option) => option.route.routeId), ["SYN202A"], "202B starts there");
  const branches = reaching[1]!.options;
  assert.deepEqual(new Set(branches.map((option) => option.via)), new Set(["합성공항", "합성마을"]));
  assert.ok(branches.every((option) => option.twin === null), "a stop already tells them apart");
});

test("identical variants under two route IDs are numbered, not merged", () => {
  const index = new DestinationSearchIndex(catalog());
  const market = index.places.find((place) => place.name === "합성오일장")!;
  const group = index.routeOptions(market).find((entry) => entry.routeNo === "510")!;
  assert.equal(group.options.length, 2, "both route IDs stay");
  assert.ok(group.options.every((option) => option.via === null));
  const numbered = Object.fromEntries(group.options.map((option) => [option.route.routeId, option.twin]));
  assert.deepEqual(numbered.SYN510A, { ordinal: 1, count: 2 }, "route ID order, not catalog order");
  assert.deepEqual(numbered.SYN510B, { ordinal: 2, count: 2 });
  const loop = index.routeOptions(market).find((entry) => entry.routeNo === "440")!;
  assert.ok(loop.options.every((option) => option.twin === null));
});

test("different route numbers sharing ordered poles remain separate", () => {
  const original = catalog();
  const index = new DestinationSearchIndex({ ...original, routes: [...original.routes, { routeId: "SYN-X", routeNo: "999", topology: "linear", stops: [9, 6, 5] }] });
  const place = index.search("합성오일장")[0]!;
  const options = index.routeOptions(place).flatMap((group) => group.options);
  const shared = options.filter((option) => option.route.routeNo === "510");
  assert.equal(shared.length, 2);
  assert.ok(shared.every((option) => option.otherRouteNumbersWithSameStops.join() === "999"));
  assert.deepEqual(options.find((option) => option.route.routeId === "SYN-X")!.otherRouteNumbersWithSameStops, ["510"]);
  assert.ok(options.filter((option) => option.route.routeNo === "440").every((option) => option.otherRouteNumbersWithSameStops.length === 0));
});

test("a stop visited twice offers each visit with the provider sequence", () => {
  const index = new DestinationSearchIndex(catalog());
  const market = index.places.find((place) => place.name === "합성오일장")!;
  const options = index.routeOptions(market)[0]!.options;
  assert.deepEqual(options.map((option) => option.destinationSequence), [4, 6]);
  assert.deepEqual(options.map((option) => option.boardingCount), [1, 3]);
  const stops = index.routeStops(options[1]!.route);
  assert.equal(stops.find((stop) => stop.sequence === 6)?.name, "합성오일장");
});

test("route numbers sort as riders read them", () => {
  assert.deepEqual(["1100", "202-1", "202", "101", "임시", "36"].sort(compareRouteNumbers), ["36", "101", "202", "202-1", "1100", "임시"]);
});

test("route number search is prefix-only over official numbers", () => {
  const data = catalog();
  assert.deepEqual(searchRouteNumbers(data, "20").map((match) => match.routeNo), ["202", "202-1"]);
  assert.deepEqual(searchRouteNumbers(data, "202").map((match) => match.routeNo), ["202", "202-1"], "exact first");
  assert.deepEqual(searchRouteNumbers(data, "202번").map((match) => match.routeNo), ["202", "202-1"]);
  assert.deepEqual(searchRouteNumbers(data, "시청"), [], "not a number");
  assert.deepEqual(routeVariants(data, "510").map((route) => route.routeId), ["SYN510A", "SYN510B"]);
});

/* --------------------------------------------------- the deployed catalog */

const REAL = JSON.parse(readFileSync(new URL("../../../services/api/data/jeju-transit-catalog.json", import.meta.url), "utf8"));

test("the catalog the API serves decodes and indexes", () => {
  const data = decodeCatalog(REAL);
  const index = new DestinationSearchIndex(data);
  assert.ok(index.places.length > 1_000, `places ${index.places.length}`);
  const top = index.search("제주대학교")[0];
  assert.ok(top && top.name.startsWith("제주대학교"), `top ${top?.name}`);
  // Every option's destination sequence is a real stop of its variant, after the first.
  for (const group of index.routeOptions(top)) {
    for (const option of group.options) {
      const stops = index.routeStops(option.route);
      assert.equal(stops[option.destinationPosition]!.sequence, option.destinationSequence);
      assert.ok(option.destinationPosition >= 1);
    }
  }
});

test("place route counts equal a naive recount on the real catalog", () => {
  const data = decodeCatalog(REAL);
  const index = new DestinationSearchIndex(data);
  for (const place of index.places) {
    const ids = new Set<string>();
    const poles = new Set(place.stopIndexes);
    for (const route of data.routes) if (route.stops.some((stop, position) => position > 0 && poles.has(stop))) ids.add(route.routeId);
    assert.equal(place.routeCount, ids.size, place.name);
  }
});

test("365 keeps every variant of the real catalog", () => {
  const data = decodeCatalog(REAL);
  const variants = routeVariants(data, "365");
  assert.ok(variants.length >= 2);
  assert.ok(variants.some((route) => route.routeId === "JEB405136521"));
});

test("tourist names resolve only to curated official stop names", () => {
  const index = new DestinationSearchIndex(decodeCatalog(REAL));
  const seongsan = touristSearch(index, "Seongsan");
  assert.ok(seongsan.length >= 1);
  assert.ok(seongsan.every((place) => index.places.includes(place)));
  assert.ok(touristSearch(index, "城山").length >= 1, "one Han character is a word");
  assert.deepEqual(touristSearch(index, "s"), [], "one Latin letter is not");
  assert.deepEqual(touristSearch(index, "Atlantis"), []);
});

test("search answers within budget on the real catalog", () => {
  const index = new DestinationSearchIndex(decodeCatalog(REAL));
  const queries = ["제", "제주", "ㅈㅈ", "시청", "공항", "서귀포", "ㅎㄷ", "중문", "함덕", "성산"];
  const started = performance.now();
  for (let round = 0; round < 10; round += 1) for (const query of queries) index.search(query);
  const perQuery = (performance.now() - started) / (queries.length * 10);
  assert.ok(perQuery < 20, `search took ${perQuery.toFixed(2)} ms per query`);
});

test("same-name poles on a loop keep every visit and never scan unrelated variants after indexing", () => {
  const data = catalog();
  data.routes.push({ routeId: "SYNLOOP", routeNo: "440", topology: "repeating",
    stops: [1, 2, 1, 2, 3], sequences: [1, 3, 7, 9, 11] });
  const index = new DestinationSearchIndex(data);
  const place = index.placeByName("합성시청")!;
  const unrelated = data.routes.find(r => r.routeId === "SYN1100")!;
  let visits = 0;
  const stops = unrelated.stops;
  Object.defineProperty(unrelated, "stops", { get() { visits++; return stops; } });
  const options = index.routeOptions(place).flatMap(g => g.options);
  assert.deepEqual(options.filter(o => o.route.routeId === "SYNLOOP").map(o => o.destinationSequence), [3, 7, 9]);
  assert.equal(visits, 0);
});

import { romanKeys } from "../src/rider/core/romanization.ts";
const parity = JSON.parse(readFileSync(new URL("../../../fixtures/journey/stop-search-audit.json", import.meta.url), "utf8"));
test("airport destination poles stay distinct, including the separate entrance", () => {
  const index = new DestinationSearchIndex(decodeCatalog(REAL));
  assert.match(index.search("공항")[0]!.name, /^제주국제공항/);
  for (const query of parity.queries) {
    const places = touristSearch(index, query);
    const numbers = new Set(places.flatMap(p => index.routeOptions(p).map(group => group.routeNo)));
    assert.ok(places.every(p => p.name.startsWith("제주국제공항")));
    assert.equal(numbers.size, 52);
    for (const n of parity.numbers) assert.ok(numbers.has(n));
  }
});
test("Latin name and glossary use the shared cases", () => {
  const index = new DestinationSearchIndex(decodeCatalog(REAL));
  for (const [word, expected] of Object.entries(parity.syllables)) assert.equal(romanKeys(word)[1], expected);
  for (const query of parity.roman) assert.ok(index.search(query).some(p => p.name.includes("제주시청")));
});
