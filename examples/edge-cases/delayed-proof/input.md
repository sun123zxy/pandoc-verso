::: {#thm-main .theorem}
Main theorem statement.
:::

::: {#lem-helper .lemma}
Helper lemma statement.
:::

::: {#prp-hdr .proposition}
Proposition proved under a heading.
:::

::: {#main_result .theorem}
Prefix-less theorem statement.
:::

::: {#thm-attr .theorem}
Theorem proved via `of` attribute.
:::

::: {#thm-hash .theorem}
Theorem proved via `#`-prefixed `of` attribute.
:::

::: {#lem-body .lemma}
Unproved lemma cited inside another proof's body.
:::

::: {#thm-imm .theorem}
Theorem proved immediately below.
:::

::: {.proof}
*Proof.* By [the unproved lemma](#lem-body), the result follows.
:::

::: {#lem-unproved .lemma}
Unproved lemma right before a titled delayed proof.
:::

::: {.proof}
*Proof of [Main Theorem](#thm-main).* Title link takes precedence over the preceding lemma.
:::

::: {.proof}
[_Proof_ (Proof of [Helper Lemma](#lem-helper)). ]{.proof-title}Quarto-style proof title.
:::

::: {.proof}
## Proof of [Proposition](#prp-hdr)

Markdown heading proof title.
:::

::: {.proof}
*Proof of [Main Result](#main_result).* Prefix-less theorem resolved via seen statements.
:::

::: {.proof of="thm-attr"}
Bound explicitly by `of`.
:::

::: {.proof of="#thm-hash"}
Bound explicitly by `#`-prefixed `of`.
:::

::: {.proof}
*Proof of [Main Theorem](#thm-main).* Duplicate proof via title link.
:::

::: {.proof of="thm-attr"}
Duplicate proof via `of`.
:::

::: {.proof of="thm-missing"}
Unknown `of` target.
:::

::: {.proof}
*Proof.* Detached proof citing [unproved lemma](#lem-body) only in its body.
:::

::: {#thm-main .theorem}
Duplicate statement with same ID degrades to a plain div.
:::
