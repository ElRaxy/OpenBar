#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-or-later
"""Reports the nightly agent check (#407) on GitHub issues.

Issues labelled `agent-compat`: at most one open per agent, for what needs a
person, and one shared issue for the new releases whose checks passed:

- a check that fails opens the issue (agent, version, the step that failed,
  the end of its log), or comments on the one already open;
- a check that fails again comments again, never a second issue;
- a check that passes after failing says so, so the issue can be closed;
- a release newer than the verified version that CI can't run gets one note
  per version in the agent's issue, with the changelog link and the lines that
  mention hooks, plugins, extensions, permissions or approvals: it needs a
  manual check;
- a release whose level 2/3 checks passed is no reason for an issue of its
  own: it goes to the one `Agent check: new releases` issue, one comment a
  night for every such release, so the changelog lines are still read.

The issues' bodies keep a hidden state line (what failed, which versions were
noted) that the next run reads. `plan()` and `plan_releases()` decide;
`apply()` talks to GitHub.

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

sys.path.insert(0, str(Path(__file__).resolve().parent))
import versions as version_math  # noqa: E402

LABEL = "agent-compat"
LABEL_COLOR = "d93f0b"
LABEL_TEXT = "The nightly agent check found something (#407)"
STATE = re.compile(r"<!-- agent-compat-state (\{.*?\}) -->")
RELEASES = "releases"  # the marker id of the new-releases issue; no agent has it
RELEASES_STATE = re.compile(r"<!-- agent-compat-releases (\{.*?\}) -->")
LOG_LINES = 40
MAX_CHANGELOG_LINES = 25  # versions.MAX_LINES
# GitHub refuses an issue body or comment over 65,536 characters; the releases
# issue's note lists every agent of the night, so it keeps under this.
MAX_NOTE = 60000
# The releases issue's state keeps this many versions per agent: enough to not
# list one twice, small enough that the body never outgrows GitHub's limit.
KEEP_NOTED = 3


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


def read_releases_state(body: str | None) -> dict:
    """The releases issue's state: the versions noted, by agent id."""
    match = RELEASES_STATE.search(body or "")
    try:
        state = json.loads(match.group(1)) if match else {}
    except ValueError:
        state = {}
    noted = state.get("noted") if isinstance(state, dict) else None
    if not isinstance(noted, dict):
        return {"noted": {}}
    return {"noted": {str(k): [str(v) for v in vs] for k, vs in noted.items() if isinstance(vs, list)}}


