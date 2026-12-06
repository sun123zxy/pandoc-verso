import VersoBlueprint
import PandocVerso

open Verso.Genre Verso.Genre.Manual Informal PandocVerso

namespace AttachEdgeCase

/-- A natural number `n` is even if `n = 2 * k` for some `k`. -/
def IsEven (n : Nat) : Prop :=
  ∃ k : Nat, n = 2 * k

/-- The sum of two even natural numbers is even. -/
theorem isEven_add {m n : Nat} (hm : IsEven m) (hn : IsEven n) : IsEven (m + n) := by
  rcases hm with ⟨a, rfl⟩
  rcases hn with ⟨b, rfl⟩
  exact ⟨a + b, by omega⟩

end AttachEdgeCase

blueprint_attach "def-even" (lean := AttachEdgeCase.IsEven)
blueprint_attach "thm-even-add" (lean := [AttachEdgeCase.isEven_add]) (uses := ["def-even"]) (autoDeps := true)
blueprint_attach "thm-future" (uses := ["thm-even-add"]) (proofUses := ["def-even"])

#doc (Manual) "Blueprint Attach Edge Case" =>

:::definition "def-even"
A natural number is even.
:::

:::theorem "thm-even-add"
The sum of two even numbers is even.
:::

:::proof "thm-even-add"
Add the two witnesses.
:::

:::theorem "thm-future"
An unformalized downstream theorem with manual dependencies.
:::
