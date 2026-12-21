#!/usr/bin/env python3
"""Send CI pipeline telemetry to New Relic as OTLP traces (stdlib only).

One trace per pipeline run: a root span for the run, a child span per job and
a grandchild per step. Attributes follow the OTel CICD semantic conventions
plus tenant.id, so New Relic can chart duration, queue time, success rate,
deploy frequency and lead time per tenant (see ../newrelic/dashboards.tf).

  --github   last step of a GitHub Actions workflow: reads this run's jobs from
             the GitHub API (GITHUB_TOKEN, GITHUB_REPOSITORY, GITHUB_RUN_ID).
  --demo N   sends N synthetic runs per tenant from the last 2 hours.

Env: NEW_RELIC_LICENSE_KEY (skips quietly if unset, so CI never breaks),
NEW_RELIC_REGION (EU|US, default EU), TENANT (default: repository name).
"""
import argparse
import json
import os
import random
import secrets
import sys
import time
import urllib.request
from datetime import datetime

ENDPOINTS = {"EU": "https://otlp.eu01.nr-data.net", "US": "https://otlp.nr-data.net"}


def ns(iso):
    return int(datetime.fromisoformat(iso.replace("Z", "+00:00")).timestamp() * 1e9)


def iso(epoch_s):
    return datetime.fromtimestamp(epoch_s).astimezone().isoformat()


def attrs(d):
    out = []
    for k, v in d.items():
        if v is None:
            continue
        if isinstance(v, bool):
            val = {"boolValue": v}
        elif isinstance(v, int):
            val = {"intValue": str(v)}
        elif isinstance(v, float):
            val = {"doubleValue": v}
        else:
            val = {"stringValue": str(v)}
        out.append({"key": k, "value": val})
    return out


def span(trace_id, name, start, end, result, extra, parent=None):
    s = {
        "traceId": trace_id,
        "spanId": secrets.token_hex(8),
        "name": name,
        "kind": 1,  # internal
        "startTimeUnixNano": str(start),
        "endTimeUnixNano": str(end),
        "attributes": attrs({"cicd.pipeline.task.run.result": result, **extra}),
        "status": {"code": 2 if result == "failure" else 1},
    }
    if parent:
        s["parentSpanId"] = parent["spanId"]
    return s


def run_to_spans(run, jobs):
    """run: {name, id, branch, event, started, commit_ts}; jobs: GitHub job dicts."""
    trace_id = secrets.token_hex(16)
    done = [j for j in jobs if j.get("completed_at") and j.get("started_at")]
    if not done:
        return []
    end = max(ns(j["completed_at"]) for j in done)
    results = {j["conclusion"] for j in done}
    result = "failure" if "failure" in results else "cancelled" if "cancelled" in results else "success"
    deployed = any(j["name"].startswith("deploy") and j["conclusion"] == "success" for j in done)
    root = span(trace_id, f"pipeline {run['name']}", ns(run["started"]), end, result, {
        "cicd.pipeline.name": run["name"],
        "cicd.pipeline.run.id": str(run["id"]),
        "cicd.pipeline.result": result,
        "cicd.pipeline.trigger": run["event"],
        "vcs.ref.head.name": run["branch"],
        "pipeline.deployed": deployed,
        # DORA lead time for changes: commit -> pipeline finished.
        "pipeline.lead_time_s": (end - ns(run["commit_ts"])) / 1e9 if run.get("commit_ts") else None,
    })
    spans = [root]
    for j in done:
        js = span(trace_id, f"job {j['name']}", ns(j["started_at"]), ns(j["completed_at"]), j["conclusion"], {
            "cicd.pipeline.name": run["name"],
            "cicd.pipeline.task.name": j["name"],
            "cicd.pipeline.task.queue_time_s": (ns(j["started_at"]) - ns(j["created_at"])) / 1e9,
        }, root)
        spans.append(js)
        for st in j.get("steps") or []:
            if st.get("started_at") and st.get("completed_at") and st.get("conclusion") != "skipped":
                spans.append(span(trace_id, f"step {st['name']}", ns(st["started_at"]), ns(st["completed_at"]),
                                  st["conclusion"], {"cicd.pipeline.task.name": j["name"]}, js))
    return spans


