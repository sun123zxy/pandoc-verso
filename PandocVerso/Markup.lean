module

public import VersoManual

open Lean Verso Doc Elab ArgParse
open Verso.Genre Manual

namespace PandocVerso

public abbrev Attributes := Array (String × String)

public meta structure ContainerArgs where
  args : Array Doc.Arg

public meta instance {m} : FromArgs ContainerArgs m where
  fromArgs := ContainerArgs.mk <$> .remaining

private meta def ContainerArgs.resolve (cfg : ContainerArgs) : DocElabM (String × Attributes) := do
  let mut sourceId := none
  let mut classes := #[]
  let mut attrs := #[]
  for arg in cfg.args do
    match arg with
    | .anon (.str value) =>
      if sourceId.isSome then throwErrorAt value "Expected only one container ID"
      sourceId := some value.getString
    | .flag _ name true =>
      classes := classes.push (name.getId.toString (escape := false))
    | .named _ name (.str value) =>
      attrs := attrs.push (name.getId.toString (escape := false), value.getString)
    | _ => throwErrorAt arg.syntax "Expected an ID string, a +class flag, or a named string attribute"
  unless classes.isEmpty do
    attrs := attrs.push ("class", String.intercalate " " classes.toList)
  let some id := sourceId | return ("", attrs)
  return (id, attrs.push ("id", id))

private def withId (attributes : Attributes) (generatedId : Option String) : Attributes :=
  match generatedId with
  | none => attributes
  | some htmlId => (attributes.filter (·.1 != "id")).push ("id", htmlId)

public section

block_extension Block.pandocDiv (key : String) (attributes : Attributes) where
  data := toJson (key, attributes)
  traverse id data _ := do
    let .ok ((key, _) : String × Attributes) := fromJson? data
      | return none
    unless key.isEmpty do
      let path := (← read).path
      let _ ← externalTag id path key
      modify (·.saveDomainObject `pandocAnchor key id)
    return none
  toHtml :=
    open Verso.Doc.Html in
    some <| fun _ go id data contents => do
      let .ok ((_, attrs) : String × Attributes) := fromJson? data
        | return .empty
      let externalId := (← HtmlT.state).externalTags[id]?.map (·.htmlId.toString)
      return .element "div" (withId attrs externalId) (.seq (← contents.mapM go))
  toTeX := some <| fun _ go _ _ contents => return .seq (← contents.mapM go)

inline_extension Inline.pandocSpan (key : String) (attributes : Attributes) where
  data := toJson (key, attributes)
  traverse id data _ := do
    let .ok ((key, _) : String × Attributes) := fromJson? data
      | return none
    unless key.isEmpty do
      let path := (← read).path
      let _ ← externalTag id path key
      modify (·.saveDomainObject `pandocAnchor key id)
    return none
  toHtml :=
    open Verso.Doc.Html in
    some <| fun go id data contents => do
      let .ok ((_, attrs) : String × Attributes) := fromJson? data
        | return .empty
      let externalId := (← HtmlT.state).externalTags[id]?.map (·.htmlId.toString)
      return .element "span" (withId attrs externalId) (.seq (← contents.mapM go))
  toTeX := some <| fun go _ _ contents => return .seq (← contents.mapM go)

end

@[directive]
public meta def div : DirectiveExpanderOf ContainerArgs
  | cfg, contents => do
    let (key, attrs) ← cfg.resolve
    let blocks ← contents.mapM elabBlock
    ``(Verso.Doc.Block.other (Block.pandocDiv $(quote key) $(quote attrs)) #[$blocks,*])

@[role]
public meta def span : RoleExpanderOf ContainerArgs
  | cfg, contents => do
    let (key, attrs) ← cfg.resolve
    let inlines ← contents.mapM elabInline
    ``(Verso.Doc.Inline.other (Inline.pandocSpan $(quote key) $(quote attrs)) #[$inlines,*])

end PandocVerso
