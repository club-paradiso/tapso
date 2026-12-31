import { test } from "node:test";
import assert from "node:assert/strict";
import { fileStaticTransitData } from "../../../services/api/src/staticTransitData.ts";
import { routeTimetableView } from "../../../services/api/src/officialTimetable.ts";
import { timetableSummary, nightGuardLines } from "../src/rider/core/schedule.ts";

const data = fileStaticTransitData();
const tables = data.timetables(), days = data.holidays();
if (!tables.ok || !days.ok) throw Error("official data unavailable");
const bundle = tables.value, calendar = days.value;
const view = (n: string, day = "2027-01-04") => JSON.parse(JSON.stringify(routeTimetableView(bundle, calendar, n, day)));

test("published rows stay separate from the late service", () => {
  for (const [n,day] of [["101","2027-01-04"], ["102","2027-01-02"], ["121","2027-01-04"], ["792-1","2027-01-01"], ["792-2","2027-01-01"]] as const) {
    const result = timetableSummary(view(n, day));
    assert.equal(result.kind, "today");
    assert.ok(result.undated.length > 0, n);
    if (n === "121") {
      assert.deepEqual(result.rows.map(r => r.first!.time), ["22:45"]);
      assert.deepEqual(result.undated.map(r => [r.first!.time, r.last!.time]), [["05:05","21:35"],["06:05","22:45"]]);
    }
  }
});
test("no day and conflicting directions have distinct labels", () => {
  assert.equal(timetableSummary(view("201")).kind, "undated");
  for (const n of ["291","500","510"]) assert.ok(timetableSummary(view(n)).withheld.length);
  const entry = {status:"unknown", evidence:"CONFLICTED", direction:"A", claimsOperating:false};
  assert.deepEqual(nightGuardLines({label:"OFFICIAL_DATED", entries:[entry,entry]} as unknown as import("../src/rider/core/schedule.ts").NightGuardWire), [{direction:"A",kind:"uncertain"}]);
});

import { readFileSync } from "node:fs";
import { homeLastBus } from "../src/rider/core/home.ts";
import type { NightGuardWire } from "../src/rider/core/schedule.ts";
const fixtures = JSON.parse(readFileSync(new URL("../../../fixtures/journey/timetable-views-v1.json",import.meta.url),"utf8")).views as {name:string;night:NightGuardWire}[];
const night = (name:string) => structuredClone(fixtures.find(f => f.name === name)!.night);
test("home uses the same published spans as the phone", () => {
  for (const [name,id,home,time,kind] of [
    ["audit-360","136001",39,"21:47","scheduled"], ["audit-360","136001",24,"22:02","scheduled"],
    ["holiday-360","136001",39,"21:52","scheduled"], ["audit-320","132002",65,"20:23","scheduled"],
    ["holiday-320","132002",65,"20:15","scheduled"], ["audit-121","412102",11,"19:15","published"],
    ["audit-101","410151",1,"22:40","scheduled"], ["audit-102","410231",1,"21:25","published"]
  ] as const) {
    const v = night(name), path = {routeId:"JEB405"+id,board:0,home};
    const version = v.entries.find(e => e.last)?.last!.catalogVersion!;
    const read = (key:string) => homeLastBus(v.routeNo,[path],key,v,new Date(v.evaluatedAt));
    assert.deepEqual([read(version)?.time,read(version)?.kind],[time,kind], name);
    assert.equal(read("wrong"),null);
    assert.equal(homeLastBus(v.routeNo,[path],version,v,new Date(v.validUntil!)),null);
    v.entries.forEach(e => { if(e.last) delete e.last.spans; });
    assert.equal(read(version),null);
  }
});
test("synthetic overnight, conflicts and short origins", () => {
  const v = night("audit-360"), e = v.entries[0]!, last = e.last!;
  const path = {routeId:"JEB405136001",board:0,home:39};
  const now = new Date("2027-01-04T00:10:00+09:00");
  v.evaluatedAt = now.toISOString();
  const read = () => homeLastBus("360",[path],last.catalogVersion!,v,now);
  const prev = structuredClone(e);
  prev.serviceDate = "2027-01-03";
  prev.last!.spans = [{...last.spans![1]!,time:"24:30"}];
  v.entries.push(prev);
  assert.equal(read()?.time,"24:30");
  prev.last!.spans![0]!.board = 1;
  assert.equal(read()?.time,"21:47");
  v.entries.push({...e,evidence:"CONFLICTED"});
  assert.equal(read(),null);
});
