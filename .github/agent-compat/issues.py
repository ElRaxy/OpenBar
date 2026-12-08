#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-or-later
"""Reports the nightly agent check (#407) on GitHub issues.

One open issue per agent, labelled `agent-compat`, carries everything the
check has to say about it:

- a check that fails opens the issue (agent, version, the step that failed,
  the end of its log), or comments on the one already open;
- a check that fails again comments again, never a second issue;
- a check that passes after failing says so, so the issue can be closed;
- a release newer than the verified version gets one note per version, with
  the changelog link and the lines that mention hooks, plugins, extensions,
  permissions or approvals. An agent CI can't run says it needs a manual check.

The issue's body keeps a hidden state line (what failed, which versions were
noted) that the next run reads. `plan()` decides; `apply()` talks to GitHub.

    python3 issues.py --versions versions.json --results results/ [--dry-run]

Needs GITHUB_TOKEN with issues: write, and GITHUB_REPOSITORY.
"""
from __future__ import annotations

import argparse
import json
import os
import re
import sys
import urllib.error
import urllib.request
from pathlib import Path

LABEL = "agent-compat"
LABEL_COLOR = "d93f0b"
LABEL_TEXT = "The nightly agent check found something (#407)"
STATE = re.compile(r"<!-- agent-compat-state (\{.*?\}) -->")
LOG_LINES = 40
MAX_CHANGELOG_LINES = 25  # versions.MAX_LINES


def marker(agent_id: str) -> str:
    return f"<!-- agent-compat:{agent_id} -->"


def title(name: str) -> str:
    return f"Agent check: {name}"


def read_state(body: str | None) -> dict:
    match = STATE.search(body or "")
    if not match:
        return {"failing": None, "noted": []}
    try:
        state = json.loads(match.group(1))
    except ValueError:
        return {"failing": None, "noted": []}
    # A person may edit the line: anything of the wrong kind is read as unset.
    if not isinstance(state, dict):
        return {"failing": None, "noted": []}
    if not isinstance(state.get("failing"), (str, type(None))):
        state["failing"] = None
    noted = state.get("noted")
    state["noted"] = [str(v) for v in noted] if isinstance(noted, list) else []
    if not isinstance(state.get("lookup"), (str, type(None))):
        state["lookup"] = None
    return state


def write_state(body: str, state: dict) -> str:
    line = f"<!-- agent-compat-state {json.dumps(state, sort_keys=True)} -->"
    if STATE.search(body):
        return STATE.sub(lambda _: line, body, count=1)
    return body.rstrip() + "\n\n" + line + "\n"


# MARK: What to say


# Colours and cursor moves from an agent's terminal output, which an issue
# would show as `^[[0m`.
# An OSC title ends at BEL, ESC \\ or the line's end, so one left open
# doesn't swallow the lines after it.
TERMINAL_CODES = re.compile(r"\x1b(?:\[[0-?]*[ -/]*[@-~]|\][^\x07\x1b\n]*(?:\x07|\x1b\\)?|[ -/]*[0-~])")


def tail(log: str | None, lines: int = LOG_LINES) -> str:
    plain = TERMINAL_CODES.sub("", log or "").replace("\r\n", "\n")
    text = "\n".join(plain.rstrip().splitlines()[-lines:])
    # A fence inside the log would end ours early.
    return text.replace("```", "``​`")


def failure_text(agent: dict, result: dict, run_url: str | None, again: bool) -> str:
    step = result["failed"]
    head = "Still failing" if again else "The nightly check failed"
    lines = [
        f"**{head}** for {agent['name']} {result.get('version') or '(version unknown)'}, "
        f"at the step **{step['step']}**.",
    ]
    if step.get("detail"):
        lines.append("")
        lines.append(step["detail"])
    lines += ["", "<details><summary>End of the log</summary>", "", "```", tail(step.get("log")), "```",
              "", "</details>"]
    if run_url:
        lines += ["", f"Run: {run_url}"]
    return "\n".join(lines)


def passing_text(agent: dict, result: dict, run_url: str | None) -> str:
    text = (f"**Passing again** on {agent['name']} {result.get('version') or ''}".rstrip()
            + ". Every check that failed now passes, so this issue can be closed once nothing else in it is open.")
    if run_url:
        text += f"\n\nRun: {run_url}"
    return text


