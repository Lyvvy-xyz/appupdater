#!/usr/bin/env python3
"""Extract/re-embed the engine without executing PowerShell startup code.

host.ps1 holds the engine as plain text in a single-quoted here-string named $__CoreText. Every
engine line is stored with a leading '|', so none of the engine's own lines that start with '@
can end the here-string early; loading strips that one character from each line.
"""
import argparse
import difflib
from pathlib import Path
import re
import subprocess


BLOCK = re.compile(r"(?m)^\$__CoreText = @'\r?\n(.*?)\r?\n^'@", re.S)


def decode(source):
    match = BLOCK.search(source)
    if not match:
        raise ValueError("Embedded engine block not found")
    lines = re.split(r"\r?\n", match[1])
    if any(not line.startswith("|") for line in lines):
        raise ValueError("Embedded engine line without its '|' prefix")
    return match, "\n".join(line[1:] for line in lines)


def encode(core):
    if "\r" in core:
        raise ValueError("Engine must use LF line endings")
    return "\n".join("|" + line for line in core.split("\n"))


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("operation", choices=["extract", "embed", "check", "diff"])
    parser.add_argument("engine", type=Path, nargs="?")
    parser.add_argument("--host", type=Path, default=Path("host.ps1"))
    args = parser.parse_args()
    if args.operation != "diff" and args.engine is None:
        parser.error("engine path is required for extract, embed, and check")
    source = args.host.read_bytes().decode("utf-8")
    match, core = decode(source)
    if args.operation == "diff":
        previous = subprocess.check_output(["git", "show", f"HEAD:{args.host.as_posix()}"]).decode("utf-8")
        _, previous_core = decode(previous)
        print("".join(difflib.unified_diff(previous_core.splitlines(True), core.splitlines(True),
                                         fromfile="HEAD:embedded-engine", tofile="embedded-engine")), end="")
    elif args.operation == "extract":
        # Never overwrite a separately edited copy.
        with args.engine.open("x", encoding="utf-8", newline="") as output:
            output.write(core)
    elif args.operation == "check":
        if args.engine.read_bytes().decode("utf-8") != core:
            raise SystemExit("Engine differs from embedded source")
    else:
        updated = source[:match.start(1)] + encode(args.engine.read_bytes().decode("utf-8")) + source[match.end(1):]
        args.host.write_bytes(updated.encode("utf-8"))


if __name__ == "__main__":
    main()
