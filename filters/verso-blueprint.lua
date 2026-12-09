-- Pandoc 3 Custom Lua Writer for VersoBlueprint (Layer 2).
-- Composes `verso.lua` (Layer 1) and specializes:
--   1. Statement Divs (definition, proposition, lemma, theorem, corollary) -> VersoBlueprint directives
--   2. Proof Divs -> `:::proof "<target-statement-id>"`, resolving a preceding statement by:
--      (a) explicit `of="<id>"` attribute (optional leading `#` stripped),
--      (b) first internal `#fragment` link to a preceding statement inside the proof title
--          (leading `Header`, or leading `Span.proof-title` / `Emph` / `Strong` of first paragraph),
--      (c) immediately preceding unproved statement (or enclosing statement for nested proofs).
--      Detached, unknown, or duplicate proofs stay `:::div +proof` with a warning.
--   3. Intra-document statement Links -> `{bpref "<id>"}[...]`
--
-- Usage:
--   pandoc --from=json --to=filters/verso-blueprint.lua notes.json
--   pandoc --from=json --to=filters/verso-blueprint.lua --standalone notes.json

local script_dir = debug.getinfo(1, "S").source:match("^@(.*/)") or "./"
local verso = dofile(script_dir .. "verso.lua")
local h = verso.helpers

local STATEMENTS = {
  def = "definition",
  prp = "proposition",
  lem = "lemma_",
  thm = "theorem",
  cor = "corollary",
}

local STATEMENT_CLASSES = {
  { "definition", "definition" },
  { "proposition", "proposition" },
  { "lemma", "lemma_" },
  { "corollary", "corollary" },
  { "theorem", "theorem" },
}

local function label_prefix(label)
  return label:match("^([a-z]+)[:-].+")
end

local function statement_kind(block)
  local by_prefix = STATEMENTS[label_prefix(block.identifier)]
  if by_prefix then
    return by_prefix
  end
  for _, entry in ipairs(STATEMENT_CLASSES) do
    if block.classes:includes(entry[1]) then
      return entry[2]
    end
  end
  return nil
end

local function is_proof(block)
  return block.t == "Div"
    and block.classes:includes("proof")
    and not block.classes:includes("remark")
    and not block.classes:includes("solution")
end

-- Find the first internal `#fragment` Link pointing to a seen statement in `inlines`.
local function first_statement_link(inlines, statements)
  for _, el in ipairs(inlines) do
    if el.t == "Link" then
      local raw_frag = el.target:match("^#(.+)$")
      if raw_frag then
        local frag = h.unescape_url(raw_frag)
        if statements[frag] ~= nil then
          return frag
        end
      end
    elseif el.t == "Emph" or el.t == "Strong" or el.t == "Span"
        or el.t == "Quoted" or el.t == "SmallCaps" or el.t == "Underline"
        or el.t == "Strikeout" or el.t == "Superscript" or el.t == "Subscript"
        or el.t == "Cite" then
      local found = first_statement_link(el.content, statements)
      if found then
        return found
      end
    end
  end
  return nil
end

-- Extract an explicit target statement from a proof Div's title element:
--   - Leading `Header` (e.g. Markdown `## Proof of [Theorem 1](#thm-1)`), or
--   - Leading `Span.proof-title` (Quarto), `Emph` (Pandoc LaTeX `\begin{proof}[...]`),
--     or `Strong` of the first `Para`/`Plain`.
local function proof_title_target(div, statements)
  local first_block = div.content[1]
  if not first_block then
    return nil
  end
  if first_block.t == "Header" then
    return first_statement_link(first_block.content, statements)
  end
  if first_block.t == "Para" or first_block.t == "Plain" then
    local first_inline = first_block.content[1]
    if not first_inline then
      return nil
    end
    if first_inline.t == "Emph" or first_inline.t == "Strong"
        or (first_inline.t == "Span" and first_inline.classes:includes("proof-title")) then
      return first_statement_link(first_inline.content, statements)
    end
  end
  return nil
end

local M = {}