def write_releases_state(body: str, state: dict) -> str:
    line = f"<!-- agent-compat-releases {json.dumps(state, sort_keys=True)} -->"
    if RELEASES_STATE.search(body):
        return RELEASES_STATE.sub(lambda _: line, body, count=1)
    return body.rstrip() + "\n\n" + line + "\n"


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
        lines.append("The automatic checks run on this agent; see above or the run for their result. Once someone "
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


def release_text(agent: dict, version: dict, most: int = MAX_CHANGELOG_LINES) -> str:
    """One agent's entry in the night's comment on the releases issue, with
    at most `most` of its changelog lines."""
    verified = version.get("verified") or "none on record"
    head = f"### {agent['name']} {version['latest']} (verified: {verified})"
    lines = [head]
    if version.get("changelog"):
        lines.append(f"Changelog: {version['changelog']}")
    found = version.get("lines") or []
    if found and most:
        cut = " (the first ones)" if len(found) > most or len(found) >= MAX_CHANGELOG_LINES else ""
        lines += ["", f"<details><summary>{min(len(found), most)} line(s) that mention hooks, plugins, "
                      f"extensions, permissions or approvals{cut}</summary>", ""]
        lines += [f"- {line}" for line in found[:most]]
        lines += ["", "</details>"]
    elif found:
        lines.append(f"{len(found)} changelog line(s) mention hooks, plugins, extensions, permissions or "
                     "approvals; the changelog has them.")
    else:
        lines.append("No changelog line mentions hooks, plugins, extensions, permissions or approvals.")
    return "\n".join(lines)


def releases_note(entries: list[tuple[dict, dict]], run_url: str | None) -> str:
    lines = ["**New releases that passed the nightly checks.** Nothing to fix; read the lines about hooks, "
             "plugins or permissions in case a change the checks can't see is coming, and bump `verified` "
             "in `docs/agent-compat.json` now and then so the changelog lines start from there.", ""]
    tail = ["", f"Run: {run_url}"] if run_url else []
    # Fewer changelog lines per agent until the note fits in one comment.
    for most in (MAX_CHANGELOG_LINES, 10, 5, 2, 0):
        text = "\n".join(lines + ["\n\n".join(release_text(a, v, most) for a, v in entries)] + tail)
        if len(text) <= MAX_NOTE:
            break
    return text


def releases_body() -> str:
    return (f"{marker(RELEASES)}\n"
            "The nightly agent check (`.github/workflows/agent-compat.yml`, #407) lists here the new releases "
            "of the agents CI checks whose checks passed: one comment a night, only when there is one. A failed "
            "check, or a release CI can't check, gets an issue of the agent's own. Close this one whenever "
            "you've read it: the next notes still come here, as comments. How to read it: "
            "`docs/agent-compat.md`.\n")


def opening_body(agent: dict) -> str:
    return (f"{marker(agent['id'])}\n"
            f"The nightly agent check (`.github/workflows/agent-compat.yml`, #407) tracks **{agent['name']}** "
            f"here. It comments when a check fails or passes again and when a new release needs a person. "
            f"How to read it and how to bump the verified version: `docs/agent-compat.md`.\n")


# MARK: Deciding


def passed(agent: dict, result: dict | None, version: dict | None = None) -> bool:
    """CI ran this agent's checks tonight on its latest release and they all
    passed: a new release of it is news, not a task. A check that installed
    another version than the lookup found (a release out in between) didn't
    check this one."""
    if agent.get("level", 1) < 2 or result is None or result.get("failed"):
        return False
    tested = version_math.parse(str(result.get("version") or ""))
    latest = version_math.parse(str((version or {}).get("latest") or ""))
    return tested is None or latest is None or tested == latest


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
            and version["latest"] not in state["noted"] and not waits and not passed(agent, result, version):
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


def plan_releases(entries: list[tuple[dict, dict | None, dict | None, list[str]]], issue: dict | None,
                  run_url: str | None = None, closed: dict | None = None) -> list[dict]:
    """The actions for the releases issue. `entries`: (agent, version,
    result, versions its own issue already noted) for every agent tonight.
    A closed releases issue keeps getting the notes: closing it is how one
    says "read", and a new issue every night would be the noise this avoids."""
    issue = issue or closed
    state = read_releases_state(issue["body"] if issue else None)
    fresh: list[tuple[dict, dict]] = []
    for agent, version, result, noted in entries:
        if not (version and version.get("latest") and version.get("newer") is not False
                and passed(agent, result, version)):
            continue
        seen = state["noted"].get(agent["id"], [])
        if version["latest"] in seen or version["latest"] in noted:
            continue
        fresh.append((agent, version))
        state["noted"][agent["id"]] = (seen + [version["latest"]])[-KEEP_NOTED:]
    if not fresh:
        return []
    note = releases_note(fresh, run_url)
    if issue is None:
        # The body stays short and every night's note is a comment, so the
        # body (rewritten with the state each night) can't grow past the limit.
        return [{"do": "open", "title": title("new releases"), "body": write_releases_state(releases_body(), state)},
                {"do": "comment", "number": None, "body": note}]
    return [{"do": "comment", "number": issue["number"], "body": note},
            {"do": "state", "number": issue["number"], "body": write_releases_state(issue["body"], state)}]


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
    def run(who: str, actions: list[dict]):
        opened = None  # a comment with no number goes on the issue just opened
        for action in actions:
            if "number" in action and action["number"] is None:
                action = dict(action, number=opened)
            where = f" #{action['number'] or 'new'}" if "number" in action else f" \"{action['title']}\""
            print(f"{who}: {action['do']}{where}", flush=True)
            if github:
                made = github.apply(action)
                if action["do"] == "open":
                    opened = made

    failures = 0
    entries = []
    for agent in registry["agents"]:
        if wanted and agent["id"] not in wanted:
            continue
        result = results.get(agent["id"])
        failures += bool(result and result.get("failed"))
        version = versions.get(agent["id"])
        own = issues.get(agent["id"]) or closed.get(agent["id"])
        entries.append((agent, version, result, read_state(own["body"] if own else None)["noted"]))
        run(agent["id"], plan(agent, version, result, issues.get(agent["id"]), args.run_url,
                              planned=agent["id"] in planned, closed=closed.get(agent["id"])))
    run(RELEASES, plan_releases(entries, issues.get(RELEASES), args.run_url, closed=closed.get(RELEASES)))
    print(f"{failures} agent(s) failing", flush=True)
    return 0


if __name__ == "__main__":
    sys.exit(main())
