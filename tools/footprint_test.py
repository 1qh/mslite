"""Prove footprint refusal with real Git trees and a disabled-guard control."""

import argparse
import json
import os
import pathlib
import shutil
import subprocess
import sys
import tempfile


def git(root: pathlib.Path, *arguments: str, data: bytes | None = None, env: dict[str, str] | None = None) -> bytes:
    """Create scratch objects without changing the checkout or feature refs.

    Returns:
        Standard output from Git.

    """
    return subprocess.run(
        ["/usr/bin/git", "-C", str(root), *arguments],
        input=data,
        capture_output=True,
        check=True,
        timeout=120,
        env=env,
    ).stdout


def check(helper: pathlib.Path, root: pathlib.Path, head: str) -> subprocess.CompletedProcess[str]:
    """Run the shipping guard against the published feature tree.

    Returns:
        The guard's status and complete output.

    """
    return subprocess.run(
        [sys.executable, str(helper), str(root), "00acf424", head, "origin/lite"],
        capture_output=True,
        check=False,
        text=True,
        timeout=120,
    )


def planted_tree(root: pathlib.Path, env: dict[str, str]) -> str:
    """Reformat an upstream file in a scratch index.

    Returns:
        The planted tree's object identifier.

    """
    git(root, "read-tree", "origin/lite", env=env)
    name = "src/engraving/rendering/score/tdraw.cpp"
    content = git(root, "show", f"origin/lite:{name}")
    reformatted = b"\n".join(line + b" " for line in content.split(b"\n"))
    blob = git(root, "hash-object", "-w", "--stdin", data=reformatted).decode().strip()
    git(root, "update-index", "--add", "--cacheinfo", "100644", blob, name, env=env)
    return git(root, "write-tree", env=env).decode().strip()


def named_growth(root: pathlib.Path, tree: str, receipt: dict[str, dict[str, int]]) -> str:
    """Name the exact growth in a feature commit.

    Returns:
        The annotated commit's object identifier.

    """
    files = max(0, receipt["candidate"]["files"] - receipt["previous"]["files"])
    lines = max(0, receipt["candidate"]["lines"] - receipt["previous"]["lines"])
    message = f"muse: debloat engraving\n\nFootprint-Growth: files={files} lines={lines}; control fixture\n"
    return git(root, "commit-tree", tree, "-p", "origin/lite", data=message.encode()).decode().strip()


def disabled_guard(helper: pathlib.Path, root: pathlib.Path, head: str, temporary: str) -> int:
    """Disable refusal in a copy and run the planted tree.

    Returns:
        The disabled guard's exit status.

    Raises:
        RuntimeError: The mutation anchor is absent or ambiguous.

    """
    mutant = pathlib.Path(temporary) / "footprint.py"
    source = helper.read_text(encoding="utf-8")
    anchor = "if any(value > 0 for value in excess.values()):"
    if source.count(anchor) != 1:
        msg = "guard mutation requires one exact anchor"
        raise RuntimeError(msg)
    mutant.write_text(source.replace(anchor, "if False:"))
    return check(mutant, root, head).returncode


