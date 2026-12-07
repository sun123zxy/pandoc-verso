#!/usr/bin/env python3
"""Minimal test runner for pandoc-verso.

Discovers every `test.sh` under `examples/`, runs each script in its own
directory, and reports PASS/FAIL strictly by exit code.
"""

import argparse
import os
import subprocess
import sys
from pathlib import Path

EXAMPLES_ROOT = Path(__file__).resolve().parent
COMMON_SH = EXAMPLES_ROOT / "common.sh"


def discover_scripts(root: Path, only: str) -> list[Path]:
    scripts = []
    for script in sorted(root.rglob("test.sh")):
        is_quarto = "quarto" in script.relative_to(root).parts
        if only == "pandoc" and is_quarto:
            continue
        if only == "quarto" and not is_quarto:
            continue
        scripts.append(script)
    return scripts


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument(
        "--only",
        choices=("all", "pandoc", "quarto"),
        default="all",
        help="Filter suites to run",
    )
    args = parser.parse_args()

    scripts = discover_scripts(EXAMPLES_ROOT, args.only)
    env = {**os.environ, "COMMON_SH": str(COMMON_SH)}
    failures = []

    for script in scripts:
        rel = script.parent.relative_to(EXAMPLES_ROOT).as_posix()
        proc = subprocess.run(
            ["bash", str(script)],
            cwd=script.parent,
            env=env,
            text=True,
            stdout=subprocess.PIPE,
            stderr=subprocess.PIPE,
        )
        if proc.returncode != 0:
            out = (proc.stdout + proc.stderr).strip() or f"exited with code {proc.returncode}"
            print(f"FAIL {rel}\n{out}", file=sys.stderr)
            failures.append(rel)
        else:
            print(f"PASS {rel}")

    if failures:
        print(f"\n{len(failures)}/{len(scripts)} tests failed.", file=sys.stderr)
        sys.exit(1)
    print(f"All {len(scripts)} tests passed.")


if __name__ == "__main__":
    main()
