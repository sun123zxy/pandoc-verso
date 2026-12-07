-- Pandoc 3 Custom Lua Writer for VersoBlueprint (Layer 2).
-- Composes `verso.lua` (Layer 1) and specializes:
--   1. Statement Divs (definition, proposition, lemma, theorem, corollary) -> VersoBlueprint directives
--   2. Proof Divs -> `:::proof "<preceding-statement-id>"` when immediately following an unproved statement
--      (lifting nested proofs after their statement; detached proofs stay `:::div +proof` with a warning)
--   3. Intra-document statement Links (`#def-*`, `#lem-*`, `#prp-*`, `#thm-*`, `#cor-*`) -> `{bpref "<id>"}[...]`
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

local M = {}

function M.make_writer(overrides)
  overrides = overrides or {}
  local user_block = overrides.Block or {}
  local user_resolve_link = overrides.resolve_link

  return verso.make_writer({
    init = function(ctx)
      ctx.last_statement = nil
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
      if STATEMENTS[label_prefix(fragment)] then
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
          ctx.claim_anchor(el.attr)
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
          if ctx.last_statement then
            local target = ctx.last_statement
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
