"""Refuse unexplained growth beyond the published feature footprint."""

import argparse
import json
import pathlib
import re
import subprocess
import sys


def git(root: pathlib.Path, *arguments: str) -> str:
    """Read Git output and preserve its failure status.

    Returns:
        Standard output from Git.

    """
    return subprocess.run(
        ["/usr/bin/git", "-C", str(root), *arguments],
        capture_output=True,
        check=True,
        text=True,
        timeout=120,
    ).stdout


def footprint(root: pathlib.Path, base: str, head: str) -> dict[str, int]:
    """Count changed files and added plus removed text lines.

    Returns:
        File and line totals with renames expanded.

    """
    rows = git(root, "diff", "--numstat", "--no-renames", "-z", base, head, "--").split("\0")
    files = 0
    lines = 0
    for row in filter(None, rows):
        added, removed, _name = row.split("\t", 2)
        files += 1
        if added != "-":
            lines += int(added) + int(removed)
    return {"files": files, "lines": lines}


def messages(root: pathlib.Path, base: str, head: str) -> list[str]:
    """Read complete feature messages without commit hashes.

    Returns:
        Complete feature messages.

    """
    return git(root, "log", "--format=%B%x00", f"{base}..{head}").split("\0")


def allowance(root: pathlib.Path, base: str, head: str, previous: str, previous_base: str) -> dict[str, int]:
    """Count growth named by new feature messages exactly once.

    Returns:
        File and line allowances from new feature trailers.

    Raises:
        ValueError: A growth declaration lacks its required fields.

    """
    published = {message.strip() for message in messages(root, previous_base, previous)}
    totals = {"files": 0, "lines": 0}
    for raw_message in messages(root, base, head):
        message = raw_message.strip()
        if message in published:
            continue
        published.add(message)
        declarations = re.findall(r"^Footprint-Growth: files=(\d+) lines=(\d+); (\S[^\n]*)$", message, re.MULTILINE)
        if "Footprint-Growth:" in message and (len(declarations) != 1 or not message.startswith("muse: ")):
            msg = "growth needs one feature trailer: Footprint-Growth: files=N lines=N; reason"
            raise ValueError(msg)
        for files, lines, _reason in declarations:
            totals["files"] += int(files)
            totals["lines"] += int(lines)
    return totals


def previous_source(root: pathlib.Path, published: str, release: str | None) -> str:
    """Use the release tag, or published lite for the legacy patch release.

    Returns:
        The previous published feature source.

    Raises:
        ValueError: A legacy release carries an incomplete patch set.

    """
    if release is None:
        return published
    features = ("serve", "piano-playback", "packaging", "flat-picker", "debloat")
    paths = {f"patches/{feature}.patch" for feature in features}
    legacy = set(git(root, "ls-tree", "--name-only", "-r", release, "--", *sorted(paths)).splitlines())
    if legacy and legacy != paths:
        msg = "previous release has an incomplete legacy patch set"
        raise ValueError(msg)
    return published if legacy else release


def main() -> None:
    """Compare the candidate with the last published source before any build."""
    parser = argparse.ArgumentParser()
    parser.add_argument("root", type=pathlib.Path)
    parser.add_argument("base")
    parser.add_argument("head")
    parser.add_argument("previous")
    parser.add_argument("--release")
    parser.add_argument("--manifest", type=pathlib.Path)
    args = parser.parse_args()
    previous = previous_source(args.root, args.previous, args.release)
    previous_base = git(args.root, "merge-base", args.base, previous).strip()
    before = footprint(args.root, previous_base, previous)
    after = footprint(args.root, args.base, args.head)
    growth = allowance(args.root, args.base, args.head, previous, previous_base)
    excess = {key: after[key] - before[key] - growth[key] for key in before}
    sys.stdout.write(json.dumps({"previous": before, "candidate": after, "named_growth": growth}, sort_keys=True) + "\n")
    if any(value > 0 for value in excess.values()):
        parser.exit(1, "footprint grew without a feature commit naming files, lines and reason\n")
    if args.manifest is not None:
        ranges: dict[str, list[list[int]]] = {}
        names = git(args.root, "diff", "--name-only", "--no-renames", "-z", args.base, args.head, "--")
        for name in filter(None, names.split("\0")):
            patch = git(
                args.root,
                "diff",
                "--no-ext-diff",
                "--no-renames",
                "--unified=0",
                args.base,
                args.head,
                "--",
                name,
            )
            ranges[name] = []
            for start, count in re.findall(r"^@@ -(\d+)(?:,(\d+))? \+", patch, re.MULTILINE):
                low = int(start)
                ranges[name].append([low, low + max(int(count or 1), 1) - 1])
        args.manifest.write_text(json.dumps({"files": ranges}, sort_keys=True) + "\n", encoding="utf-8")


if __name__ == "__main__":
    main()
