"""Generate Qt analysis inputs without building their library dependencies."""

import argparse
import json
import pathlib
import shlex
import subprocess
import sys


def captured(build: pathlib.Path, arguments: list[str]) -> str:
    """Read a Ninja query or refuse its own failure.

    Returns:
        The command's standard output.

    Raises:
        RuntimeError: The Ninja query failed.

    """
    result = subprocess.run(arguments, cwd=build, capture_output=True, check=False, text=True, timeout=600)
    if result.returncode:
        msg = f"Ninja input query failed ({result.returncode}): {result.stdout}{result.stderr}"
        raise RuntimeError(msg)
    return result.stdout


def generate(build: pathlib.Path, target: str) -> None:
    """Run one declared generator while refusing source compilation.

    Raises:
        RuntimeError: The generator is missing, forbidden or timed out.

    """
    command = captured(build, ["ninja", "-t", "commands", "-s", target]).strip()
    if not command:
        msg = f"no generator command for {target}"
        raise RuntimeError(msg)
    if "-c" in shlex.split(command):
        msg = f"Qt input target attempts source compilation: {target}"
        raise RuntimeError(msg)
    allowed = (
        "cmake_autogen",
        "cmake_automoc_parser",
        "--collect-json",
        "qmltyperegistrar",
        "/rcc ",
        "/qmlcachegen ",
        "cmake -E copy",
        "/Qt6QmlCopyFiles.cmake",
    )
    if not any(token in command for token in allowed):
        msg = f"unknown Qt input generator: {target}: {command}"
        raise RuntimeError(msg)
    try:
        subprocess.run(["/bin/sh", "-ec", command], cwd=build, check=True, timeout=600)
    except subprocess.TimeoutExpired as error:
        msg = f"Qt input generation exceeded 600 seconds: {target}"
        raise RuntimeError(msg) from error


def metadata_targets(build: pathlib.Path) -> list[list[str]]:
    """Order QML copies, autogen, extraction, collection and registration.

    Returns:
        Generator targets grouped by dependency phase.

    Raises:
        RuntimeError: A required Qt generation phase is missing.

    """
    phases: list[list[str]] = [[], [], [], [], []]
    listing = captured(build, ["ninja", "-t", "targets", "all"])
    for row in listing.splitlines():
        target, rule = row.rsplit(": ", 1)
        if rule != "CUSTOM_COMMAND" or pathlib.Path(target).is_absolute():
            continue
        if pathlib.Path(target).parent.name == ".qt" and target.endswith("_qml.txt"):
            phases[0].append(target)
        elif target.endswith("_autogen/timestamp"):
            phases[1].append(target)
        elif "/meta_types/" in target and target.endswith("_json_file_list.txt"):
            phases[2].append(target)
        elif "/meta_types/" in target and target.endswith("_metatypes.json"):
            phases[3].append(target)
        elif target.endswith(".qmltypes"):
            phases[4].append(target)
    if not all(phases):
        msg = f"missing Qt generator phase in {build}: {[len(phase) for phase in phases]}"
        raise RuntimeError(msg)
    return [sorted(set(phase)) for phase in phases]


def main() -> None:
    """Materialize compiler and QML metadata before the source gate.

    Raises:
        RuntimeError: Qt generation left missing compilation inputs.

    """
    parser = argparse.ArgumentParser()
    parser.add_argument("build", type=pathlib.Path)
    parser.add_argument("--primary", action="store_true")
    args = parser.parse_args()
    build = args.build.resolve(strict=True)
    phases = metadata_targets(build)
    for number, phase in enumerate(phases, 1):
        sys.stdout.write(f"Qt inputs: {build}; phase {number}/{len(phases)}; {len(phase)} targets\n")
        sys.stdout.flush()
        for target in phase:
            generate(build, target)
    if args.primary:
        entries = json.loads((build / "compile_commands.json").read_text())
        for entry in entries:
            source = pathlib.Path(entry["directory"]) / entry["file"]
            if not source.is_file():
                generate(build, str(source.resolve().relative_to(build)))
        missing = [entry["file"] for entry in entries if not (pathlib.Path(entry["directory"]) / entry["file"]).is_file()]
        if missing:
            msg = f"Qt generation left {len(missing)} missing compiler inputs; first five: {missing[:5]}"
            raise RuntimeError(msg)
    sys.stdout.write(f"Qt inputs: {build}; phases {[len(phase) for phase in phases]}; complete\n")


if __name__ == "__main__":
    main()
