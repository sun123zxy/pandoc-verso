# pandoc-verso

A pure, single-document **[Pandoc 3 Custom Lua Writer](https://pandoc.org/custom-writers.html)** that converts Pandoc AST directly into [Lean Verso](https://github.com/leanprover/verso) documents—no intermediate Markdown/Djot writer, no filesystem probing, and no hidden file-level options.

## Two-layer design

1. **`verso.lua` (Layer 1 — Generic Verso)**:
   Converts every standard Pandoc `Block`, `Inline`, `Link`, and `Meta` node into native Verso + `VersoManual` syntax, using only one symmetric custom container pair (`:::div` and `{span}`) to preserve attributes (`id`, `+class`, `(k := "v")`) and intra-document anchors.
2. **`verso-blueprint.lua` (Layer 2 — [VersoBlueprint](https://github.com/leanprover/verso-blueprint))**:
   Composes `verso.lua` directly and overrides only statement/proof `Div`s (`:::definition`, `:::lemma_`, `:::proposition`, `:::theorem`, `:::corollary`, `:::proof`) and intra-document statement `Link`s (`{bpref}`).

## Usage

Requires **Pandoc 3.x** (tested with Pandoc 3.14).

```sh
# Layer 1: generic Verso body
pandoc --from=json --to=verso.lua notes.json

# Layer 2: VersoBlueprint body
pandoc --from=json --to=verso-blueprint.lua notes.json

# Standalone Lean file (adds imports and #doc header)
pandoc --from=json --to=verso-blueprint.lua --standalone notes.json
```

You can also convert from Markdown or LaTeX directly through Pandoc:

```sh
pandoc --from=markdown --to=verso.lua example.md
```

## Using in a Lean project

`pandoc-verso` produces Verso source—not HTML directly. By default it emits only the Verso document body (for embedding into an existing file); passing `--standalone` (`-s`) prepends the `import`, `open`, and `#doc (Manual) "<title>" =>` header so the output is a complete `.lean` module.

To compile and render the generated files, add the `PandocVerso` Lean companion package, which provides two small modules:

- [`PandocVerso/Markup.lean`](PandocVerso/Markup.lean) — the `:::div` / `{span}` containers and `pandocAnchor` domain used by both writers
- [`PandocVerso/Attach.lean`](PandocVerso/Attach.lean) — the `blueprint_attach` command for binding Lean declarations to generated blueprint labels

### VersoBlueprint workflow (Layer 2)

1. **Add `PandocVerso` and a `Blueprint` library in `lakefile.toml`**:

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

   To keep generated Verso files freely regenerable and your Lean library files pure `module`s (without importing `VersoBlueprint`), bind declarations and dependencies externally via `PandocVerso.Attach` in e.g. `Blueprint/ChapterAttach.lean`:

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

### Plain Verso Manual workflow (Layer 1)

Generate `.lean` module(s) with `--to=verso.lua --standalone`, add `PandocVerso` to `lakefile.toml`, and pass `%doc MyDoc` to `Verso.Genre.Manual.manualMain` in a `lean_exe` (then run `lake exe <target>` to emit HTML). See [Verso](https://github.com/leanprover/verso) for full configuration options.

## Specification, examples, and tests

- Full node-by-node specification with examples: [`docs/spec.md`](docs/spec.md)
- Human-readable examples double as golden tests, organized by Pandoc input format under [`examples/`](examples/):
  - [`examples/markdown/showcase/`](examples/markdown/showcase/) — comprehensive Markdown showcase (`input.md` → `expected.verso` & `blueprint-expected.verso`)
  - [`examples/markdown/chinese/`](examples/markdown/chinese/) — Chinese text, nested lists, citations, and nested footnotes
  - [`examples/tex/showcase/`](examples/tex/showcase/) — standalone LaTeX `amsthm` paper (`input.tex` → `expected.lean` & `blueprint-expected.lean`)
  - [`examples/quarto/showcase/`](examples/quarto/showcase/) — standalone Quarto document (`input.qmd` → `quarto render --to json` → `expected.lean` & `blueprint-expected.lean`)
  - [`examples/json/showcase/`](examples/json/showcase/) — Pandoc JSON AST sample (`input.json` → `expected.verso` & `blueprint-expected.verso`)
  - [`examples/edge-cases/`](examples/edge-cases/) — focused parser/escaping/error edge cases

```sh
python3 examples/test.py                # Run all golden tests (Pandoc + Quarto)
python3 examples/test.py --only pandoc  # Run only Pandoc tests (no Quarto needed)
python3 examples/test.py --only quarto  # Run only Quarto tests
python3 examples/test.py --update       # Refresh golden files after intentional changes
```

## License

MIT
