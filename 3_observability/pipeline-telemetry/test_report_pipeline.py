# Self-check for report_pipeline.run_to_spans. Run: python test_report_pipeline.py
from report_pipeline import run_to_spans

run = {"name": "ci", "id": 1, "branch": "main", "event": "push",
       "started": "2026-12-21T10:00:00Z", "commit_ts": "2026-12-21T09:00:00Z"}
jobs = [
    {"name": "build", "conclusion": "success", "created_at": "2026-12-21T10:00:00Z",
     "started_at": "2026-12-21T10:00:10Z", "completed_at": "2026-12-21T10:02:00Z",
     "steps": [{"name": "docker build", "conclusion": "success",
                "started_at": "2026-12-21T10:00:15Z", "completed_at": "2026-12-21T10:01:50Z"}]},
    {"name": "deploy-dev", "conclusion": "failure", "created_at": "2026-12-21T10:02:00Z",
     "started_at": "2026-12-21T10:02:05Z", "completed_at": "2026-12-21T10:03:00Z", "steps": []},
    {"name": "not-finished", "conclusion": None, "created_at": "2026-12-21T10:03:00Z",
     "started_at": None, "completed_at": None},
]

spans = run_to_spans(run, jobs)
root, build, step, deploy = spans
a = lambda s: {x["key"]: next(iter(x["value"].values())) for x in s["attributes"]}

assert len(spans) == 4, "unfinished job must be skipped"
assert a(root)["cicd.pipeline.result"] == "failure" and root["status"]["code"] == 2
assert a(root)["pipeline.deployed"] is False, "failed deploy is not a deployment"
assert a(root)["pipeline.lead_time_s"] == 3780.0  # 09:00 commit -> 10:03 end
assert a(build)["cicd.pipeline.task.queue_time_s"] == 10.0
assert build["parentSpanId"] == root["spanId"] and step["parentSpanId"] == build["spanId"]
assert len({s["traceId"] for s in spans}) == 1
print("ok")