def version_text(agent: dict, version: dict, checked: bool, run_url: str | None) -> str:
    verified = version.get("verified") or "none on record"
    lines = [f"**New release:** {agent['name']} {version['latest']} (verified: {verified})."]
    if version.get("changelog"):
        lines.append(f"Changelog: {version['changelog']}")
    if version.get("lines"):
        cut = " (the first ones)" if len(version["lines"]) >= MAX_CHANGELOG_LINES else ""
        lines += ["", f"Lines that mention hooks, plugins, extensions, permissions or approvals{cut}:", ""]
        lines += [f"- {line}" for line in version["lines"]]
    else:
        lines += ["", "No changelog line mentions hooks, plugins, extensions, permissions or approvals "
                      "(or the changelog can't be read by machine; the link above has it all)."]
    lines.append("")
    if checked:
        lines.append("The automatic checks ran on this version; see above for their result. Once someone "
                     "has read the changelog, bump `verified` for this agent in `docs/agent-compat.json`.")
    else:
        lines.append("CI can't run this agent, so this version **needs a manual check** with Openbar. "
                     "After it, bump `verified` for this agent in `docs/agent-compat.json`.")
    if run_url:
        lines += ["", f"Run: {run_url}"]
    return "\n".join(lines)


def lookup_text(agent: dict, version: dict, run_url: str | None) -> str:
    text = (f"**The version lookup failed** for {agent['name']}, so new releases go unnoticed until it is "
            f"fixed: {version['error']}\n\nWhere its releases are published moved, most likely: update "
            f"`source` for `{agent['id']}` in `docs/agent-compat.json`.")
    if run_url:
        text += f"\n\nRun: {run_url}"
    return text


def opening_body(agent: dict) -> str:
    return (f"{marker(agent['id'])}\n"
            f"The nightly agent check (`.github/workflows/agent-compat.yml`, #407) tracks **{agent['name']}** "
            f"here. It comments when a check fails or passes again and when a new release is out. "
            f"How to read it and how to bump the verified version: `docs/agent-compat.md`.\n")


# MARK: Deciding


def plan(agent: dict, version: dict | None, result: dict | None, issue: dict | None,
         run_url: str | None = None, planned: bool = False, closed: dict | None = None) -> list[dict]:
    """The actions for one agent: open, comment, update the state. `issue`
    is the open one ({number, body}) or None; `result` the level 2/3 checks,
    None when none ran (a level 1 agent, or a filtered run). `planned`: its
    checks were meant to run tonight; without their result (Openbar's build
    failed), a new release waits to be noted beside them the next night."""
    state = read_state(issue["body"]) if issue else {"failing": None, "noted": []}
    # Releases noted in the agent's last closed issue aren't noted again
    # just because someone closed it before bumping `verified`.
    if issue is None and closed:
        state["noted"] = read_state(closed.get("body"))["noted"]
    before = json.dumps(state, sort_keys=True)
    notes: list[str] = []
    failed = result.get("failed") if result else None
    if failed:
        notes.append(failure_text(agent, result, run_url, again=bool(state["failing"])))
        state["failing"] = failed["step"]
    elif result is not None and state["failing"]:
        notes.append(passing_text(agent, result, run_url))
        state["failing"] = None
    waits = planned and result is None
    if version and version.get("latest") and version.get("newer") is not False \
            and version["latest"] not in state["noted"] and not waits:
        notes.append(version_text(agent, version, checked=agent.get("level", 1) >= 2, run_url=run_url))
        state["noted"] = sorted(set(state["noted"]) | {version["latest"]})
    # A source that moved leaves the agent unwatched: said once, and once
    # more when the lookup works again. A network hiccup is not reported.
    if version and version.get("broken") and not state.get("lookup"):
        notes.append(lookup_text(agent, version, run_url))
        state["lookup"] = version["error"]
    elif version and version.get("latest") and state.get("lookup"):
        notes.append(f"**The version lookup works again** for {agent['name']}: {version['latest']}.")
        state["lookup"] = None
    actions: list[dict] = []
    if not notes:
        return actions
    if issue is None:
        body = opening_body(agent) + "\n" + "\n\n---\n\n".join(notes)
        actions.append({"do": "open", "title": title(agent["name"]), "body": write_state(body, state)})
        return actions
    for note in notes:
        actions.append({"do": "comment", "number": issue["number"], "body": note})
    if json.dumps(state, sort_keys=True) != before:
        actions.append({"do": "state", "number": issue["number"], "body": write_state(issue["body"], state)})
    return actions


# MARK: GitHub


