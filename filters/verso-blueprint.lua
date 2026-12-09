-- Pandoc 3 Custom Lua Writer for VersoBlueprint (Layer 2).
-- Composes `verso.lua` (Layer 1); see `docs/spec.md` for binding rules.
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
    if first_inline and (first_inline.t == "Emph" or first_inline.t == "Strong"
        or (first_inline.t == "Span" and first_inline.classes:includes("proof-title"))) then
      return first_statement_link(first_inline.content, statements)
    end
  end
  return nil
end

local function bind_proof(el, target, ctx, super)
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

local M = {}

function M.make_writer(overrides)
  overrides = overrides or {}
  local user_block = overrides.Block or {}
  local user_resolve_link = overrides.resolve_link

  return verso.make_writer({
    init = function(ctx)
      ctx.last_statement = nil
      ctx.statements = {} -- id -> false (unproved) | true (proved)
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
            return super(pandoc.Div(el.content, pandoc.Attr("", el.classes, el.attributes)))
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
          for _, proof in ipairs(nested_proofs) do
            parts[#parts + 1] = bind_proof(proof, el.identifier, ctx, super)
          end
          ctx.last_statement = #nested_proofs == 0 and el.identifier or nil
          return table.concat(parts, "\n\n")
        end

        if is_proof(el) then
          local target
          local explicit_of = el.attributes["of"]
          if explicit_of and explicit_of ~= "" then
            target = explicit_of:gsub("^#", "")
            if ctx.statements[target] == nil then
              pandoc.log.warn("proof 'of' target '" .. target .. "' is not a preceding statement; keeping as div")
              ctx.last_statement = nil
              return super(el)
            end
          else
            target = proof_title_target(el, ctx.statements) or ctx.last_statement
          end
          ctx.last_statement = nil
          if target then
            return bind_proof(el, target, ctx, super)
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
