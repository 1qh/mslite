from __future__ import annotations

import json
import os
import pathlib
import shlex
import shutil
import subprocess
import sys

MSCORE_BUILD = pathlib.Path(os.environ["MUSE_VOCAL_MSCORE_BUILD"])
PIPELINE_APP = pathlib.Path(os.environ["MUSE_VOCAL_PIPELINE_APP"])
WORK = pathlib.Path(os.environ["MUSE_VOCAL_ROOT"])


def run(command: list[str], cwd: pathlib.Path, label: str) -> None:
    work = WORK / "native"
    (work / (label + "-command.json")).write_text(json.dumps(command))
    with (work / (label + ".log")).open("w") as log:
        result = subprocess.run(command, check=False, cwd=cwd, stdout=log, stderr=subprocess.STDOUT, timeout=900)
    if result.returncode:
        msg = f"{label}: exit {result.returncode}; see {work / (label + '.log')}"
        raise RuntimeError(msg)


def compile_missing(arguments: list[str], entries: list[dict[str, str]], build: pathlib.Path) -> None:
    root = WORK / "native"
    for index, argument in enumerate(arguments):
        if not argument.endswith(".o") or (build / argument).exists():
            continue
        matches = [row for row in entries if pathlib.Path(row["output"]) == build / argument]
        if len(matches) != 1:
            msg = f"one compile command required for {build / argument}; found {len(matches)}"
            raise RuntimeError(msg)
        missing = matches[0]
        replacement = root / ("app-" + pathlib.Path(argument).name)
        command = shlex.split(missing["command"])
        command[command.index("-o") + 1] = str(replacement)
        label = "app-" + pathlib.Path(argument).name
        saved = root / (label + "-command.json")
        cached = (
            replacement.exists()
            and saved.exists()
            and json.loads(saved.read_text()) == command
            and pathlib.Path(missing["file"]).stat().st_mtime_ns < replacement.stat().st_mtime_ns
        )
        if not cached:
            run(command, build, label)
        arguments[index] = str(replacement)


def main() -> None:
    root = WORK / "native"
    build = MSCORE_BUILD.resolve(strict=True)
    entries = json.loads((build / "compile_commands.json").read_text())
    entry = next(row for row in entries if row["file"].endswith("/videowriter.cpp"))
    command = shlex.split(entry["command"])
    command[command.index("-o") + 1] = str(root / "videowriter.cpp.o")
    syntax = command.copy()
    del syntax[syntax.index("-o") : syntax.index("-o") + 2]
    syntax.remove("-c")
    syntax.append("-fsyntax-only")
    run(syntax, build, "syntax")
    run(command, build, "compile")
    archive = root / "libiex_videoexport.a"
    shutil.copy2(build / "src/importexport/videoexport/libiex_videoexport.a", archive)
    run(["/usr/bin/ar", "-r", str(archive), str(root / "videowriter.cpp.o")], root, "archive")
    app = root / "MuseScoreLite.app"
    if not app.exists():
        run(["/bin/cp", "-cR", str(PIPELINE_APP), str(app)], root, "copy")
    commands = (root / "build-commands.txt").read_text().splitlines()
    link = next(line for line in commands if " -o " in line and ("/mscore " in line or "/mscore &&" in line))
    arguments = shlex.split(link.split(" && ")[1])
    arguments[arguments.index("-o") + 1] = str(app / "Contents/MacOS/mscore")
    arguments[arguments.index("src/importexport/videoexport/libiex_videoexport.a")] = str(archive)
    compile_missing(arguments, entries, build)
    run(arguments, build, "link")
    run(["/usr/bin/codesign", "--force", "--deep", "--sign", "-", str(app)], root, "sign")
    sys.stdout.write(f"{app / 'Contents/MacOS/mscore'}\n")


if __name__ == "__main__":
    main()
