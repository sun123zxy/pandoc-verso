#!/usr/bin/env python3
"""Verify that PandocVerso builds and every golden example elaborates in Lean 4."""

import json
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

    failures = []
    checked = 0
    with tempfile.TemporaryDirectory() as tmp:
        tmp_dir = Path(tmp)
        # Query Lake once for the dynlibs/plugins required by VersoBlueprint and
        # PandocVerso (e.g. MD4Lean's C FFI used when rendering Lean docstrings).
        # Passing them directly to `lake env lean` avoids paying `lake lean`'s
        # build-graph startup cost on every example file.
        probe = tmp_dir / "Probe.lean"
        probe.write_text("import VersoBlueprint\nimport PandocVerso\n", encoding="utf-8")
        setup_json = subprocess.run(
            ["lake", "setup-file", str(probe)],
            cwd=LEAN_DIR,
            text=True,
            stdout=subprocess.PIPE,
            stderr=subprocess.DEVNULL,
            check=True,
        ).stdout
        setup = json.loads(setup_json)
        lean_args = []
        for dynlib in setup.get("dynlibs", []):
            path = dynlib["path"] if isinstance(dynlib, dict) else dynlib
            lean_args.extend(["--load-dynlib", path])
        for plugin in setup.get("plugins", []):
            path = plugin["path"] if isinstance(plugin, dict) else plugin
            lean_args.extend(["--plugin", path])
        for opt_key, opt_val in setup.get("options", {}).items():
            val_str = str(opt_val).lower() if isinstance(opt_val, bool) else str(opt_val)
            lean_args.append(f"-D{opt_key}={val_str}")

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
                ["lake", "env", "lean", *lean_args, "-R", str(tmp_dir), str(target)],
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