def book_guard(helper: pathlib.Path, temporary: str) -> None:
    """Prove hunk refusal and copy restoration with the shipping manifest.

    Raises:
        RuntimeError: The guard fails to reject a whole-file reformat for exceeding the recorded footprint.

    """
    root = pathlib.Path(temporary) / "repo"
    root.mkdir()
    git(root, "init", "-q")
    git(root, "config", "user.name", "Footprint fixture")
    git(root, "config", "user.email", "fixture@example.invalid")
    source = root / "source.txt"
    source.write_text("one\ntwo\nthree\n", encoding="utf-8")
    git(root, "add", "--", "source.txt")
    git(root, "commit", "-qm", "base")
    base = git(root, "rev-parse", "HEAD").decode().strip()
    source.write_text("one\nchanged\nthree\n", encoding="utf-8")
    git(root, "add", "--", "source.txt")
    git(root, "commit", "-qm", "muse: fixture")
    manifest = pathlib.Path(temporary) / "ranges.json"
    subprocess.run(
        [sys.executable, str(helper), str(root), base, "HEAD", "HEAD", "--manifest", str(manifest)],
        capture_output=True,
        check=True,
        timeout=120,
    )
    command = ["sh", str(pathlib.Path.home() / "book/fork-footprint.sh"), str(root), base, str(manifest)]
    environment = dict(os.environ, GIT_CONFIG_COUNT="1", GIT_CONFIG_KEY_0="diff.renames", GIT_CONFIG_VALUE_0="false")
    subprocess.run(command, capture_output=True, check=True, timeout=120, env=environment)
    saved = pathlib.Path(temporary) / "source.saved"
    shutil.copyfile(source, saved)
    try:
        source.write_text(" one\n changed\n three\n", encoding="utf-8")
        refused = subprocess.run(command, capture_output=True, check=False, text=True, timeout=120, env=environment)
        if refused.returncode == 0 or "outside recorded footprint" not in refused.stderr:
            msg = f"book guard accepted whole-file reformat: {refused.stdout}{refused.stderr}"
            raise RuntimeError(msg)
        recorded = pathlib.Path(temporary) / "ranges.saved"
        shutil.copyfile(manifest, recorded)
        try:
            manifest.write_text(json.dumps({"files": {"source.txt": [[1, 3]]}}), encoding="utf-8")
            subprocess.run(command, capture_output=True, check=True, timeout=120, env=environment)
        finally:
            shutil.copyfile(recorded, manifest)
    finally:
        shutil.copyfile(saved, source)
    subprocess.run(command, capture_output=True, check=True, timeout=120, env=environment)


def main() -> None:
    """Require the clean tree, refusal, named growth and mutation control.

    Raises:
        RuntimeError: A positive, refusal or mutation control fails.

    """
    parser = argparse.ArgumentParser()
    parser.add_argument("root", type=pathlib.Path)
    args = parser.parse_args()
    helper = pathlib.Path(__file__).with_name("footprint.py")
    baseline = check(helper, args.root, "origin/lite")
    if baseline.returncode:
        msg = f"published positive control failed: {baseline.stdout}{baseline.stderr}"
        raise RuntimeError(msg)
    with tempfile.TemporaryDirectory(prefix="footprint-control-") as temporary:
        book_guard(helper, temporary)
        env = dict(os.environ, GIT_INDEX_FILE=str(pathlib.Path(temporary) / "index"))
        tree = planted_tree(args.root, env)
        head = git(args.root, "commit-tree", tree, "-p", "origin/lite", data=b"muse: debloat engraving\n").decode().strip()
        refused = check(helper, args.root, head)
        if refused.returncode != 1 or "footprint grew" not in refused.stderr:
            msg = f"planted reformat escaped refusal: {refused.stdout}{refused.stderr}"
            raise RuntimeError(msg)
        receipt = json.loads(refused.stdout)
        named = named_growth(args.root, tree, receipt)
        accepted = check(helper, args.root, named)
        if accepted.returncode:
            msg = f"named growth refused: {accepted.stdout}{accepted.stderr}"
            raise RuntimeError(msg)
        escaped = disabled_guard(helper, args.root, head, temporary)
        if escaped != 0:
            msg = "disabled guard failed to escape; refusal proof cannot detect mutation"
            raise RuntimeError(msg)
    restored = check(helper, args.root, "origin/lite")
    if restored.returncode:
        msg = "shipping guard failed after control cleanup"
        raise RuntimeError(msg)
    sys.stdout.write(
        json.dumps(
            {
                "baseline": json.loads(baseline.stdout),
                "book_guard": "whole-file reformat refused; widened-range mutation escapes; copy restoration passes",
                "planted_reformat": receipt,
                "refusal_exit": refused.returncode,
                "named_growth_exit": accepted.returncode,
                "disabled_guard_exit": escaped,
                "restored_exit": restored.returncode,
            },
            sort_keys=True,
        )
        + "\n",
    )


if __name__ == "__main__":
    main()
