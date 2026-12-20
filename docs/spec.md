# Pandoc AST to Verso Specification

`pandoc-verso` is a pure single-document **[Pandoc 3 Custom Lua Writer](https://pandoc.org/custom-writers.html)** (`--to=filters/verso.lua`, `--to=filters/verso-blueprint.lua`) that converts a self-contained [Pandoc AST](https://pandoc.org/lua-filters.html#pandoc-ast) directly into [Lean Verso](https://github.com/leanprover/verso) source text without routing through Markdown or Djot.

Cross-document assembly and multi-file link rewriting are intentionally out of scope (left to upper-layer tooling).

## Design principles

1. **Minimal Verso surface**: Target native [Verso](https://github.com/leanprover/verso), `VersoManual`, and [VersoBlueprint](https://github.com/leanprover/verso-blueprint/blob/main/doc/MANUAL.md) syntax. The only custom Verso markup extensions are one symmetric container pair—`:::div` (block) and `{span}` (inline)—plus the `pandocAnchor` domain, defined in [`PandocVerso/Markup.lean`](../PandocVerso/Markup.lean).
2. **Two composable layers**:
   - **`filters/verso.lua`**: Pure generic Pandoc AST → Verso writer (zero filesystem access, zero hidden options).
   - **`filters/verso-blueprint.lua`**: Composes `filters/verso.lua` and overrides only theorem/proof `Div`s and theorem cross-reference `Link`s (`{bpref}`).
3. **Decoupled formalization metadata**: [`PandocVerso/Attach.lean`](../PandocVerso/Attach.lean) provides `blueprint_attach` so Lean declaration bindings (`lean`) and dependency edges (`uses`, `proofUses`) can be attached from a separate Lean module without hand-editing generated Verso prose or importing `VersoBlueprint` into pure Lean libraries.
4. **Transparent content**: Preserve authored/upstream text, numbering, and title spans verbatim.
5. **Strict intra-document references**: Every `#fragment` link emits a Verso reference so missing anchors fail the Verso build loudly.

## Writer options

Both writers honor the following standard Pandoc writer options:

- **[`-s` / `--standalone`](https://pandoc.org/MANUAL.html#option--standalone)** (`opts.template`): By default (fragment mode), emit pure Verso markup (document body and footnotes) with no Lean `import`, `open`, or `#doc` header. With `--standalone`, wrap the output in a minimal compilable Lean file header (`import`, `open`, and `#doc (Manual) "<title>" =>`, with `<title>` taken from `Meta.title` or the input filename stem).
- **[`--id-prefix=<prefix>`](https://pandoc.org/MANUAL.html#option--id-prefix)** (`opts.identifier_prefix`): When non-empty, prepend `<prefix>` verbatim to every ID declared in the document (`Header` tags, `:::div`, `{span}`, and Blueprint statement/proof labels) and to matching intra-document `#fragment` references (`{ref}`, `{bpref}`), avoiding collisions when multiple documents are `{include}`d into one Verso manual. Unresolved/external `#fragment` references stay unprefixed.

---

## `filters/verso.lua`: Standard Pandoc AST → Verso

### Paragraphs, line blocks, and escaping

`Para` and `Plain` emit ordinary paragraphs. Special Verso inline characters (`\`, `*`, `_`, `` ` ``, `[`, `]`, `{`, `}`, `$`) and leading block openers (`#`, `>`, `:`, `%`, `- `, `+ `, `* `, `1. `) are escaped. [Line blocks](https://pandoc.org/MANUAL.html#line-blocks) (`LineBlock`) emit one paragraph per line. `HorizontalRule` is omitted (Verso has no native `<hr>`).

**Pandoc Markdown**

```markdown
#not-heading *star* [br] $1

1. not-list

| Line 1
| Line 2

---
```

**Verso**

```lean
\#not-heading \*star\* \[br\] \$1

1\. not-list

Line 1

Line 2
```

### Headings

Top-level `Header`s emit native `#` headings, flattening skipped levels to satisfy Verso's strict section hierarchy. Non-empty `id` emits `tag := "<id>"` in a Verso metadata block (`%%% ... %%%`), and class `unnumbered` emits `number := false`. Headings nested inside a block degrade to bold paragraphs (`*...*`), wrapped in `{span}` if attributed.

Because Verso's `asSlug` replaces non-ASCII characters and most punctuation with `___`, identifiers containing non-ASCII characters, exceeding 120 bytes, or colliding under `asSlug` with an earlier anchor are deterministically encoded into bounded ASCII slugs (`_uXXXX` / `_UXXXXXX`, with a 64-bit FNV-1a hash suffix when truncated) across declarations and `#fragment` references. Top-level headings whose titles contain non-ASCII characters, empty or overlong slugs, or sibling slug collisions also emit a unique ASCII `file := "..."` so multi-page HTML never hits `ENAMETOOLONG` or overwrites sibling pages.

**Pandoc Markdown**

```markdown
# Intro {#sec-intro}

### Skipped Level {#sec-sub .unnumbered}
```

**Verso**

```lean
# Intro
%%%
tag := "sec-intro"
%%%

## Skipped Level
%%%
tag := "sec-sub"
number := false
%%%
```

### Divs, Spans, and container attributes

Pandoc's [fenced divs](https://pandoc.org/MANUAL.html#divs-and-spans) (`Div`) and [bracketed spans](https://pandoc.org/MANUAL.html#divs-and-spans) (`Span`) carry an `(id, classes, attributes)` triple. An element is *attributed* if its `id` is non-empty, it has at least one class, or it has at least one key-value attribute:

- `id` → positional string argument `"id"` (registered directly in Verso's `pandocAnchor` domain)
- each class → flag `+cls` (quoting non-identifiers with Lean guillemets as `+«cls»`)
- each attribute `(k, v)` → named argument `(k := "v")` (sorted by key; HTML `on*` event handler attributes raise an error)

Unattributed `Div`s and `Span`s are unwrapped. Attributed blocks (`Div`, `CodeBlock`, `Figure`, `Table`) wrap in `:::div` (dynamically lengthening the `:` fence when nested); attributed inlines (`Span`, `Code`, `Link`, `Image`) wrap in `{span}`.

**Pandoc Markdown**

```markdown
::: {#box-1 .note-box role="aside"}
## Nested {#nested-h}

A [tagged]{#s1 .hi-light} word and `def`{.kw}.
:::
```

**Verso**

```lean
:::div "box-1" +«note-box» (role := "aside")
{span "nested-h"}[*Nested*]

A {span "s1" +«hi-light»}[tagged] word and {span +kw}[`def`].
:::
```

### Block quotes and lists

- `BlockQuote`: `> ` on the first line, 2-space continuation indent for subsequent lines and nested blocks.
- `BulletList`: `- ...`.
- `OrderedList`: `N. ...`, preserving the starting number.
- [Definition lists](https://pandoc.org/MANUAL.html#definition-lists) (`DefinitionList`): `: term` followed by indented body (or `{span}[]` if the body is empty).

**Pandoc Markdown**

```markdown
> First paragraph.
>
> ```
> let x := 1
> ```

- one
- two

3. third
4. fourth

Term
: Definition body.
```

**Verso**

```lean
> First paragraph.

  ```
  let x := 1
  ```

- one
- two

3. third
4. fourth

: Term

  Definition body.
```

### Code blocks and raw blocks

`CodeBlock` and [raw blocks](https://pandoc.org/MANUAL.html#generic-raw-attribute) (`RawBlock`) emit plain fenced code blocks (```` ``` ````, lengthening the backtick fence when the content contains backticks; no language tag is placed on the fence because Verso interprets ```` ```name ```` as a code block expander). Attributed `CodeBlock`s wrap in `:::div`.

**Pandoc Markdown**

````markdown
``` {#cb1 .python line="1"}
print(1)
```

```{=html}
<div>raw</div>
```
````

**Verso**

````lean
:::div "cb1" +python (line := "1")
```
print(1)
```
:::

```
<div>raw</div>
```
````

### Figures and images

`Image` emits `![alt](url)` (collapsing newlines in `alt` to spaces). Non-empty `title` becomes `(title := "...")`; attributes beyond `alt`/`width`/`height` wrap the image in `{span}`. [Figures](https://pandoc.org/MANUAL.html#images) (`Figure`) emit their content followed by caption blocks, wrapped in `:::div` if attributed.

**Pandoc Markdown**

```markdown
![A caption](assets/a.svg){#fig-1 alt="Alt text" width="50%"}
```

**Verso**

```lean
:::div "fig-1"
![Alt text](assets/a.svg)

A caption
:::
```

### Tables

`Table` emits `VersoManual`'s built-in `:::table` directive (adding `+header` when a header row is present), preceded by any caption blocks and wrapped in `:::div` if attributed. Column alignments and widths are ignored. Multiple bodies, footers, and empty tables raise a conversion error.

Verso lacks merged cells. For each table with row or column spans, the writer warns once and repeats each merged cell’s rendered contents in every position it covers. A merged cell containing an anchor, Blueprint statement, or bound proof raises an error to avoid duplicate declarations.

**Pandoc Markdown**

```markdown
| A | B |
|---|---|
| 1 | 2 |

: Table caption {#tbl-1}
```

**Verso**

```lean
::::div "tbl-1"
Table caption

:::table +header
*
  * A
  * B
*
  * 1
  * 2
:::
::::
```

### Inline formatting, code, math, quotes, and citations

- `Emph` / `Strong` → `_..._` / `*...*` (hoisting leading/trailing whitespace outside delimiters; empty spans are omitted).
- `Code` / `RawInline` → backtick-fenced inline code (attributed `Code` wraps in `{span}`).
- `Math` → `` $`...` `` (`InlineMath`) / `` $$`...` `` (`DisplayMath`), matching Verso's math syntax. Any LaTeX `\label{<id>}` commands left inside `Math` text by Pandoc's LaTeX reader are stripped and wrapped in `{span "<id>"}` anchors so KaTeX renders cleanly and `#<id>` equation references resolve in `pandocAnchor`.
- Adjacent backtick-delimited spans (e.g. `Code` + `Code` or `Math` + `Code`) are separated by a space so Verso's lexer does not merge touching backticks.
- `Quoted` → `‘...’` / `“...”`.
- `Cite` → unwraps and converts its rendered inline content.
- `LineBreak` → space; `Superscript`, `Subscript`, `Strikeout`, `Underline`, `SmallCaps` → unwrap text (formatting dropped, as Verso has no native equivalents).

**Pandoc Markdown**

```markdown
_em_ **bold** ``a`b`` `<b>raw</b>`{=html} $x + y$ $$z^2$$

"hi" 'lo' x^2^ y~i~ ~~old~~ [sc]{.smallcaps}
```

**Verso**

```lean
_em_ *bold* ``a`b`` `<b>raw</b>` $`x + y` $$`z^2`

“hi” ‘lo’ x2 yi old sc
```

### Links and cross-references

Only `#fragment` destinations are treated as intra-document cross-references. All other destinations emit ordinary `[text](url)` links verbatim (falling back to escaped `url` if `text` is empty). Non-empty `title` is preserved as `(title := "...")`, and attributed links wrap in `{span}`.

A document-wide pre-scan classifies every declared anchor before rendering, so forward and unprefixed references resolve to the exact target domain:

- Declared top-level `Header` (or unresolved `#sec-*` / `#sec:*`) → `{ref "<id>"}[text]` (resolving against `VersoManual`'s section tags)
- Any other declared anchor (including nested `Header`s) or unresolved `#<id>` → `{ref "<id>" (domain := pandocAnchor)}[text]`
- Anything else → `[text](url)`

**Pandoc Markdown**

```markdown
[ext](https://example.com) [sec](#sec-one) [fig](#fig-1) [other](other.qmd#lem-zero)
```

**Verso**

```lean
[ext](https://example.com) {ref "sec-one"}[sec] {ref "fig-1" (domain := pandocAnchor)}[fig] [other](other.qmd#lem-zero)
```

### Footnotes

[Footnotes](https://pandoc.org/MANUAL.html#footnotes) (`Note`) emit `[^n]` inline and append `[^n]: ...` definitions at the end of the document, flattening multi-paragraph notes into inlines (Verso footnote definitions hold inline content).

**Pandoc Markdown**

```markdown
Text with a note.[^1]

[^1]: First paragraph.

    Second paragraph.
```

**Verso**

```lean
Text with a note.[^1]

[^1]: First paragraph. Second paragraph.
```

---

## `filters/verso-blueprint.lua`: VersoBlueprint specialization

Composes `verso.lua` and specializes theorems, proofs, and theorem cross-references for [VersoBlueprint](https://github.com/leanprover/verso-blueprint/blob/main/doc/GETTING_STARTED.md#choose-labels-first).

### Theorems, proofs, and cross-references

Upstream Pandoc extensions—such as [Quarto](https://quarto.org/), [pandoc-crossref](https://github.com/lierdakil/pandoc-crossref), and LaTeX `amsthm`—represent theorems and proofs as attributed `Div`s and rewrite source cross-references (`@thm-1`, `\ref{thm:1}`) into internal `#fragment` links in the Pandoc AST. `verso-blueprint.lua` maps them as follows:

- **Theorems / statements**: A `Div` whose `id` prefix (before `-` or `:`) is `def`, `prp`, `lem`, `thm`, or `cor`, or whose `classes` contain `definition`, `proposition`, `lemma`, `corollary`, or `theorem` (specific subclasses checked before `theorem`) emits `:::definition`, `:::proposition`, `:::lemma_`, `:::theorem`, or `:::corollary`. An unlabeled statement raises an error; a duplicate statement ID emits a `pandoc.log.warn` diagnostic and falls back to `:::div` (with its duplicate anchor dropped). Content is converted transparently.
- **Proofs**: A `Div` with class `proof` (and not `remark` or `solution`) emits `:::proof "<statement-id>"`. Proofs nested inside a statement bind to that enclosing statement and are emitted immediately after it. Non-nested proofs resolve a preceding statement in priority order (VersoBlueprint requires statements to precede their proofs):
  1. Explicit `of="<statement-id>"` attribute (optional leading `#` stripped);
  2. First internal `#fragment` link to a preceding statement inside the proof's title element (a leading `Header`, or a leading `Span.proof-title`, `Emph`, or `Strong` of the first paragraph — covering Quarto's `## Proof of @thm-...`, LaTeX's `\begin{proof}[Proof of Theorem~\ref{...}]`, and Markdown proof headings);
  3. Immediately preceding unproved statement.
  Detached proofs with no resolvable target, unknown or forward `of` targets, or extra proofs targeting an already-proved statement emit a `pandoc.log.warn` diagnostic and fall back to `:::div +proof`.
- **Theorem cross-references**: Intra-document `#fragment` links matching any declared statement ID in the document (forward or backward, prefixed or unprefixed)—or an unresolved `#fragment` with a statement prefix (`def`/`prp`/`lem`/`thm`/`cor` + `-`/`:`)—emit `{bpref "<id>"}[text]`.

**Pandoc Markdown (post-extension AST)**

```markdown
:::: {#thm-1 .theorem}
[**Theorem 1**]{.theorem-title} Every natural number $n$ satisfies $n + 0 = n$.

::: {.proof}
[_Proof._]{.proof-title} By induction.
:::
::::

::: {#rem-1 .proof .remark}
See [Theorem 1](#thm-1) and [Intro](#sec-intro).
:::
```

**Verso**

```lean
:::theorem "thm-1"
{span +«theorem-title»}[*Theorem 1*] Every natural number $`n` satisfies $`n + 0 = n`.
:::

:::proof "thm-1"
{span +«proof-title»}[_Proof._] By induction.
:::

:::div "rem-1" +proof +remark
See {bpref "thm-1"}[Theorem 1] and {ref "sec-intro"}[Intro].
:::
```

### External blueprint attachment (`blueprint_attach`)

[`PandocVerso/Attach.lean`](../PandocVerso/Attach.lean) provides a Lean 4 command for attaching formalization metadata to blueprint labels declared in generated Verso files without modifying either the generated prose or the Lean library modules:

```lean
blueprint_attach "<label>"
  (lean := <decl>)              -- optional: Lean constant name
  (uses := ["<l1>", ...])       -- optional: explicit statement dependencies
  (proofUses := ["<l2>", ...])  -- optional: explicit proof dependencies
  (autoDeps := <true|false>)    -- optional: auto-infer uses/proofUses from <decl>
```

Options may appear in any order and are all optional:

- When `(lean := <decl>)` is provided, `blueprint_attach` resolves `<decl>` in the current Lean environment, snapshots its declaration info and rendered docstring via `Informal.registerExternalRefAtCurrentDir`, and—unless `(autoDeps := false)` or `weak.verso.blueprint.autoDeps` is disabled—automatically infers `uses` and `proofUses` via `Informal.DependencyAnalysis.inferDeclUses` (explicit `uses` / `proofUses` are merged with inferred ones).
- When `(lean := ...)` is omitted, `blueprint_attach` records informal `uses` / `proofUses` edges for an unformalized node.
- Metadata is contributed into `VersoBlueprint`'s environment via `Informal.Environment.contributeRecord` / `contribute`, merging cleanly with the statement and proof prose emitted by `verso-blueprint.lua`.

See [`examples/edge-cases/blueprint-attach/expected.lean`](../examples/edge-cases/blueprint-attach/expected.lean) for a complete runnable example.
