import Lean
import VersoBlueprint.DependencyAnalysis
import VersoBlueprint.Environment
import VersoBlueprint.ExternalRefSnapshot
import VersoBlueprint.LabelNameParsing

/-!
# External Blueprint Attachment Command

Provides `blueprint_attach` for attaching compiled Lean declarations and/or
informal dependency edges (`uses`, `proofUses`) to an existing VersoBlueprint
label from a separate Blueprint module (without modifying read-only generated
documents or coupling the Lean library to `VersoBlueprint`).

```lean
blueprint_attach "def-even" (lean := Library.IsEven)
blueprint_attach "thm-even-add" (lean := [Library.isEven_add]) (uses := ["def-even"])
blueprint_attach "thm-future" (uses := ["thm-even-add"]) (proofUses := ["lem-aux"])
```
-/

namespace PandocVerso

open Lean Lean.Elab Lean.Elab.Command

declare_syntax_cat blueprintAttachOption
syntax (name := blueprintAttachLeanList) "(" &"lean" " := " "[" ident,* "]" ")" : blueprintAttachOption
syntax (name := blueprintAttachLeanOne) "(" &"lean" " := " ident ")" : blueprintAttachOption
syntax (name := blueprintAttachUses) "(" &"uses" " := " "[" str,* "]" ")" : blueprintAttachOption
syntax (name := blueprintAttachProofUses) "(" &"proofUses" " := " "[" str,* "]" ")" : blueprintAttachOption
syntax (name := blueprintAttachAutoDeps) "(" &"autoDeps" " := " ident ")" : blueprintAttachOption

/--
Attach compiled Lean declarations and/or dependency edges to an existing
VersoBlueprint node without supplying an authored statement body.
-/
syntax (name := blueprintAttachCmd)
  "blueprint_attach" ppSpace str (ppSpace blueprintAttachOption)* : command

private structure AttachConfig where
  decls : Array (Name × Syntax) := #[]
  uses : Array Informal.Data.UseRef := #[]
  proofUses : Array Informal.Data.UseRef := #[]
  autoDeps : Option Bool := none

private def parseLabelStr (s : TSyntax `str) : Informal.Data.Label :=
  Informal.LabelNameParsing.parse s.getString

private def pushUniqueUseRef (refs : Array Informal.Data.UseRef) (ref : Informal.Data.UseRef) :
    Array Informal.Data.UseRef :=
  if refs.any (·.label == ref.label) then refs else refs.push ref

private def appendUniqueUseRefs (base extra : Array Informal.Data.UseRef) :
    Array Informal.Data.UseRef :=
  extra.foldl pushUniqueUseRef base

private def elabAttachOptions (opts : Array (TSyntax `blueprintAttachOption)) :
    CoreM AttachConfig := do
  let mut cfg : AttachConfig := {}
  for opt in opts do
    match opt with
    | `(blueprintAttachOption| (lean := [$[$ids:ident],*])) =>
      for id in ids do
        let decl ← Lean.Elab.realizeGlobalConstNoOverloadWithInfo id
        cfg := { cfg with decls := cfg.decls.push (decl.eraseMacroScopes, id.raw) }
    | `(blueprintAttachOption| (lean := $id:ident)) =>
      let decl ← Lean.Elab.realizeGlobalConstNoOverloadWithInfo id
      cfg := { cfg with decls := cfg.decls.push (decl.eraseMacroScopes, id.raw) }
    | `(blueprintAttachOption| (uses := [$[$ls:str],*])) =>
      for l in ls do
        cfg := { cfg with uses := pushUniqueUseRef cfg.uses { label := parseLabelStr l } }
    | `(blueprintAttachOption| (proofUses := [$[$ls:str],*])) =>
      for l in ls do
        cfg := { cfg with proofUses := pushUniqueUseRef cfg.proofUses { label := parseLabelStr l } }
    | `(blueprintAttachOption| (autoDeps := $id:ident)) =>
      match id.getId with
      | `true => cfg := { cfg with autoDeps := some true }
      | `false => cfg := { cfg with autoDeps := some false }
      | _ => throwErrorAt id "expected 'true' or 'false' for 'autoDeps'"
    | _ => throwErrorAt opt "unsupported option in 'blueprint_attach'"
  return cfg

@[command_elab blueprintAttachCmd]
def elabBlueprintAttach : CommandElab := fun stx => do
  match stx with
  | `(command| blueprint_attach $labelStx:str $[$optStxs:blueprintAttachOption]*) =>
    liftCoreM do
      let label := (parseLabelStr labelStx).eraseMacroScopes
      let cfg ← elabAttachOptions optStxs
      if cfg.decls.isEmpty && cfg.uses.isEmpty && cfg.proofUses.isEmpty then
        throwErrorAt stx "'blueprint_attach' requires at least one of 'lean', 'uses', or 'proofUses'"

      let env ← getEnv
      let opts ← getOptions
      let some position := stx.getPos?
        | throwError "'blueprint_attach' requires a stable source position"
      let source ← Informal.Data.SourceLocation.ofSyntax? stx

      if cfg.decls.isEmpty then
        let _ ← Informal.Environment.contribute label {
          statementUses := cfg.uses
          proofUses := cfg.proofUses
        }
      else
        for ((decl, declRef), slot) in cfg.decls.zipIdx do
          let some info := env.find? decl
            | throwErrorAt declRef "unknown declaration '{decl}'"
          match Informal.Data.ConstantInfo.blueprintNodeKind? info with
          | some _ => pure ()
          | none =>
            throwErrorAt declRef
              "invalid 'blueprint_attach' target '{decl}': expected a definition-like declaration or theorem, got {Informal.Data.ConstantInfo.blueprintKindText info}"

          let inferred ←
            if Informal.DependencyAnalysis.enabled opts cfg.autoDeps then
              Informal.DependencyAnalysis.infer decl info
            else
              pure {}

          let inferredStmtRefs : Array Informal.Data.UseRef :=
            inferred.statement.map fun lbl => { label := lbl, origin := .automatic }
          let stmtUses :=
            if slot == 0 then appendUniqueUseRefs inferredStmtRefs cfg.uses
            else inferredStmtRefs
          let stmtLabels := Informal.Data.UseRef.labels stmtUses
          let proofInferredRefs : Array Informal.Data.UseRef :=
            inferred.proof.filter (fun lbl => !stmtLabels.contains lbl)
              |>.map fun lbl => { label := lbl, origin := .automatic }
          let proofUses :=
            if slot == 0 then appendUniqueUseRefs proofInferredRefs cfg.proofUses
            else proofInferredRefs

          let extRef ← Informal.externalRefSnapshotAtCurrentDir opts
            (Informal.Data.ExternalRef.ofName decl .blueprintAttr)

          let fact : Informal.Contributions.Record := {
            id := {
              moduleName := ← getMainModule
              producer := `pandoc_verso.blueprint_attach
              subject := decl
              site := position.byteIdx
              slot := slot
            }
            label
            references := #[extRef]
            priority := none
            source
          }
          let _ ← Informal.Environment.contributeRecord fact {
            statementUses := stmtUses
            proofUses := proofUses
          }
  | _ => throwUnsupportedSyntax

end PandocVerso
