import { test } from "node:test";
import assert from "node:assert/strict";
import { fileStaticTransitData } from "../src/staticTransitData.ts";
import { routeTimetableView } from "../src/officialTimetable.ts";
import { nightGuardView } from "../src/nightGuard.ts";
const data = fileStaticTransitData();
const bundle = data.timetables().value;
const calendar = data.holidays().value;

for (const [route, day, to, end, time] of [
  ["360","04","제주대","제주대병원","21:47"],
  ["360","01","제주대","제주대","21:52"],
  ["320","04","수산(하귀)","하귀하나로","20:23"],
  ["320","01","수산(하귀)","하귀하나로","20:15"],
  ["121","02","공항","제주터미널","19:15"],
]) test(route + " Jan " + day + " destination coverage", () => {
  const date = "2027-01-" + day;
  const view = routeTimetableView(bundle, calendar, route, date);
  const row = view.services.find(s => s.direction.endsWith(to) && s.applicability !== "does_not_apply");
  assert.equal(row.last.to, end);
  assert.equal(row.last.through.time, time);
  const guard = nightGuardView(bundle, calendar, route, new Date(date+"T18:00:45+09:00"));
  const last = guard.entries.find(s => s.direction === row.direction).last;
  assert.equal(last.to, end);
  assert.equal(last.through.time, time);
  assert.equal(last.reach.points.at(last.reach.terminal), to);
});

test("only witnessed spans may serve a saved trip", () => {
  const catalog = data.catalog().value;
  for (const [n, day, home, expected] of [["360","04","제주대학교[남]","21:47"], ["360","04","제주시청(아라방면)","22:02"],
    ["320","04","수산회차지[남]","20:23"], ["320","01","수산회차지[남]","20:15"]]) {
    const guard = nightGuardView(bundle,calendar,n,new Date("2027-01-"+day+"T18:00:00+09:00"),{catalog});
    const times = guard.entries.flatMap(e => e.last?.spans ?? []).flatMap(s => {
      const route = catalog.routes.find(r => r.routeId === s.routeId);
      const target = route.stops.findIndex(i => catalog.stops[i].name === home);
      return s.board <= 0 && target > 0 && s.alight >= target && /^(부영아파트|삼화초등학교)/.test(route.start) ? [s.time] : [];
    });
    assert.equal(times.sort().at(-1), expected, n+home);
  }
});

test("a run starting downstream cannot cover the origin, a gap is not a turn", async () => {
  const { tripReach } = await import("../src/officialTimetable.ts");
  const reach = tripReach({direction:"A→C", timepoints:["A","B","C"]}, [
    {firstTime:"20:00",times:["20:00",null,"20:30"]},
    {firstTime:"21:00",times:[null,"21:00","21:10"]},
    {firstTime:"22:00",times:["22:00","22:10","22:20"],conditionalEnd:true},
    {firstTime:"23:00",times:[null,"23:10","23:20"],startsAt:{place:"outside",time:"23:00"}}
  ]).reach;
  assert.deepEqual(reach.runs.map(r => [r.time,r.start,r.end]), [["21:00",1,2],["20:00",0,2]]);
  assert.equal(reach.lastByPoint[0].time, "20:00");
});

test("airport extras reach the named interchange and do not extend to the main terminus", () => {
  const catalog = data.catalog().value;
  for (const [route,id,start,end,time] of [
    ["101","JEB405410151",0,19,"22:40"], ["102","JEB405410231",1,11,"22:40"],
    ["121","JEB405412151",0,11,"22:45"]
  ]) {
    const entries = nightGuardView(bundle,calendar,route,new Date("2027-01-04T18:00:00+09:00"),{catalog}).entries;
    const extra = entries.find(e=>e.evidence === "OFFICIAL_DATED").last;
    assert.ok(extra.spans.some(s=>s.routeId === id && s.board === start && s.alight === end && s.time === time),route);
    if (route === "101") assert.ok(extra.spans.every(s => s.alight < 22));
  }
});

test("synthetic replacement endings cannot overrule contradictory ordered evidence", async () => {
  const { rideSpans } = await import("../src/nightGuard.ts");
  const catalog = {routes:[{routeId:"SYN",routeNo:"900",topology:"linear",stops:[0,1,2,3]}],
    stops:["A","B","C","D"].map(name => ({name}))};
  const base = {time:"21:50",start:0,end:2,from:"A",to:"B"};
  const proof = {points:["A","B","C","D"],terminal:3,runs:[base]};
  assert.deepEqual(rideSpans(catalog,"900",proof),[]);
  const repeated = {...proof,points:["A","B","B","D"],runs:[{...base,end:3,to:"B"}]};
  assert.deepEqual(rideSpans(catalog,"900",repeated),[]);
});