class GitHub:
    def __init__(self, repo: str, token: str, api: str = "https://api.github.com"):
        self.repo, self.token, self.api = repo, token, api.rstrip("/")

    def call(self, method: str, path: str, data=None):
        url = path if path.startswith("http") else f"{self.api}/repos/{self.repo}{path}"
        raw = json.dumps(data).encode() if data is not None else None
        request = urllib.request.Request(url, data=raw, method=method, headers={
            "Accept": "application/vnd.github+json", "Authorization": f"Bearer {self.token}",
            "User-Agent": "openbar-agent-compat", "X-GitHub-Api-Version": "2022-11-28",
            **({"Content-Type": "application/json"} if raw else {}),
        })
        with urllib.request.urlopen(request, timeout=30) as response:
            body = response.read()
        return json.loads(body) if body else None

    def ensure_label(self):
        try:
            self.call("GET", f"/labels/{LABEL}")
        except urllib.error.HTTPError as e:
            if e.code != 404:
                raise
            self.call("POST", "/labels", {"name": LABEL, "color": LABEL_COLOR, "description": LABEL_TEXT})

    def open_issues(self) -> dict:
        """The open agent-compat issues by agent id, read from their marker."""
        found: dict = {}
        page = 1
        while True:
            items = self.call("GET", f"/issues?labels={LABEL}&state=open&per_page=100&page={page}")
            for item in items:
                if "pull_request" in item:
                    continue
                match = re.search(r"<!-- agent-compat:([a-z0-9-]+) -->", item.get("body") or "")
                if match and match.group(1) not in found:
                    found[match.group(1)] = {"number": item["number"], "body": item.get("body") or ""}
            if len(items) < 100:
                return found
            page += 1

    def closed_issues(self) -> dict:
        """The most recently closed agent-compat issue of each agent."""
        found: dict = {}
        items = self.call("GET", f"/issues?labels={LABEL}&state=closed&sort=updated&direction=desc&per_page=100")
        for item in items or []:
            if "pull_request" in item:
                continue
            match = re.search(r"<!-- agent-compat:([a-z0-9-]+) -->", item.get("body") or "")
            if match and match.group(1) not in found:
                found[match.group(1)] = {"number": item["number"], "body": item.get("body") or ""}
        return found

    def apply(self, action: dict):
        if action["do"] == "open":
            made = self.call("POST", "/issues", {"title": action["title"], "body": action["body"], "labels": [LABEL]})
            return made["number"]
        if action["do"] == "comment":
            self.call("POST", f"/issues/{action['number']}/comments", {"body": action["body"]})
            return action["number"]
        if action["do"] == "state":
            self.call("PATCH", f"/issues/{action['number']}", {"body": action["body"]})
            return action["number"]
        raise ValueError(action["do"])


def load_results(folder: Path | None) -> dict:
    """The level 2/3 results by agent id, from the matrix jobs' files."""
    results: dict = {}
    if not folder or not folder.exists():
        return results
    for file in sorted(folder.rglob("*.json")):
        try:
            data = json.loads(file.read_text(encoding="utf-8"))
        except ValueError:
            continue
        if isinstance(data, dict) and "id" in data and "steps" in data:
            results[data["id"]] = data
    return results


def missing_result(agent_id: str) -> dict:
    """A check whose job ended before it wrote its result (an install that
    hung past the job's time, a runner that went away)."""
    step = {"step": "job", "ok": False, "log": "",
            "detail": "The check's job ended before it wrote a result; its log in the run says why."}
    return {"id": agent_id, "version": None, "steps": [step], "failed": step}


def main(argv=None) -> int:
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument("--registry", default=str(Path(__file__).resolve().parents[2] / "docs" / "agent-compat.json"))
    parser.add_argument("--versions", help="versions.py's output")
    parser.add_argument("--results", help="folder of check.py's outputs")
    parser.add_argument("--agents", default="", help="comma-separated ids; all when empty")
    parser.add_argument("--expected", default="", help="ids whose level 2/3 check should have a result")
    parser.add_argument("--planned", default="", help="ids whose level 2/3 check was meant to run")
    parser.add_argument("--run-url", default=None)
    parser.add_argument("--dry-run", action="store_true")
    args = parser.parse_args(argv)
    registry = json.loads(Path(args.registry).read_text(encoding="utf-8"))
    versions = {v["id"]: v for v in json.loads(Path(args.versions).read_text())} if args.versions else {}
    results = load_results(Path(args.results) if args.results else None)
    wanted = {a for a in args.agents.split(",") if a.strip()}
    planned = {a.strip() for a in args.planned.split(",") if a.strip()}
    for agent_id in (a.strip() for a in args.expected.split(",") if a.strip()):
        results.setdefault(agent_id, missing_result(agent_id))
    github = None
    issues: dict = {}
    closed: dict = {}
    if not args.dry_run:
        github = GitHub(os.environ["GITHUB_REPOSITORY"], os.environ["GITHUB_TOKEN"])
        github.ensure_label()
        issues = github.open_issues()
        closed = github.closed_issues()
    failures = 0
    for agent in registry["agents"]:
        if wanted and agent["id"] not in wanted:
            continue
        result = results.get(agent["id"])
        failures += bool(result and result.get("failed"))
        for action in plan(agent, versions.get(agent["id"]), result, issues.get(agent["id"]), args.run_url,
                           planned=agent["id"] in planned, closed=closed.get(agent["id"])):
            summary = action["do"] + (f" #{action['number']}" if "number" in action else f" \"{action['title']}\"")
            print(f"{agent['id']}: {summary}", flush=True)
            if github:
                github.apply(action)
    print(f"{failures} agent(s) failing", flush=True)
    return 0


if __name__ == "__main__":
    sys.exit(main())
