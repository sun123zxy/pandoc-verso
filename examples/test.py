#!/usr/bin/env python3
"""Minimal test runner for pandoc-verso: runs every examples/**/test.sh."""

import argparse
import subprocess
import sys
from pathlib import Path

EXAMPLES_ROOT = Path(__file__).resolve().parent


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--only", choices=("all", "pandoc", "quarto"), default="all")
    args = parser.parse_args()

    scripts = []
    for script in sorted(EXAMPLES_ROOT.rglob("test.sh")):
        is_quarto = "quarto" in script.relative_to(EXAMPLES_ROOT).parts
        if (args.only == "pandoc" and is_quarto) or (args.only == "quarto" and not is_quarto):
            continue
        scripts.append(script)

    failures = []
    for script in scripts:
        rel = script.parent.relative_to(EXAMPLES_ROOT).as_posix()
        proc = subprocess.run(
            ["bash", str(script)],
            cwd=script.parent,
            text=True,
            stdout=subprocess.PIPE,
            stderr=subprocess.PIPE,
        )
        if proc.returncode != 0:
            out = (proc.stdout + proc.stderr).strip() or f"exited {proc.returncode}"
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
