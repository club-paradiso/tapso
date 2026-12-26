"""Count local observations. This never promotes a gate or writes evidence."""
import json
import re
import sys
from collections import defaultdict
from datetime import date, datetime
from zoneinfo import ZoneInfo
from pathlib import Path


def summarize(records):
    days = defaultdict(set)
    issues = 0
    for record in records:
        key = record["case"]
        if record["schema"] != "tapso-field-v1" or not re.fullmatch(r"B-(?:[1-9]|1[012])|R-(?:[1-9]|10)", key):
            raise ValueError("unknown field case")
        day = date.fromisoformat(record["day"])
        if day > datetime.now(ZoneInfo("Asia/Seoul")).date() or record["status"] not in {"PASS", "PARTIAL", "FAIL"}:
            raise ValueError("invalid observation")
        events = record["events"]
        times = [item["seconds"] for item in events]
        if sorted(times) != times or any(type(t) is not int or not 0 <= t <= record["durationSeconds"] for t in times):
            raise ValueError("invalid event order")
        labels = [item["event"] for item in events]
        if (record["status"] != "PASS" or not labels or
                any(re.search("오류|따라감|중단", item) for item in labels) or
                (key.startswith("R-") and "승차" not in labels)):
            issues += 1
            continue
        days[key].add(day)
    return {"검토 필요": issues, "R-1 통과 날짜 수": len(days["R-1"]), "R-2 통과 날짜 수": len(days["R-2"]),
            "두 날짜 미만": [k for k in ("R-1", "R-2") if len(days[k]) < 2],
            "주의": "자가 기록 집계입니다. 기기 증거와 안전 문제를 별도로 검토하세요."}


if __name__ == "__main__":
    try:
        print(json.dumps(summarize(json.loads(Path(p).read_text(encoding="utf-8")) for p in sys.argv[1:]),
                         ensure_ascii=False, indent=2))
    except (ValueError, KeyError, TypeError, OSError, AttributeError):
        sys.exit("기록 형식이나 날짜, 파일 경로를 확인하세요.")
