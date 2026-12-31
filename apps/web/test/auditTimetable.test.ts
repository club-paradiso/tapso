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
