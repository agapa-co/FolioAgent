#!/usr/bin/env python3
"""Generate per-version Markdown release notes for GitHub Releases.

Resolution order:
1. If CHANGELOG.md exists and contains a section matching the requested version,
   use that section verbatim.
2. Otherwise, generate a categorized changelog from Git commits between the
   previous version tag and the target commit.
"""

from __future__ import annotations

import argparse
import re
import subprocess
import sys
from pathlib import Path

CONVENTIONAL_RE = re.compile(
    r"^(?P<type>[a-zA-Z]+)(?:\((?P<scope>[^)]+)\))?(?P<breaking>!)?:\s*(?P<desc>.+)$"
)
SEMVER_RE = re.compile(r"^v?(?P<major>\d+)\.(?P<minor>\d+)\.(?P<patch>\d+)(?:-(?P<pre>.+))?$")

SECTION_ORDER = [
    "Breaking Changes",
    "Features",
    "Bug Fixes",
    "Performance",
    "Refactoring",
    "Documentation",
    "Build & CI",
    "Tests",
    "Maintenance",
    "Other Changes",
]

TYPE_TO_SECTION = {
    "feat": "Features",
    "fix": "Bug Fixes",
    "perf": "Performance",
    "refactor": "Refactoring",
    "docs": "Documentation",
    "build": "Build & CI",
    "ci": "Build & CI",
    "test": "Tests",
    "chore": "Maintenance",
    "style": "Maintenance",
    "revert": "Maintenance",
}


def run_git(args: list[str]) -> str:
    result = subprocess.run(
        ["git", *args],
        check=True,
        capture_output=True,
        text=True,
    )
    return result.stdout


def parse_semver(tag: str) -> tuple[int, int, int, str] | None:
    match = SEMVER_RE.match(tag.strip())
    if not match:
        return None
    return (
        int(match.group("major")),
        int(match.group("minor")),
        int(match.group("patch")),
        match.group("pre") or "",
    )


def semver_less_than(lhs: tuple[int, int, int, str], rhs: tuple[int, int, int, str]) -> bool:
    lhs_core = lhs[:3]
    rhs_core = rhs[:3]
    if lhs_core != rhs_core:
        return lhs_core < rhs_core
    # For the same core version, a pre-release is less than a stable release.
    if lhs[3] and not rhs[3]:
        return True
    if not lhs[3] and rhs[3]:
        return False
    return lhs[3] < rhs[3]


def extract_changelog_section(changelog_path: Path, version: str) -> str | None:
    if not changelog_path.is_file():
        return None

    content = changelog_path.read_text(encoding="utf-8")
    escaped_version = re.escape(version)
    header_re = re.compile(
        rf"^##\s+\[?v?{escaped_version}\]?(?:\s*[-–—(].*)?$",
        re.IGNORECASE,
    )

    lines = content.splitlines()
    start_idx: int | None = None
    for idx, line in enumerate(lines):
        if header_re.match(line.strip()):
            start_idx = idx + 1
            break

    if start_idx is None:
        return None

    section_lines: list[str] = []
    for line in lines[start_idx:]:
        if line.startswith("## "):
            break
        section_lines.append(line)

    body = "\n".join(section_lines).strip()
    return body or None


def find_previous_tag(current_tag: str, target_sha: str) -> str | None:
    try:
        raw_tags = run_git(["tag", "--merged", target_sha, "--list", "v*", "--sort=-v:refname"])
    except subprocess.CalledProcessError:
        return None

    current_is_build = "-build." in current_tag
    current_is_stable = "-" not in current_tag
    current_semver = parse_semver(current_tag)

    for candidate in (line.strip() for line in raw_tags.splitlines()):
        if not candidate or candidate == current_tag:
            continue
        if current_is_stable and "-" in candidate:
            continue

        try:
            candidate_sha = run_git(["rev-parse", f"{candidate}^{{commit}}"]).strip()
        except subprocess.CalledProcessError:
            continue

        if current_is_build and candidate_sha == target_sha:
            continue

        candidate_semver = parse_semver(candidate)
        if current_semver is not None and candidate_semver is not None:
            if current_is_build:
                if candidate_semver[:3] > current_semver[:3]:
                    continue
            elif not semver_less_than(candidate_semver, current_semver):
                continue

        return candidate

    return None


