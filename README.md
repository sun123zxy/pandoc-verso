# pandoc-verso

A pure, single-document **[Pandoc 3 Custom Lua Writer](https://pandoc.org/custom-writers.html)** that converts Pandoc AST directly into [Lean Verso](https://github.com/leanprover/verso) documents—no intermediate Markdown/Djot writer, no filesystem probing, and no hidden file-level options.

## Quickstart

Requires **Pandoc 3.x** (tested with Pandoc 3.14).

```sh
# Convert Markdown or LaTeX directly into a Verso body fragment
pandoc --from=markdown --to=verso.lua example.md

# Convert Pandoc JSON into a VersoBlueprint body fragment
pandoc --from=json --to=verso-blueprint.lua notes.json

# Wrap with imports, opens, and `#doc (Manual) "<title>" =>` for a complete `.lean` file
pandoc --from=json --to=verso-blueprint.lua --standalone notes.json
```

By default, the writer emits only the Verso document body so you can embed it into an existing `.lean` file. Passing `--standalone` (`-s`) adds the Lean module header so the output is directly compilable (it does not render HTML by itself—see [Using in a Lean project](#using-in-a-lean-project)).

## Syntax and two-layer design

`pandoc-verso` is split into two composable layers so projects that only want standard Verso do not take on VersoBlueprint conventions:

1. **`verso.lua` (Layer 1 — Generic Verso)**
   Converts every standard Pandoc `Block`, `Inline`, `Link`, and `Meta` node into native Verso + `VersoManual` syntax. To preserve Pandoc attributes (`id`, `+class`, `(k := "v")`) and intra-document anchors without inventing ad-hoc syntax, it introduces only one symmetric custom container pair—`:::div` (block) and `{span}` (inline)—plus a `pandocAnchor` domain for `id` attributes (implemented in [`PandocVerso/Markup.lean`](PandocVerso/Markup.lean)).
2. **`verso-blueprint.lua` (Layer 2 — [VersoBlueprint](https://github.com/leanprover/verso-blueprint))**
   Composes `verso.lua` directly and overrides only statement/proof `Div`s (`:::definition`, `:::lemma_`, `:::proposition`, `:::theorem`, `:::corollary`, `:::proof`) and intra-document statement `Link`s (`{bpref}`).

See [`docs/spec.md`](docs/spec.md) for the full node-by-node specification and syntax mapping.

## Using in a Lean project

To compile generated `.lean` files and render an HTML site, add `PandocVerso` to your Lean project.

### VersoBlueprint (Layer 2)

1. **Require `PandocVerso` and declare a `Blueprint` library in `lakefile.toml`**:

   ```toml
   [leanOptions]
   weak.verso.blueprint.project = "MyProject"

   [[require]]
   name = "PandocVerso"
   git = "https://github.com/sun123zxy/pandoc-verso.git"
   rev = "main"

   [[lean_lib]]
   name = "Blueprint"
   ```

2. **Generate chapter `.lean` module(s) with `--standalone`**:

   ```sh
   pandoc --from=markdown --to=verso-blueprint.lua --standalone chapter.md -o Blueprint/Chapter.lean
   ```

3. **(Optional) Attach Lean declarations in a separate bridge module**:

   To keep generated Verso files freely regenerable and your Lean library files pure `module`s (without importing `VersoBlueprint`), bind Lean declarations and dependency edges externally via `PandocVerso.Attach` (e.g. `Blueprint/ChapterAttach.lean`):

   ```lean
   import VersoBlueprint
   import PandocVerso.Attach
   import MyLib.Algebra

   -- Bind a formalized Lean declaration (auto-infers uses/proofUses by default)
   blueprint_attach "thm-main" (lean := MyLib.main_theorem)

   -- Override dependencies, or annotate an unformalized node
   blueprint_attach "thm-main" (lean := MyLib.main_theorem)
     (uses := ["def-foo"]) (proofUses := ["lem-bar"]) (autoDeps := false)

   blueprint_attach "lem-pending" (uses := ["def-foo"])
   ```

   Attached metadata merges with the statement/proof body emitted by `verso-blueprint.lua` in `VersoBlueprint`'s environment. See [`examples/edge-cases/blueprint-attach/expected.lean`](examples/edge-cases/blueprint-attach/expected.lean) for a complete runnable example.

4. **Assemble the root `Blueprint.lean`**:

   ```lean
   import VersoBlueprint
   import VersoBlueprint.Commands.Graph
   import VersoBlueprint.Commands.Summary
   import Blueprint.Chapter
   import Blueprint.ChapterAttach

   open Verso.Genre Verso.Genre.Manual Informal

   #doc (Manual) "MyProject Blueprint" =>

   {blueprint_graph}
   {blueprint_summary}

   {include 0 Blueprint.Chapter}
   ```

5. **Build and preview the HTML site**:

   ```sh
   lake exe vbp build
   python3 -m http.server -d _out
   ```

### Plain Verso Manual (Layer 1)

Generate `.lean` module(s) with `--to=verso.lua --standalone`, require `PandocVerso` in `lakefile.toml`, and pass `%doc MyDoc` to `Verso.Genre.Manual.manualMain` in a `lean_exe` (then run `lake exe <target>` to emit HTML). See [Verso](https://github.com/leanprover/verso) for full configuration options.

## Examples and tests

Human-readable examples double as golden tests, organized by Pandoc input format under [`examples/`](examples/):

- [`examples/markdown/showcase/`](examples/markdown/showcase/) — comprehensive Markdown showcase (`input.md` → `expected.verso` & `blueprint-expected.verso`)
- [`examples/markdown/chinese/`](examples/markdown/chinese/) — Chinese text, nested lists, citations, and nested footnotes
- [`examples/tex/showcase/`](examples/tex/showcase/) — standalone LaTeX `amsthm` paper (`input.tex` → `expected.lean` & `blueprint-expected.lean`)
- [`examples/quarto/showcase/`](examples/quarto/showcase/) — standalone Quarto document (`input.qmd` → `quarto render --to json` → `expected.lean` & `blueprint-expected.lean`)
- [`examples/json/showcase/`](examples/json/showcase/) — Pandoc JSON AST sample (`input.json` → `expected.verso` & `blueprint-expected.verso`)
- [`examples/edge-cases/`](examples/edge-cases/) — focused parser, escaping, `blueprint_attach`, and error edge cases

```sh
python3 examples/test.py                # Run all golden tests (Pandoc + Quarto)
python3 examples/test.py --only pandoc  # Run only Pandoc tests (no Quarto needed)
python3 examples/test.py --only quarto  # Run only Quarto tests
python3 examples/test.py --update       # Refresh golden files after intentional changes
python3 examples/check_lean.py          # Elaborate all golden outputs in Lean 4
```

## License

MIT
