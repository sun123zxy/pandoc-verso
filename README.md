# pandoc-verso

A **[Pandoc 3 Custom Lua Writer](https://pandoc.org/custom-writers.html)** that converts Pandoc AST directly into [Verso](https://github.com/leanprover/verso) and [VersoBlueprint](https://github.com/leanprover/verso-blueprint) documents for Lean 4.

## Quickstart

Requires **Pandoc 3.x** (tested with Pandoc 3.14).

```sh
# Convert Markdown or LaTeX directly into a Verso body fragment
pandoc --from=markdown --to=verso.lua example.md

# Convert Pandoc JSON into a VersoBlueprint body fragment
pandoc --from=json --to=verso-blueprint.lua notes.json

# Add Lean imports, opens, and `#doc (Manual) "<title>" =>` for a complete `.lean` file
pandoc --from=json --to=verso-blueprint.lua --standalone notes.json
```

By default, the writer emits only the Verso document body so you can embed it into an existing `.lean` file. Passing `--standalone` (`-s`) prepends the Lean module header to produce a complete, compilable `.lean` file (to render that file into HTML, see [Using in a Lean project](#using-in-a-lean-project)).

## Design

### Verso vs. VersoBlueprint

[Verso](https://github.com/leanprover/verso) is Lean 4's native document language for manuals and technical prose. [VersoBlueprint](https://github.com/leanprover/verso-blueprint) builds on Verso to author mathematical formalization blueprints—adding structured statement and proof environments (`:::definition`, `:::lemma_`, `:::proposition`, `:::theorem`, `:::corollary`, `:::proof`), blueprint cross-references (`{bpref}`), dependency graphs, and Lean declaration status tracking.

Because many users want plain Verso without blueprint semantics, `pandoc-verso` is structured in two composable layers:

- **`verso.lua`** converts general Pandoc documents into standard Verso + `VersoManual` syntax.
- **`verso-blueprint.lua`** composes `verso.lua` directly, overriding only mathematical statement/proof blocks and intra-document statement links.

### Preserving Pandoc attributes and anchors (`:::div` and `{span}`)

Pandoc ASTs coming from Markdown, LaTeX, or Quarto carry arbitrary attributes—`id` anchors, CSS/semantic classes, and key–value pairs—on both blocks and inlines. Native Verso syntax, however, has no general attribute carrier for arbitrary blocks/inlines or intra-document `#id` targets. Dropping attributes silently breaks cross-references and loses structural metadata, while inventing ad-hoc Verso directives for every source construct would make the output brittle and hard to maintain.

To resolve this cleanly, `verso.lua` maps every standard Pandoc construct to native Verso syntax and introduces a single symmetric container pair—`:::div` for blocks and `{span}` for inlines—alongside a `pandocAnchor` domain for `id` attributes (provided by [`PandocVerso/Markup.lean`](PandocVerso/Markup.lean)). Any Pandoc attribute (`id`, `+class`, `(k := "v")`) round-trips through these two containers without polluting the rest of the syntax.

### Decoupling generated prose from Lean formalizations (`blueprint_attach`)

When mathematical prose is authored in Markdown, LaTeX, or Quarto and compiled to Verso via `verso-blueprint.lua`, a second tension appears:

- You want to regenerate the `.lean` blueprint prose freely from Pandoc without losing hand-edited formalization metadata.
- You also want to keep your Lean library files as clean, pure Lean `module`s rather than importing `VersoBlueprint` and annotating declarations with `@[blueprint]`.

To resolve this, [`PandocVerso/Attach.lean`](PandocVerso/Attach.lean) provides the `blueprint_attach` command. A separate bridge module can attach Lean declarations (`lean := ...`) and dependency edges (`uses`, `proofUses`, `autoDeps`) to any blueprint label produced by `verso-blueprint.lua`. VersoBlueprint merges the attached metadata with the generated statement and proof prose in its environment, keeping the prose pipeline and the Lean library completely decoupled.

For the complete node-by-node mapping and edge cases, see [`docs/spec.md`](docs/spec.md).

## Using in a Lean project

To compile generated `.lean` modules and render an HTML site, add `PandocVerso` to your Lean project.

### With VersoBlueprint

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

3. **(Optional) Attach Lean declarations in a bridge module** (e.g. `Blueprint/ChapterAttach.lean`):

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

   See [`examples/edge-cases/blueprint-attach/expected.lean`](examples/edge-cases/blueprint-attach/expected.lean) for a complete runnable example.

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

### With plain Verso Manual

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
