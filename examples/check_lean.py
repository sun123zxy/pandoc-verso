#!/usr/bin/env python3
"""Verify that PandocVerso builds and every golden example elaborates in Lean 4."""

import os
import subprocess
import sys
import tempfile
from pathlib import Path

EXAMPLES = Path(__file__).resolve().parent
ROOT = EXAMPLES.parent
LEAN_DIR = ROOT

HEADERS = {
    "expected": (
        "import PandocVerso.Markup\n"
        "open Verso.Genre Verso.Genre.Manual PandocVerso\n"
        '#doc (Manual) "Example" =>\n\n'
    ),
    "blueprint-expected": (
        "import VersoBlueprint\n"
        "import PandocVerso.Markup\n"
        "open Verso.Genre Verso.Genre.Manual Informal PandocVerso\n"
        '#doc (Manual) "Example" =>\n\n'
    ),
}


def main():
    subprocess.run(["lake", "build", "PandocVerso", "VersoBlueprint"], cwd=LEAN_DIR, check=True)
    lean_path = subprocess.run(
        ["lake", "env", "printenv", "LEAN_PATH"],
        cwd=LEAN_DIR,
        text=True,
        stdout=subprocess.PIPE,
        check=True,
    ).stdout.strip()

    dynlib_args = []
    md4_lib_dir = LEAN_DIR / ".lake" / "packages" / "MD4Lean" / ".lake" / "build" / "lib"
    for candidate in ("libMD4Lean_MD4Lean.so", "libMD4Lean_MD4Lean.dylib"):
        p = md4_lib_dir / candidate
        if p.is_file():
            dynlib_args.extend(["--load-dynlib", str(p)])
            break

    failures = []
    checked = 0
    with tempfile.TemporaryDirectory() as tmp:
        tmp_dir = Path(tmp)
        env = {**os.environ, "LEAN_PATH": f"{tmp_dir}:{lean_path}"}
        for exp in sorted(EXAMPLES.rglob("*expected.*")):
            if exp.suffix == ".err":
                continue
            rel = exp.relative_to(EXAMPLES).as_posix()
            content = exp.read_text(encoding="utf-8")
            if exp.suffix == ".verso":
                content = HEADERS[exp.stem] + content
            target = tmp_dir / f"Case_{checked}.lean"
            target.write_text(content, encoding="utf-8")
            proc = subprocess.run(
                ["lake", "env", "lean", *dynlib_args, "-R", str(tmp_dir), str(target)],
                cwd=LEAN_DIR,
                env=env,
                text=True,
                stdout=subprocess.PIPE,
                stderr=subprocess.PIPE,
            )
            checked += 1
            if proc.returncode != 0:
                print(f"FAIL {rel}\n{proc.stdout}{proc.stderr}", file=sys.stderr)
                failures.append(rel)
            else:
                print(f"PASS {rel}")

    if failures:
        print(f"\n{len(failures)}/{checked} Lean checks failed.", file=sys.stderr)
        sys.exit(1)
    print(f"All {checked} Lean checks passed.")


if __name__ == "__main__":
    main()
