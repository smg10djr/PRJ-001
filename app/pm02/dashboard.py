"""Refresh only the machine-owned section of the PRJ-001 wiki, from trusted main."""
import json
import os
from pathlib import Path
import re
import subprocess
import time

START = "<!-- PM-02 START -->"
END = "<!-- PM-02 END -->"
BOT = "docs(PM-02): refresh dashboard"
INDEX = Path("docs/wiki/index.md")
BASE = "https://github.com/smg10djr/PRJ-001"
ROW = re.compile(r"^(PASS|FAIL)\s+(\S+)\s+\d+\.\d+s\s+(.+)$", re.M)
COUNT = re.compile(r"(\d+) runs, (\d+) assertions, (\d+) failures, (\d+) errors, (\d+) skips")
STATUS = {"success": "성공", "failure": "실패", "cancelled": "취소",
          "timed_out": "시간 초과", "skipped": "생략", "in_progress": "진행 중",
          "queued": "대기", "completed": "종료"}


def api(path, raw=False, pages=False):
    cmd = ["gh", "api", "repos/" + os.environ["GITHUB_REPOSITORY"] + "/" + path]
    if raw:
        # Runner logs contain ANSI. Capture privately and never print raw bytes.
        cmd.append("--allow-escape-sequences")
    if pages:
        cmd.extend(["--paginate", "--slurp"])
    data = subprocess.check_output(cmd).decode("utf-8", "replace")
    if raw:
        return data
    obj = json.loads(data)
    return [item for page in obj for item in page] if pages else obj


def counts(log):
    log = re.sub(r"\x1b\[[0-9;]*m", "", log)
    clean = re.sub(r"^\S+Z +", "", log.replace("\r", ""), flags=re.M)
    rows = ROW.findall(clean)
    check = re.search(r"^CHECK PASS \((\d+) steps", clean, re.M)
    if not check or int(check[1]) != len(rows) or len({r[1] for r in rows}) != len(rows):
        return None
    total = [0] * 5
    for status, suite, summary in rows:
        if status != "PASS":
            return None
        if suite in ("ex007", "invariants") and summary.startswith("PASS "):
            continue
        match = COUNT.fullmatch(summary)
        if not match:
            return None
        total = [a + int(b) for a, b in zip(total, match.groups())]
    return total if total[0] else None


def label(value):
    return STATUS.get(value, value or "미확인")


def summary(run, jobs, logs):
    state = label(run.get("conclusion") or run["status"])
    sha = run["head_sha"]
    link = f"[#{run['run_number']}]({BASE}/actions/runs/{run['id']})"
    head = f"**main CI {state}** {link} · [{sha[:7]}]({BASE}/commit/{sha})"
    parts, totals = [], []
    for name in ("SQLite", "PostgreSQL 16"):
        hits = [j for j in jobs if j["name"] == f"bin/check.rb ({name})"]
        if len(hits) != 1:
            parts.append(name + " 미확인")
            continue
        job = hits[0]
        outcome = job.get("conclusion") or job["status"]
        result = counts(logs.get(job["id"], "")) if outcome == "success" else None
        if result:
            totals.append(result)
        part = f"{name} {label(outcome)}"
        if result:
            part += f" {result[0]:,}건"
        parts.append(part)
    if len(totals) == 2 and run.get("conclusion") == "success":
        runs, _, fail, err, skip = map(sum, zip(*totals))
        head += f" · 총 {runs:,}건 (실패 {fail}, 오류 {err}, 개별 시험 생략 {skip})"
    else:
        head += " · 전체 건수 미확인"
    return head + "\n\n" + " · ".join(parts)


def title(value):
    # Never embed raw user-supplied Markdown, tags or mentions in the wiki.
    return re.sub(r"[^가-힣A-Za-z0-9 .·_()~-]", " ", " ".join(value.split()))[:58].strip()


def block(ci, opened, merged, commits):
    def pr(p):
        return f"[#{p['number']}]({BASE}/pull/{p['number']}) {title(p['title'])}"

    active = " · ".join(map(pr, opened[:3])) or "없음"
    recent = " · ".join(map(pr, merged[:2])) or "없음"
    changes = []
    for c in commits:
        msg = c["commit"]["message"].split("\n")[0]
        if msg == BOT and (c.get("author") or {}).get("login") == "github-actions[bot]":
            continue
        sha = c["sha"]
        changes.append(f"[{sha[:7]}]({BASE}/commit/{sha}) {title(msg)}")
    return "\n".join([START, "### GitHub 자동 집계", "", ci, "",
                      f"- [열린 PR {len(opened)}건]({BASE}/pulls) · {active}",
                      f"- 최근 병합 (최근 갱신 100건 기준) · {recent}",
                      "- main 변경 · " + " · ".join(changes[:2]), "", END])


def replace(text, new):
    if text.count(START) != 1 or text.count(END) != 1 or text.index(START) >= text.index(END):
        raise ValueError("Expected one ordered PM-02 region")
    return text[:text.index(START)] + new + text[text.index(END)+len(END):]


def collect():
    runs = api("actions/workflows/check.yml/runs?branch=main&event=push&per_page=1")
    run = runs["workflow_runs"][0]
    jobs = api(f"actions/runs/{run['id']}/jobs?filter=latest&per_page=100")["jobs"]
    logs = {}
    for job in jobs:
        if job["conclusion"] == "success" and job["name"].startswith("bin/check.rb ("):
            for attempt in range(3):
                try:
                    logs[job["id"]] = api(f"actions/jobs/{job['id']}/logs", raw=True)
                    break
                except subprocess.CalledProcessError:
                    if attempt < 2:
                        time.sleep(4)
    opened = api("pulls?state=open&base=main&sort=updated&per_page=100", pages=True)
    closed = api("pulls?state=closed&base=main&sort=updated&per_page=100")
    merged = sorted((p for p in closed if p["merged_at"]),
                    key=lambda p: p["merged_at"], reverse=True)
    commits = api("commits?sha=main&per_page=30")
    return block(summary(run, jobs, logs), opened, merged, commits)


if __name__ == "__main__":
    old = INDEX.read_text(encoding="utf-8")
    new = replace(old, collect())
    if new != old:
        INDEX.write_text(new, encoding="utf-8")
