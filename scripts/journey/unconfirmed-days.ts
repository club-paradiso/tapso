import { writeFileSync } from "node:fs";
import { fileStaticTransitData } from "../../services/api/src/staticTransitData.ts";
import { routeTimetableView } from "../../services/api/src/officialTimetable.ts";
const data = fileStaticTransitData();
const catalog = data.catalog(), bundle = data.timetables(), days = data.holidays();
if (!catalog.ok || !bundle.ok || !days.ok) throw Error("Cannot read all source data");
const rows = [["노선번호","구분","요일 미기재 방향","확인할 시간표 번호","기준일"]];
for (const n of new Set(catalog.value.routes.map(r => r.routeNo))) {
  const view = routeTimetableView(bundle.value, days.value, n, "2027-01-04");
  const valid = view.services.filter(s => s.inEffect && s.status === "ok");
  const missing = valid.filter(s => s.applicability === "unstated");
  if (!missing.length) continue;
  rows.push([n, valid.length === missing.length ? "전체" : "일부", [...new Set(missing.map(s=>s.direction))].join(" / "),
    [...new Set(missing.map(s=>s.scheduleId))].join(" / "), view.asOf]);
}
const csv = rows.map(row => row.map(s => '"' + s.replaceAll('"','""') + '"').join(",")).join("\n");
writeFileSync(new URL("../../docs/validation/JEJU_UNCONFIRMED_DAYS.csv", import.meta.url), "\ufeff" + csv + "\n");
console.log(rows.length-1, "numbers");