def collect_commits(rev_range: str) -> list[tuple[str, str, str]]:
    def _fetch(extra_args: list[str]) -> list[tuple[str, str, str]]:
        output = run_git(["log", rev_range, *extra_args, "--format=%H%x1f%s%x1f%b%x1e"])
        commits: list[tuple[str, str, str]] = []
        for record in output.split("\x1e"):
            record = record.strip()
            if not record:
                continue
            parts = record.split("\x1f", 2)
            sha = parts[0].strip()
            subject = parts[1].strip() if len(parts) > 1 else ""
            body = parts[2].strip() if len(parts) > 2 else ""
            if sha and subject:
                commits.append((sha, subject, body))
        return commits

    commits = _fetch(["--no-merges"])
    if not commits:
        commits = _fetch([])
    return commits


def format_commit_ref(sha: str, repo: str) -> str:
    short_sha = sha[:7]
    if repo:
        return f"([`{short_sha}`](https://github.com/{repo}/commit/{sha}))"
    return f"(`{short_sha}`)"


def format_changelog(
    *,
    tag: str,
    version: str,
    repo: str,
    target: str,
    changelog_path: Path,
) -> str:
    target_sha = run_git(["rev-parse", f"{target}^{{commit}}"]).strip()
    prev_tag = find_previous_tag(tag, target_sha)

    curated = extract_changelog_section(changelog_path, version)
    if curated:
        lines = [curated]
        if repo and prev_tag and f"{prev_tag}...{tag}" not in curated:
            lines.append("")
            lines.append(f"**Full Changelog**: https://github.com/{repo}/compare/{prev_tag}...{tag}")
        return "\n".join(lines).strip() + "\n"

    rev_range = f"{prev_tag}..{target_sha}" if prev_tag else target_sha
    commits = collect_commits(rev_range)

    sections: dict[str, list[str]] = {name: [] for name in SECTION_ORDER}
    for sha, subject, body in commits:
        ref = format_commit_ref(sha, repo)
        match = CONVENTIONAL_RE.match(subject)
        is_breaking = bool(re.search(r"^BREAKING[ -]CHANGE:", body, re.MULTILINE))

        if match:
            commit_type = match.group("type").lower()
            scope = (match.group("scope") or "").strip()
            desc = match.group("desc").strip()
            is_breaking = is_breaking or bool(match.group("breaking"))
            section = TYPE_TO_SECTION.get(commit_type)

            if section is None:
                entry = f"- {subject} {ref}"
                target_section = "Breaking Changes" if is_breaking else "Other Changes"
            else:
                prefix = f"**{scope}:** " if scope else ""
                entry = f"- {prefix}{desc} {ref}"
                target_section = "Breaking Changes" if is_breaking else section
        else:
            entry = f"- {subject} {ref}"
            target_section = "Breaking Changes" if is_breaking else "Other Changes"

        sections[target_section].append(entry)

    lines: list[str] = ["## What's Changed", ""]
    has_entries = False
    for section_name in SECTION_ORDER:
        entries = sections[section_name]
        if not entries:
            continue
        has_entries = True
        lines.append(f"### {section_name}")
        lines.extend(entries)
        lines.append("")

    if not has_entries:
        if prev_tag:
            lines.append(f"No code changes since `{prev_tag}`.")
        else:
            lines.append(f"Release `{tag}`.")
        lines.append("")

    if repo:
        if prev_tag:
            lines.append(f"**Full Changelog**: https://github.com/{repo}/compare/{prev_tag}...{tag}")
        else:
            lines.append(f"**Full Changelog**: https://github.com/{repo}/commits/{tag}")

    return "\n".join(lines).strip() + "\n"


def main() -> int:
    parser = argparse.ArgumentParser(description="Generate per-version Markdown release notes.")
    parser.add_argument("--tag", required=True, help="Release tag name (e.g. v1.0.1)")
    parser.add_argument("--version", default="", help="Release version without v prefix (e.g. 1.0.1)")
    parser.add_argument("--repo", default="", help="GitHub repository in owner/name format")
    parser.add_argument("--target", default="HEAD", help="Git ref/SHA for this release")
    parser.add_argument("--changelog", default="CHANGELOG.md", help="Optional CHANGELOG.md path")
    parser.add_argument("--output", default="", help="Optional output file path (defaults to stdout)")
    args = parser.parse_args()

    version = args.version or args.tag.removeprefix("v").split("-build.", 1)[0]
    notes = format_changelog(
        tag=args.tag,
        version=version,
        repo=args.repo,
        target=args.target,
        changelog_path=Path(args.changelog),
    )

    if args.output:
        Path(args.output).write_text(notes, encoding="utf-8")
    else:
        sys.stdout.write(notes)
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
