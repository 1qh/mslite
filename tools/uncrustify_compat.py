#!/usr/bin/env python3
"""Keep upstream formatter settings valid on current Uncrustify."""

import argparse
import os
import pathlib
import re
import subprocess
import sys
import tempfile

BOOLEAN_NUMBERS = frozenset({"indent_comma_paren", "indent_bool_paren", "align_nl_cont", "mod_full_brace_if_chain"})
BOOLEAN_VALUES = {"false": "0", "true": "1"}
ALIASES = {"nl_func_var_def_blk": "nl_var_def_blk_end_func_top", "pp_space": "pp_space_after"}


def assignment(line: str) -> tuple[str, str] | None:
    """Read one formatter setting.

    Args:
        line: One config line.

    Returns:
        Its key and value, or None for other lines.

    """
    key, separator, value = line.split("#", 1)[0].partition("=")
    if not separator:
        return None
    return key.strip(), value.strip()


def migrate(key: str, value: str, settings: dict[str, str]) -> tuple[str, str] | None:
    """Translate retired syntax without changing active settings.

    Args:
        key: Original option name.
        value: Original option value.
        settings: All original assignments.

    Returns:
        The current setting, or None for an inactive duplicate.

    Raises:
        ValueError: Retired settings conflict or lack an explicit replacement.

    """
    if key in BOOLEAN_NUMBERS and value in BOOLEAN_VALUES:
        return key, BOOLEAN_VALUES[value]
    if key == "sp_balance_nested_parens":
        if value != "false" or "sp_paren_paren" not in settings:
            msg = "retired parenthesis setting needs false and an explicit sp_paren_paren"
            raise ValueError(msg)
        return None
    if key in ALIASES:
        replacement = ALIASES[key]
        if replacement in settings:
            if settings[replacement] != value:
                msg = f"conflicting formatter aliases: {key}, {replacement}"
                raise ValueError(msg)
            return None
        return replacement, value
    return key, value


def normalize(text: str) -> str:
    """Translate upstream's legacy config syntax.

    Args:
        text: Original formatter config.

    Returns:
        Config with the same active settings and current syntax.

    Raises:
        ValueError: Included settings need an explicit compatibility audit.

    """
    if re.search(r"^\s*include\b", text, re.MULTILINE):
        msg = "formatter config includes need an explicit compatibility audit"
        raise ValueError(msg)
    lines = text.splitlines(keepends=True)
    settings = dict(pair for line in lines if (pair := assignment(line)) is not None)
    result: list[str] = []
    for line in lines:
        pair = assignment(line)
        if pair is None:
            result.append(line)
            continue
        current = migrate(*pair, settings)
        if current == pair:
            result.append(line)
        elif current is not None:
            result.append(f"{current[0]} = {current[1]}\n")
    return "".join(result)


def main() -> int:
    """Run the real formatter with validated settings.

    Returns:
        Its status, or 1 for an unexpected diagnostic.

    Raises:
        ValueError: The binary or config argument is invalid.

    """
    binary = pathlib.Path(os.environ["MSCORE_UNCRUSTIFY_REAL"]).resolve(strict=True)
    if binary == pathlib.Path(__file__).resolve():
        msg = "MSCORE_UNCRUSTIFY_REAL points to the compatibility wrapper"
        raise ValueError(msg)
    arguments = sys.argv[1:]
    if arguments in (["--version"], ["--help"], ["-h"]):
        result = subprocess.run([str(binary), *arguments], check=False, timeout=60)
        return result.returncode
    parser = argparse.ArgumentParser(add_help=False, allow_abbrev=False)
    parser.add_argument("-c", "--config", action="append")
    options, remaining = parser.parse_known_args(arguments)
    if options.config is None or len(options.config) != 1:
        msg = "exactly one formatter config is required"
        raise ValueError(msg)
    text = pathlib.Path(options.config[0]).read_text(encoding="utf-8")
    with tempfile.TemporaryDirectory(prefix="mslite-uncrustify-") as folder:
        config = pathlib.Path(folder) / "upstream.cfg"
        config.write_text(normalize(text))
        result = subprocess.run([str(binary), "-c", str(config), *remaining], capture_output=True, timeout=60, check=False)
    sys.stdout.buffer.write(result.stdout)
    sys.stderr.buffer.write(result.stderr)
    if result.returncode:
        return result.returncode
    unexpected = [
        line for line in result.stderr.decode().splitlines() if line and not line.startswith("do_source_file: Parsing:")
    ]
    if unexpected:
        sys.stderr.write("uncrustify-compat: unexpected formatter diagnostics\n")
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())
