# pandoc-verso

A **[Pandoc 3 Custom Lua Writer](https://pandoc.org/custom-writers.html)** that converts Pandoc AST directly into [Verso](https://github.com/leanprover/verso) and [VersoBlueprint](https://github.com/leanprover/verso-blueprint) documents for Lean 4.

## Quickstart

Requires **Pandoc 3.x** (tested with Pandoc 3.14).

```sh
# Convert Markdown or LaTeX directly into a Verso body fragment
pandoc --from=markdown --to=filters/verso.lua example.md

# Convert Pandoc JSON into a VersoBlueprint body fragment
pandoc --from=json --to=filters/verso-blueprint.lua notes.json

# Add Lean imports, opens, and `#doc (Manual) "<title>" =>` for a complete `.lean` file
pandoc --from=json --to=filters/verso-blueprint.lua --standalone notes.json

# Prefix all declared IDs and intra-document refs to avoid collisions across multiple documents
pandoc --from=json --to=filters/verso-blueprint.lua --standalone --id-prefix=paper1: notes.json
```

By default, the writer emits only the Verso document body so you can embed it into an existing `.lean` file. Passing `--standalone` (`-s`) prepends the Lean module header to produce a complete, compilable `.lean` file (to render that file into HTML, see [Using in a Lean project](#using-in-a-lean-project)).

## Design

[Verso](https://github.com/leanprover/verso) is Lean 4's native document language for manuals and technical prose, while [VersoBlueprint](https://github.com/leanprover/verso-blueprint) extends Verso for mathematical formalization blueprints—adding theorems, proofs, cross-references, dependency graphs, and Lean formalization status tracking.

Translating Pandoc documents into Verso and VersoBlueprint raises three distinct design problems, which `pandoc-verso` resolves in two composable writer layers (`filters/verso.lua` and `filters/verso-blueprint.lua`) plus a small Lean companion library:

### Attributes, `Div`, and `Span` (standard Pandoc, absent from Verso)

In [Pandoc](https://pandoc.org/) Markdown, fenced `Div` blocks and bracketed `Span` inlines can carry **attributes**—an `#id` anchor, `.class` names, and `key="value"` pairs:

```markdown
::: {#note-1 .callout role="note"}
See [this term]{#sp-1 .highlight}.
:::
```

Native Verso has no general attribute carrier for arbitrary blocks/inlines or intra-document `#id` targets. Dropping attributes silently breaks internal links and loses structure, while inventing a bespoke directive for every source construct would make the output brittle.

`verso.lua` resolves this by mapping every standard Pandoc node to native Verso + `VersoManual` syntax and introducing just one symmetric container pair—`:::div` (block) and `{span}` (inline)—together with a `pandocAnchor` domain for `id` anchors (provided by [`PandocVerso/Markup.lean`](PandocVerso/Markup.lean)):

```text
:::div "note-1" +callout (role := "note")
See {span "sp-1" +highlight}[this term].
:::
```

### Theorems, proofs, and cross-references (Pandoc extensions → VersoBlueprint)

Standard Pandoc has no native AST nodes for mathematical theorems, proofs, or theorem cross-references. In practice, authors rely on Pandoc ecosystem extensions—such as [Quarto](https://quarto.org/) (a scientific publishing system built on Pandoc), [pandoc-crossref](https://github.com/lierdakil/pandoc-crossref) (a Pandoc filter for numbering and cross-referencing), or LaTeX `amsthm` environments. In source documents, authors write cross-references like `@thm-succ` (or `\ref{thm-succ}` in LaTeX), and these extensions rewrite them into attributed `Div`s and internal links (`[Theorem 1](#thm-succ)`) in the Pandoc AST:

```markdown
::: {#thm-succ}
Every natural number $n$ satisfies $n + 0 = n$.
:::

::: {.proof}
By induction on $n$.
:::

By [Theorem 1](#thm-succ), zero is a right identity.
```

Because projects that only want plain Verso (or depend only on plain Pandoc) should not take on blueprint conventions, `verso-blueprint.lua` composes `verso.lua` as a second layer and overrides only those theorem/proof `Div`s (`:::definition`, `:::lemma_`, `:::proposition`, `:::theorem`, `:::corollary`, `:::proof`, automatically binding each `.proof` to the preceding theorem's label) and theorem cross-reference links (`{bpref}`):

```text
:::theorem "thm-succ"
Every natural number $`n` satisfies $`n + 0 = n`.
:::

:::proof "thm-succ"
By induction on $`n`.
:::

By {bpref "thm-succ"}[Theorem 1], zero is a right identity.
```

### Lean bindings and dependencies (`lean` / `uses` → `blueprint_attach`)

When writing a mathematical document outside Lean (in Markdown, LaTeX, or Quarto), you usually do not want to put Lean declaration names (`lean`) or dependency annotations (`uses`, `proofUses`) inside the prose source—and once the prose is compiled to `.lean` by `verso-blueprint.lua`, you want to regenerate it freely without hand-editing generated files or adding `import VersoBlueprint` / `@[blueprint]` to your pure Lean library modules.

[`PandocVerso/Attach.lean`](PandocVerso/Attach.lean) resolves this with `blueprint_attach`, letting a separate Lean bridge module attach formalization metadata to any generated blueprint label after the fact:

```lean
blueprint_attach "thm-succ" (lean := Nat.add_zero)
```

VersoBlueprint merges the attached metadata with the generated prose in its environment. For the complete node-by-node mapping and edge cases, see [`docs/spec.md`](docs/spec.md).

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
   pandoc --from=markdown --to=filters/verso-blueprint.lua --standalone chapter.md -o Blueprint/Chapter.lean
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

5. **Add a site module `Blueprint/Site.lean` and build the HTML site**:

   ```lean
   import VersoBlueprint.Site
   import Blueprint

   def Blueprint.site : Informal.SiteBuild := fun capture args =>
     Informal.buildSite capture (%doc Blueprint) args
   ```

   ```sh
   lake exe vbp build
   lake exe vbp build --serve
   ```

### With plain Verso Manual

Generate `.lean` module(s) with `--to=filters/verso.lua --standalone`, require `PandocVerso` in `lakefile.toml`, and pass `%doc MyDoc` to `Verso.Genre.Manual.manualMain` in a `lean_exe` (then run `lake exe <target>` to emit HTML). See [Verso](https://github.com/leanprover/verso) for full configuration options.

## Examples and tests

Human-readable examples under [`examples/`](examples/) each provide a self-contained `test.sh` script:

```sh
bash examples/test.sh           # Run all example tests (Pandoc + Quarto)
python3 examples/check_lean.py  # Elaborate all golden outputs in Lean 4
```

## License

MIT
