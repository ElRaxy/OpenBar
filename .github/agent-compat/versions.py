#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-or-later
"""Level 1 of the nightly agent check (#407): the newest release of each agent.

For every agent in docs/agent-compat.json this looks up the latest version
where its releases are published (npm, PyPI, GitHub releases, Homebrew, a
download page), compares it with the version last verified, and for a newer
one gathers the changelog lines that mention what Openbar leans on: hooks,
plugins, extensions, mods, permissions and approvals.

    python3 versions.py [--agents a,b] --out versions.json

Nothing here needs a key; a GITHUB_TOKEN, when set, only lifts GitHub's
rate limit.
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

ROOT = Path(__file__).resolve().parents[2]
REGISTRY = ROOT / "docs" / "agent-compat.json"

# What Openbar's integrations lean on, as a changelog says it.
WATCHED = re.compile(
    r"\b(hooks?|plugins?|extensions?|mods?|permissions?|approv\w*|PreToolUse|PostToolUse|"
    r"PermissionRequest|SessionStart|SessionEnd|UserPromptSubmit|Stop hook|event names?|payload)\b",
    re.IGNORECASE,
)
MAX_LINES = 25
TIMEOUT = 20


def load_registry(path: Path = REGISTRY) -> dict:
    return json.loads(path.read_text(encoding="utf-8"))


# MARK: Versions


def parse(version: str | None) -> tuple | None:
    """A version as numbers to compare: "v1.2.3-beta.1" → (1, 2, 3, -1, 1).
    A pre-release sorts before its release. None when there are no numbers."""
    if not version:
        return None
    text = str(version).strip().lstrip("vV")
    match = re.match(r"(\d+(?:\.\d+)*)(.*)$", text)
    if not match:
        return None
    numbers = [int(n) for n in match.group(1).split(".")]
    while len(numbers) < 3:
        numbers.append(0)
    rest = match.group(2)
    # A build's commit ("-g9f6950", "-3564be9", "+abc") names the build, not a pre-release.
    if re.fullmatch(r"[-+.]g?[0-9a-f]{6,40}", rest or "") and re.search(r"[a-f]", rest[1:]):
        rest = ""
    if rest and rest[0] in "-~" or re.match(r"^\.?(a|b|rc|alpha|beta|pre|dev)", rest or ""):
        tail = [int(n) for n in re.findall(r"\d+", rest)]
        return tuple(numbers) + (-1,) + tuple(tail)
    return tuple(numbers) + (0,)


def is_newer(latest: str | None, verified: str | None) -> bool | None:
    """True when `latest` is past `verified`; None when either can't be read
    (an unknown verified version is reported as such, never as up to date)."""
    a, b = parse(latest), parse(verified)
    if a is None or b is None:
        return None
    width = max(len(a), len(b))
    pad = lambda t: t + (0,) * (width - len(t))  # noqa: E731
    return pad(a) > pad(b)


# MARK: Looking things up


def fetch(url: str, accept: str = "application/json") -> bytes:
    headers = {"Accept": accept, "User-Agent": "openbar-agent-compat"}
    token = os.environ.get("GITHUB_TOKEN")
    if token and url.startswith("https://api.github.com/"):
        headers["Authorization"] = f"Bearer {token}"
    request = urllib.request.Request(url, headers=headers)
    with urllib.request.urlopen(request, timeout=TIMEOUT) as response:
        return response.read()


def fetch_json(url: str):
    return json.loads(fetch(url))


def strip_tag(tag: str, prefix: str | None) -> str:
    if prefix and tag.startswith(prefix):
        tag = tag[len(prefix):]
    return tag.lstrip("vV")


def latest(source: dict, get=fetch_json, text=None) -> str:
    """The newest released version at `source`; raises when it can't tell."""
    text = text or (lambda url: fetch(url, "*/*").decode("utf-8", "replace"))
    kind = source.get("type")
    if kind == "npm":
        package = source["package"].replace("/", "%2F")
        tag = source.get("tag", "latest")
        return get(f"https://registry.npmjs.org/{package}/{tag}")["version"]
    if kind == "pypi":
        return get(f"https://pypi.org/pypi/{source['package']}/json")["info"]["version"]
    if kind == "github":
        repo = source["repo"]
        pattern = re.compile(source["tagPattern"]) if source.get("tagPattern") else None
        if pattern or source.get("prereleases"):
            releases = get(f"https://api.github.com/repos/{repo}/releases?per_page=30")
            for release in releases:
                if release.get("draft") or (release.get("prerelease") and not source.get("prereleases")):
                    continue
                if pattern and not pattern.search(release.get("tag_name", "")):
                    continue
                return strip_tag(release["tag_name"], source.get("tagPrefix"))
            raise LookupError(f"no release of {repo} matches")
        return strip_tag(get(f"https://api.github.com/repos/{repo}/releases/latest")["tag_name"],
                         source.get("tagPrefix"))
    if kind == "homebrew":
        if "cask" in source:
            return get(f"https://formulae.brew.sh/api/cask/{source['cask']}.json")["version"].split(",")[0]
        return get(f"https://formulae.brew.sh/api/formula/{source['formula']}.json")["versions"]["stable"]
    if kind == "url":
        body = text(source["url"])
        if source.get("jsonPath"):
            value = json.loads(body)
            for key in source["jsonPath"].split("."):
                value = value[int(key)] if isinstance(value, list) else value[key]
            return str(value).lstrip("vV")
        match = re.search(source["regex"], body)
        if not match:
            raise LookupError(f"no version at {source['url']}")
        return match.group(1)
    raise ValueError(f"unknown source type {kind!r}")


