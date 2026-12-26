import unittest
from field_summary import summarize


def synthetic(case, day, status="PASS"):
    return {"schema": "tapso-field-v1", "case": case, "day": f"2025-01-{day:02}", "status": status,
            "durationSeconds": 90, "events": [{"seconds": 1, "event": "승차"}]}


class FieldSummaryTests(unittest.TestCase):
    def test_days_are_distinct_per_case(self):
        data = [synthetic("R-1", 1), synthetic("R-1", 1), synthetic("R-2", 2), synthetic("R-2", 3)]
        self.assertEqual(summarize(data)["두 날짜 미만"], ["R-1"])
        self.assertEqual(summarize(data + [synthetic("R-1", 2)])["두 날짜 미만"], [])

    def test_no_pass_from_failure_or_missing_boarding(self):
        missing = synthetic("R-1", 2)
        missing["events"] = []
        wrong = synthetic("R-1", 3)
        wrong["events"].append({"event": "알림 오류", "seconds": 20})
        summary = summarize([missing, wrong, synthetic("R-1", 1, "FAIL"), synthetic("R-1", 4, "PARTIAL")])
        self.assertEqual(summary["검토 필요"], 4)
        self.assertEqual(summary["R-1 통과 날짜 수"], 0)

    def test_rejects_impossible_events(self):
        data = synthetic("R-2", 4)
        data["events"][0]["seconds"] = 95
        with self.assertRaises(ValueError):
            summarize([data])
