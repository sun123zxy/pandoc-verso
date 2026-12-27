module

public import VersoBlueprint
public import VersoBlueprint.Site
public import PandocVerso

open Verso.Genre Verso.Genre.Manual Informal PandocVerso

namespace ModuleSystemEdgeCase

public theorem add_zero_right (n : Nat) : n + 0 = n := Nat.add_zero n

end ModuleSystemEdgeCase

blueprint_attach "thm-add-zero" (lean := ModuleSystemEdgeCase.add_zero_right)

#doc (Manual) "Module System Edge Case" =>

:::div "sec-intro" +note
Checking {span "sp-1" +em}[module] compatibility.
:::

:::theorem "thm-add-zero"
For any natural number $n$, $n + 0 = n$.
:::
