#!/usr/bin/env python3
"""Golden-file test runner for pandoc-verso.

Discovers example directories anywhere under examples/ containing an input file:
  - input.{md,tex,json,qmd}              input document (format inferred from extension)
  - args.txt (optional)                  extra pandoc flags (plus --stdin to feed via stdin)
  - expected.{verso,lean,err}            generic Verso (filters/verso.lua) expectation
  - blueprint-expected.{verso,lean,err}  VersoBlueprint (filters/verso-blueprint.lua) expectation

An example directory may supply Layer 1, Layer 2, or both side by side.
"""

import argparse
import difflib
import shlex
import shutil
import subprocess
import sys
import tempfile
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
EXAMPLES_ROOT = ROOT / "examples"
WRITERS = [
    ("verso", ROOT / "filters" / "verso.lua", "expected."),
    ("blueprint", ROOT / "filters" / "verso-blueprint.lua", "blueprint-expected."),
]
INPUT_FORMATS = {
    ".json": "json",
    ".md": "markdown",
    ".tex": "latex",
    ".qmd": "quarto-json",
}


def pandoc_cmd():
    if shutil.which("pandoc"):
        return ["pandoc"]
    if shutil.which("quarto"):
        return ["quarto", "pandoc"]
    raise RuntimeError("Neither 'pandoc' nor 'quarto' found in PATH")


def find_single(directory: Path, pattern: str):
    matches = sorted(directory.glob(pattern))
    if len(matches) > 1:
        raise RuntimeError(f"{directory}: multiple matches for {pattern}: {matches}")
    return matches[0] if matches else None


def discover_cases(root: Path, only: str):
    cases = []
    for p in sorted(root.rglob("input.*")):
        if p.suffix not in INPUT_FORMATS:
            continue
        is_quarto = p.suffix == ".qmd"
        if only == "pandoc" and is_quarto:
            continue
        if only == "quarto" and not is_quarto:
            continue
        cases.append(p.parent)
    return cases


def render_quarto_json(case_dir: Path, inp: Path, tmp_dir: Path) -> Path:
    for item in case_dir.iterdir():
        if item.name.startswith("expected.") or item.name.startswith("blueprint-expected.") or item.name == "args.txt":
            continue
        dest = tmp_dir / item.name
        if item.is_dir():
            shutil.copytree(item, dest)
        else:
            shutil.copy2(item, dest)
    proc = subprocess.run(
        ["quarto", "render", inp.name, "--to", "json", "--no-execute"],
        cwd=tmp_dir,
        text=True,
        stdout=subprocess.PIPE,
        stderr=subprocess.PIPE,
    )
    if proc.returncode != 0:
        raise RuntimeError(f"quarto render failed ({proc.returncode}):\n{proc.stdout}{proc.stderr}")
    return tmp_dir / inp.with_suffix(".json").name


def run_expectation(cmd, writer: Path, case_dir: Path, inp: Path, exp_file: Path, update: bool, rendered_json: Path | None):
    args_file = case_dir / "args.txt"
    extra = shlex.split(args_file.read_text(encoding="utf-8")) if args_file.exists() else []
    use_stdin = "--stdin" in extra
    pandoc_args = [a for a in extra if a != "--stdin"]

    if rendered_json is not None:
        fmt = "json"
        work_dir = rendered_json.parent
        target_name = rendered_json.name
    else:
        fmt = INPUT_FORMATS[inp.suffix]
        work_dir = case_dir
        target_name = inp.name

    full_cmd = [*cmd, f"--from={fmt}", f"--to={writer}", *pandoc_args]
    if use_stdin:
        proc = subprocess.run(
            full_cmd,
            cwd=work_dir,
            input=(work_dir / target_name).read_text(encoding="utf-8"),
            text=True,
            stdout=subprocess.PIPE,
            stderr=subprocess.PIPE,
        )
    else:
        proc = subprocess.run(
            [*full_cmd, target_name],
            cwd=work_dir,
            text=True,
            stdout=subprocess.PIPE,
            stderr=subprocess.PIPE,
        )

    if exp_file.suffix == ".err":
        expected_sub = exp_file.read_text(encoding="utf-8").strip()
        if proc.returncode == 0:
            return f"expected failure containing {expected_sub!r}, but succeeded"
        if expected_sub not in proc.stderr:
            return f"expected stderr containing {expected_sub!r}, got:\n{proc.stderr}"
        return None

    if proc.returncode != 0:
        return f"pandoc exited {proc.returncode}:\n{proc.stderr}"

    if update:
        exp_file.write_text(proc.stdout, encoding="utf-8")
        return None

    expected = exp_file.read_text(encoding="utf-8")
    if proc.stdout != expected:
        diff = "".join(
            difflib.unified_diff(
                expected.splitlines(keepends=True),
                proc.stdout.splitlines(keepends=True),
                fromfile=str(exp_file.relative_to(ROOT)),
                tofile="actual",
            )
        )
        return f"output mismatch:\n{diff}"
    return None


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--update", action="store_true", help="Overwrite golden files with actual output")
    parser.add_argument("--only", choices=("all", "pandoc", "quarto"), default="all", help="Filter suites to run")
    args = parser.parse_args()

    cmd = pandoc_cmd()
    failures = []
    total = 0

    for case_dir in discover_cases(EXAMPLES_ROOT, args.only):
        inp = find_single(case_dir, "input.*")
        rel = case_dir.relative_to(EXAMPLES_ROOT).as_posix()
        with tempfile.TemporaryDirectory() as tmp:
            rendered_json = None
            if inp.suffix == ".qmd":
                try:
                    rendered_json = render_quarto_json(case_dir, inp, Path(tmp))
                except RuntimeError as exc:
                    total += 1
                    print(f"FAIL {rel} (quarto)\n{exc}", file=sys.stderr)
                    failures.append((rel, str(exc)))
                    continue

            matched_any = False
            for label, writer, prefix in WRITERS:
                exp_file = find_single(case_dir, f"{prefix}*")
                if exp_file is None:
                    continue
                matched_any = True
                total += 1
                err = run_expectation(cmd, writer, case_dir, inp, exp_file, args.update, rendered_json)
                tag = f"{rel} ({label})"
                if err:
                    print(f"FAIL {tag}\n{err}", file=sys.stderr)
                    failures.append((tag, err))
                else:
                    print(f"PASS {tag}")
            if not matched_any:
                total += 1
                err = "missing expected.* or blueprint-expected.*"
                print(f"FAIL {rel}\n{err}", file=sys.stderr)
                failures.append((rel, err))

    if failures:
        print(f"\n{len(failures)}/{total} tests failed.", file=sys.stderr)
        sys.exit(1)
    print(f"All {total} tests passed.")


if __name__ == "__main__":
    main()