# MARK: Changelogs


LINE_CHARS = 300
BULLET = re.compile(r"^\s*[-*•+]\s+")


def clip(line: str, limit: int = LINE_CHARS) -> str:
    """At most `limit` characters; a long line loses its trailing links
    (`([#123](https://…), …)`) before a link is cut in half."""
    if len(line) <= limit:
        return line
    cut = line[:limit]
    links = cut.rfind(" ([")
    space = cut.rfind(" ")
    if links > limit // 3:
        cut = cut[:links]
    elif space > limit // 2:
        cut = cut[:space]
    return cut.rstrip() + "…"


def watched_lines(lines, limit: int = MAX_LINES) -> list[str]:
    """The lines worth a look: those naming a hook, plugin, permission…"""
    picked = []
    for line in lines:
        # Only the list marker goes: a bold label after it keeps both its **.
        clean = BULLET.sub("", line).strip()
        if clean and WATCHED.search(clean) and clip(clean) not in picked:
            picked.append(clip(clean))
        if len(picked) >= limit:
            break
    return picked


def since_markdown(markdown: str, verified: str | None) -> list[str]:
    """The lines of a CHANGELOG.md above the heading of the verified
    version, newest first; the first sections when that heading isn't there."""
    lines = markdown.splitlines()
    if verified:
        bare = re.escape(verified.lstrip("vV"))
        heading = re.compile(rf"^\s*#+.*\bv?{bare}\b")
        for i, line in enumerate(lines):
            if heading.match(line):
                return lines[:i]
    return lines[:400]


def changelog_lines(changelog: dict, verified: str | None, latest_version: str | None,
                    get=fetch_json, text=None) -> list[str]:
    """Watched lines from the releases after `verified`, or [] when the
    changelog can't be read by machine (the link is still given)."""
    feed = (changelog or {}).get("feed") or {}
    text = text or (lambda url: fetch(url, "*/*").decode("utf-8", "replace"))
    kind = feed.get("type")
    if kind == "github-releases":
        releases = get(f"https://api.github.com/repos/{feed['repo']}/releases?per_page=30")
        lines: list[str] = []
        for release in releases:
            if release.get("draft"):
                continue
            version = strip_tag(release.get("tag_name", ""), feed.get("tagPrefix"))
            if parse(version) is None:
                continue  # a tag that isn't a version, as "nightly"
            if verified and is_newer(version, verified) is False:
                continue
            if latest_version and is_newer(version, latest_version):
                continue
            lines += (release.get("body") or "").splitlines()
        return watched_lines(lines)
    if kind == "markdown":
        return watched_lines(since_markdown(text(feed["url"]), verified))
    return []


def is_broken(error: Exception) -> bool:
    """Whether a failed lookup means the source moved (a page or package gone,
    a version no longer where it was read), not a network hiccup that the
    next night won't have."""
    if isinstance(error, urllib.error.HTTPError):
        return 400 <= error.code < 500 and error.code not in (403, 408, 429)
    if isinstance(error, (urllib.error.URLError, TimeoutError, ConnectionError)):
        return False
    return isinstance(error, (LookupError, KeyError, ValueError, TypeError))


# MARK: Every agent


def check(agent: dict, get=fetch_json, text=None) -> dict:
    """Level 1 for one agent: its latest version and what changed since."""
    result = {"id": agent["id"], "name": agent["name"], "verified": agent.get("verified"),
              "changelog": (agent.get("changelog") or {}).get("url"), "latest": None,
              "newer": None, "lines": [], "error": None}
    try:
        result["latest"] = latest(agent["source"], get, text)
    except Exception as e:  # one agent's lookup never ends the others'  # noqa: BLE001
        result["error"] = f"version lookup failed: {e}"
        result["broken"] = is_broken(e)
        return result
    result["newer"] = is_newer(result["latest"], agent.get("verified"))
    if result["newer"] is not False:
        try:
            result["lines"] = changelog_lines(agent.get("changelog") or {}, agent.get("verified"),
                                              result["latest"], get, text)
        except Exception as e:  # noqa: BLE001
            result["lines"] = []
            result["changelogError"] = str(e)
    return result


def main(argv=None) -> int:
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument("--agents", default="", help="comma-separated ids; all when empty")
    parser.add_argument("--registry", default=str(REGISTRY))
    parser.add_argument("--out", required=True)
    args = parser.parse_args(argv)
    registry = load_registry(Path(args.registry))
    wanted = {a for a in args.agents.split(",") if a.strip()}
    results = []
    for agent in registry["agents"]:
        if wanted and agent["id"] not in wanted:
            continue
        result = check(agent)
        state = "newer" if result["newer"] else "unknown" if result["newer"] is None else "current"
        print(f"{agent['id']:12} latest {result['latest'] or '?':16} verified {agent.get('verified') or '?':16} "
              f"{state}{'  ' + result['error'] if result['error'] else ''}", flush=True)
        results.append(result)
    Path(args.out).write_text(json.dumps(results, indent=2) + "\n", encoding="utf-8")
    return 0


if __name__ == "__main__":
    sys.exit(main())
