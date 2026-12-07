import VersoBlueprint
import PandocVerso.Markup

open Verso.Genre Verso.Genre.Manual Informal PandocVerso

#doc (Manual) "input" =>

:::theorem "thm-main"
*Theorem 1* (Main).  _Every integer is even or odd._
:::

:::div "exm-zero" +example
*Example 1* (Zero).  _Zero is even._
:::

See Theorem {span (reference := "thm-main") («reference-type» := "ref")}[{bpref "thm-main"}[1]] and Example {span (reference := "exm-zero") («reference-type» := "ref")}[{ref "exm-zero" (domain := pandocAnchor)}[1]].