def github_run():
    repo, run_id, token = os.environ["GITHUB_REPOSITORY"], os.environ["GITHUB_RUN_ID"], os.environ["GITHUB_TOKEN"]

    def get(path):
        req = urllib.request.Request(f"https://api.github.com/repos/{repo}/actions/runs/{run_id}{path}",
                                     headers={"Authorization": f"Bearer {token}", "Accept": "application/vnd.github+json"})
        with urllib.request.urlopen(req, timeout=30) as r:
            return json.load(r)

    r = get("")
    jobs = get("/jobs?per_page=100")["jobs"]
    run = {"name": r["name"], "id": r["id"], "branch": r["head_branch"], "event": r["event"],
           "started": r["run_started_at"], "commit_ts": (r.get("head_commit") or {}).get("timestamp")}
    return repo.split("/")[-1], run, jobs


def demo_runs(n):
    """Synthetic runs shaped like tenant-app-ci.yml; team-search fails more often."""
    fail_rate = {"team-booking": 0.05, "team-search": 0.25, "team-payments": 0.02}
    out = []
    for tenant, p_fail in fail_rate.items():
        for i in range(n):
            t = started = time.time() - random.uniform(600, 7200)
            jobs, failed = [], False
            for name, lo, hi in [("build", 60, 240), ("scan", 30, 90), ("deploy-dev", 20, 60)]:
                if failed:
                    break  # later jobs are skipped after a failure
                created = t
                start = t = t + random.uniform(2, 30)  # queue time
                t += random.uniform(lo, hi)
                failed = random.random() < p_fail
                jobs.append({"name": name, "conclusion": "failure" if failed else "success",
                             "created_at": iso(created), "started_at": iso(start), "completed_at": iso(t)})
            run = {"name": "ci", "id": f"demo-{tenant}-{i}", "branch": "main", "event": "push",
                   "started": iso(started), "commit_ts": iso(started - random.uniform(600, 6 * 3600))}
            out.append((tenant, f"{tenant}-orders-api", run, jobs))
    return out


def send(tenant, repo, spans, key, region):
    body = {"resourceSpans": [{
        "resource": {"attributes": attrs({
            "service.name": "ci-pipelines", "tenant.id": tenant, "vcs.repository.name": repo,
            "cicd.system": "github-actions"})},
        "scopeSpans": [{"scope": {"name": "hrs.pipeline-reporter"}, "spans": spans}],
    }]}
    req = urllib.request.Request(f"{ENDPOINTS[region]}/v1/traces", data=json.dumps(body).encode(), method="POST",
                                 headers={"api-key": key, "Content-Type": "application/json"})
    with urllib.request.urlopen(req, timeout=30) as r:
        return r.status


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    mode = ap.add_mutually_exclusive_group(required=True)
    mode.add_argument("--github", action="store_true")
    mode.add_argument("--demo", type=int, metavar="N")
    args = ap.parse_args()

    key = os.getenv("NEW_RELIC_LICENSE_KEY")
    if not key:
        print("NEW_RELIC_LICENSE_KEY not set, skipping pipeline telemetry")
        return
    region = os.getenv("NEW_RELIC_REGION", "EU").upper()

    if args.github:
        repo, run, jobs = github_run()
        batches = [(os.getenv("TENANT") or repo, repo, run, jobs)]
    else:
        batches = demo_runs(args.demo)

    sent = 0
    for tenant, repo, run, jobs in batches:
        spans = run_to_spans(run, jobs)
        if spans:
            send(tenant, repo, spans, key, region)
            sent += len(spans)
    print(f"sent {sent} spans for {len(batches)} pipeline run(s) to New Relic {region}")


if __name__ == "__main__":
    try:
        main()
    except Exception as e:  # telemetry must never fail the pipeline
        print(f"pipeline telemetry failed: {e}", file=sys.stderr)
