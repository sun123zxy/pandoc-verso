module

public meta import Lean
public meta import VersoBlueprint.DependencyAnalysis
public meta import VersoBlueprint.Environment
public meta import VersoBlueprint.ExternalRefSnapshot
public meta import VersoBlueprint.LabelNameParsing
public meta import VersoBlueprint.Validation.Lean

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

public section

namespace PandocVerso

open Lean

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

end PandocVerso

end

public meta section

namespace PandocVerso

open Lean Lean.Elab Lean.Elab.Command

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

private def elabAttachOptions (opts : Array (TSyntax `blueprintAttachOption)) :
    CoreM AttachConfig := do
  let mut cfg : AttachConfig := {}
  for opt in opts do
    match opt with
    | `(blueprintAttachOption| (lean := [$[$ids:ident],*])) =>
      for id in ids do
        let decl ← Lean.Elab.realizeGlobalConstNoOverloadWithInfo id
        if decl.hasMacroScopes then
          throwErrorAt id "Cannot attach a hidden macro-generated declaration. Pass an explicit declaration name to the macro."
        cfg := { cfg with decls := cfg.decls.push (decl, id.raw) }
    | `(blueprintAttachOption| (lean := $id:ident)) =>
      let decl ← Lean.Elab.realizeGlobalConstNoOverloadWithInfo id
      if decl.hasMacroScopes then
        throwErrorAt id "Cannot attach a hidden macro-generated declaration. Pass an explicit declaration name to the macro."
      cfg := { cfg with decls := cfg.decls.push (decl, id.raw) }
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
      let moduleName ← getMainModule

      if cfg.decls.isEmpty then
        let project ← Informal.Environment.sourceProject
        let base : Informal.Realizations.RealizationBase := ⟨label, project, `verso⟩
        let stmtKey := base.keyFor `statement
        let proofKey := base.keyFor `proof
        let manualUses :=
          (Informal.SourceData.usesFor stmtKey .statement cfg.uses ++
            Informal.SourceData.usesFor proofKey .complete cfg.proofUses).filter
            (Informal.SourceData.allowsDependency base #[] ·.target)
        let planning : Array (Informal.Realizations.RealizationKey × Informal.Realizations.Context) :=
          (if manualUses.any (·.source == stmtKey) then #[(stmtKey, .prose project)] else #[]) ++
          (if manualUses.any (·.source == proofKey) then #[(proofKey, .prose project)] else #[])
        let _ ← Informal.Environment.contribute label {
          planning
          uses := manualUses
        }
      else
        let autoDepsEnabled := Informal.DependencyAnalysis.enabled opts cfg.autoDeps
        let expandHelpers := Informal.DependencyAnalysis.verso.blueprint.autoDeps.expandUntagged.get opts
        for ((decl, declRef), slot) in cfg.decls.zipIdx do
          let some info := env.find? decl
            | throwErrorAt declRef "unknown declaration '{decl}'"
          match Informal.Data.ConstantInfo.blueprintNodeKind? info with
          | some _ => pure ()
          | none =>
            throwErrorAt declRef
              "invalid 'blueprint_attach' target '{decl}': expected a definition-like declaration or theorem, got {Informal.Data.ConstantInfo.blueprintKindText info}"

          let (base, context) ← Informal.Environment.nativeOwner label decl
          let roles ← Informal.Validation.NativeLean.declarationRoles info
          let bodyRole := Informal.Validation.NativeLean.roleForAxis roles `proof
          let proofRole := if bodyRole == .statement then `proof else bodyRole.toName

          let uses :=
            if slot == 0 then
              (Informal.SourceData.usesFor (base.keyFor `statement) .statement cfg.uses ++
                Informal.SourceData.usesFor (base.keyFor proofRole) .complete cfg.proofUses).filter
                (Informal.SourceData.allowsDependency base #[] ·.target)
            else
              #[]
          let planning : Array (Informal.Realizations.RealizationKey × Informal.Realizations.Context) :=
            if uses.any (·.source == base.keyFor `proof) && !roles.contains .proof then
              #[(base.keyFor `proof, context)]
            else
              #[]
          let autoDeps : Array Informal.SourceData.AutoDepSpec :=
            if autoDepsEnabled then
              #[{
                base
                decls := #[{ name := decl, bodyRole := bodyRole.toName }]
                expandHelpers
              }]
            else
              #[]

          let extRef ← Informal.registerExternalRefAtCurrentDir opts
            (Informal.Data.ExternalRef.ofName decl .blueprintAttr)

          let fact : Informal.Contributions.Record := {
            id := {
              moduleName
              producer := `pandoc_verso.blueprint_attach
              subject := decl
              site := position.byteIdx
              slot := slot
            }
            label
            nativeAssociations := #[{
              realization := base
              context
              placement := `statement
              reference := extRef
            }]
            priority := none
            source
          }
          let _ ← Informal.Environment.contributeRecord fact {
            planning
            uses
            autoDeps
          }
  | _ => throwUnsupportedSyntax

end PandocVerso