function M.make_writer(overrides)
  overrides = overrides or {}
  local user_block = overrides.Block or {}
  local user_resolve_link = overrides.resolve_link

  return verso.make_writer({
    init = function(ctx)
      ctx.last_statement = nil
      -- Tri-state map for preceding statement IDs:
      --   nil   = not seen as a statement
      --   false = seen, not yet proved
      --   true  = seen and already proved
      ctx.statements = {}
      if overrides.init then
        overrides.init(ctx)
      end
    end,

    after_block = function(b, s, ctx)
      if s ~= "" and not (b.t == "Div" and statement_kind(b)) then
        ctx.last_statement = nil
      end
      if overrides.after_block then
        overrides.after_block(b, s, ctx)
      end
    end,

    standalone_header = overrides.standalone_header or function(ctx)
      return table.concat({
        "import VersoBlueprint",
        "import PandocVerso.Markup",
        "",
        "open Verso.Genre Verso.Genre.Manual Informal PandocVerso",
        "",
        "#doc (Manual) " .. h.quote_lean_string(ctx.title) .. " =>",
      }, "\n")
    end,

    resolve_link = function(fragment, shown, ctx, super)
      if user_resolve_link then
        return user_resolve_link(fragment, shown, ctx, super)
      end
      if ctx.statements[fragment] ~= nil or STATEMENTS[label_prefix(fragment)] then
        return h.make_role("bpref " .. h.quote_lean_string(fragment), shown)
      end
      return super(fragment, shown)
    end,

    Block = {
      Div = function(el, ctx, super)
        if user_block.Div then
          return user_block.Div(el, ctx, super)
        end
        local kind = statement_kind(el)
        if kind then
          assert(el.identifier ~= "", "unlabeled " .. kind .. " environment")
          if ctx.statements[el.identifier] ~= nil then
            pandoc.log.warn("duplicate statement '" .. el.identifier .. "'; keeping as div")
            ctx.last_statement = nil
            local stripped = pandoc.Attr("", el.classes, el.attributes)
            return super(pandoc.Div(el.content, stripped))
          end
          ctx.claim_anchor(el.attr)
          ctx.statements[el.identifier] = false
          local body_blocks = {}
          local nested_proofs = {}
          for _, child in ipairs(el.content) do
            if is_proof(child) then
              nested_proofs[#nested_proofs + 1] = child
            else
              body_blocks[#body_blocks + 1] = child
            end
          end
          local parts = {
            h.make_directive(
              kind .. " " .. h.quote_lean_string(el.identifier),
              ctx.render_blocks(body_blocks, false)
            ),
          }
          if #nested_proofs >= 1 then
            ctx.statements[el.identifier] = true
            parts[#parts + 1] = h.make_directive(
              "proof " .. h.quote_lean_string(el.identifier),
              ctx.render_blocks(nested_proofs[1].content, false)
            )
            for i = 2, #nested_proofs do
              pandoc.log.warn("extra proof for already-proved statement '" .. el.identifier .. "'; keeping as div")
              parts[#parts + 1] = super(nested_proofs[i])
            end
            ctx.last_statement = nil
          else
            ctx.last_statement = el.identifier
          end
          return table.concat(parts, "\n\n")
        end

        if is_proof(el) then
          local explicit_of = el.attributes["of"]
          if explicit_of and explicit_of ~= "" then
            local target = explicit_of:gsub("^#", "")
            ctx.last_statement = nil
            if ctx.statements[target] == nil then
              pandoc.log.warn("proof 'of' target '" .. target .. "' is not a preceding statement; keeping as div")
              return super(el)
            end
            if ctx.statements[target] then
              pandoc.log.warn("extra proof for already-proved statement '" .. target .. "'; keeping as div")
              return super(el)
            end
            ctx.statements[target] = true
            return h.make_directive(
              "proof " .. h.quote_lean_string(target),
              ctx.render_blocks(el.content, false)
            )
          end

          local title_target = proof_title_target(el, ctx.statements)
          if title_target then
            ctx.last_statement = nil
            if ctx.statements[title_target] then
              pandoc.log.warn("extra proof for already-proved statement '" .. title_target .. "'; keeping as div")
              return super(el)
            end
            ctx.statements[title_target] = true
            return h.make_directive(
              "proof " .. h.quote_lean_string(title_target),
              ctx.render_blocks(el.content, false)
            )
          end

          if ctx.last_statement and not ctx.statements[ctx.last_statement] then
            local target = ctx.last_statement
            ctx.statements[target] = true
            ctx.last_statement = nil
            return h.make_directive(
              "proof " .. h.quote_lean_string(target),
              ctx.render_blocks(el.content, false)
            )
          end
          pandoc.log.warn("detached proof has no immediately preceding unproved statement; keeping as div")
          return super(el)
        end

        return super(el)
      end,
    },
  })
end

function Template()
  return "$body$"
end

Writer = M.make_writer()

return M
