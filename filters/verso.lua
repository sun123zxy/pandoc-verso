-- Pandoc 3 Custom Lua Writer for Lean Verso (Layer 1: generic Pandoc AST -> Verso).
--
-- Pure single-document converter:
--   - Only `#fragment` links are treated as intra-document cross-references.
--   - All other links and asset URLs are emitted as ordinary Verso links/images.
--   - No filesystem access, no path prefixing, no hidden file-level options.
--
-- Usage:
--   pandoc --from=json --to=filters/verso.lua notes.json
--   pandoc --from=json --to=filters/verso.lua --standalone notes.json
--
-- This file also returns a module table so Layer 2 writers (such as
-- `verso-blueprint.lua`) can compose it via `dofile(...)`.

local M = {}

-- =============================================================================
-- Formatting, Escaping & Attribute Helpers
-- =============================================================================

local function unescape_url(s)
  return (s:gsub("%%(%x%x)", function(h)
    return string.char(tonumber(h, 16))
  end))
end

local function quote_lean_string(s)
  return pandoc.json.encode(s)
end

local function quote_ident(name)
  if name:match("^[%a_][%w_]*$") then
    return name
  end
  assert(not name:find("»", 1, true), "cannot quote Verso identifier containing '»': " .. name)
  return "«" .. name .. "»"
end

local function is_attributed(attr)
  if attr.identifier ~= "" then
    return true
  end
  if #attr.classes > 0 then
    return true
  end
  for _ in pairs(attr.attributes) do
    return true
  end
  return false
end

-- Emit Verso container arguments: positional `"id"`, `+class` flags, and sorted `(k := "v")`.
local function format_attrs(attr)
  local args = {}
  if attr.identifier ~= "" then
    args[#args + 1] = quote_lean_string(attr.identifier)
  end
  for _, cls in ipairs(attr.classes) do
    args[#args + 1] = "+" .. quote_ident(cls)
  end
  local named = {}
  for k, v in pairs(attr.attributes) do
    assert(not k:lower():match("^on"), "unsupported event handler attribute: " .. k)
    named[#named + 1] = "(" .. quote_ident(k) .. " := " .. quote_lean_string(v) .. ")"
  end
  table.sort(named)
  for _, item in ipairs(named) do
    args[#args + 1] = item
  end
  return #args > 0 and (" " .. table.concat(args, " ")) or ""
end

-- Wrap `body` in a `:::header ... :::` directive, lengthening the fence past any inner colons.
local function make_directive(header, body)
  local fence_len = 3
  if body ~= "" then
    for colons in ("\n" .. body):gmatch("\n[ \t]*(:+)") do
      fence_len = math.max(fence_len, #colons + 1)
    end
  end
  local fence = string.rep(":", fence_len)
  if body == "" then
    return fence .. header .. "\n" .. fence
  end
  return fence .. header .. "\n" .. body .. "\n" .. fence
end

local function make_role(header, content)
  return "{" .. header .. "}[" .. content .. "]"
end

local function escape_verso_text(s)
  return (s:gsub("[\\*_%`%[%]%{%}%$]", "\\%0"))
end

local function escape_line_start(text)
  -- Escape leading characters that start a Verso block construct.
  if text:match("^#") or text:match("^>") or text:match("^:") or text:match("^%%") then
    return "\\" .. text
  end
  if text:match("^[-+*] ") or text:match("^[-+*]$") then
    return "\\" .. text
  end
  local digits, rest = text:match("^(%d+)(%..*)$")
  if digits and (rest:match("^%. ") or rest == ".") then
    return digits .. "\\" .. rest
  end
  return text
end

local function fence_backticks(text)
  local longest = 0
  for run in text:gmatch("`+") do
    longest = math.max(longest, #run)
  end
  local fence = string.rep("`", longest + 1)
  local needs_pad = text:sub(1, 1) == "`" or text:sub(-1) == "`"
    or (text ~= "" and (text:sub(1, 1) == " " or text:sub(-1) == " "))
  if needs_pad then
    return fence .. " " .. text .. " " .. fence
  end
  return fence .. text .. fence
end

local function code_block(text)
  local longest = 2
  for run in ("\n" .. text):gmatch("\n[ \t]*(`+)") do
    longest = math.max(longest, #run)
  end
  local fence = string.rep("`", longest + 1)
  local body = text:gsub("\n+$", "")
  if body == "" then
    return fence .. "\n" .. fence
  end
  return fence .. "\n" .. body .. "\n" .. fence
end

local function escape_url(url)
  return (url:gsub("[()%s]", function(c)
    return string.format("%%%02X", string.byte(c))
  end))
end

-- Upper bound for encoded Verso slugs and `file :=` directory names
-- (well below POSIX/Windows NAME_MAX = 255, leaving room for suffixes).
local MAX_SLUG_LEN = 120

-- Mirrors Verso's `MultiVerso/Slug.lean` (`mangle` + `asSlug`), which preserves
-- only ASCII `[A-Za-z0-9_-]`, turns ASCII whitespace into `-`, maps the 16
-- symbols below to named tokens, and collapses every other character to `___`.
local VERSO_MANGLE = {
  ["<"] = "_LT_", [">"] = "_GT_", [";"] = "_SEMI_",
  ["‹"] = "_FLQ_", ["›"] = "_FRQ_", ["«"] = "_FLQQ_", ["»"] = "_FLQQ_",
  ["⟨"] = "_LANGLE_", ["⟩"] = "_RANGLE_",
  ["("] = "_LPAR_", [")"] = "_RPAR_", ["["] = "_LSQ_", ["]"] = "_RSQ_",
  ["→"] = "_ARR_", ["↦"] = "_MAPSTO_", ["⊢"] = "_VDASH_",
}

local function has_non_ascii(s)
  return s:find("[\128-\255]") ~= nil
end

local function is_valid_slug(s)
  return s ~= "" and s:match("^[A-Za-z0-9_-]+$") ~= nil
end

local function verso_slug(s)
  local parts = {}
  if utf8.len(s) then
    for _, cp in utf8.codes(s) do
      if cp <= 0x7f then
        local ch = string.char(cp)
        if ch:match("^[A-Za-z0-9_-]$") then
          parts[#parts + 1] = ch
        elseif cp == 0x20 or cp == 0x09 or cp == 0x0a or cp == 0x0d then
          parts[#parts + 1] = "-"
        else
          parts[#parts + 1] = VERSO_MANGLE[ch] or "___"
        end
      else
        parts[#parts + 1] = VERSO_MANGLE[utf8.char(cp)] or "___"
      end
    end
  else
    for i = 1, #s do
      local b = s:byte(i)
      local ch = string.char(b)
      if ch:match("^[A-Za-z0-9_-]$") then
        parts[#parts + 1] = ch
      elseif b == 0x20 or b == 0x09 or b == 0x0a or b == 0x0d then
        parts[#parts + 1] = "-"
      else
        parts[#parts + 1] = VERSO_MANGLE[ch] or "___"
      end
    end
  end
  return table.concat(parts)
end

-- Deterministic 64-bit FNV-1a hash (Lua 5.4 wraps 64-bit integer arithmetic).
local function fnv1a_64_hex(s)
  local h = 0xcbf29ce484222325
  for i = 1, #s do
    h = (h ~ s:byte(i)) * 0x00000100000001b3
  end
  return string.format("%016x", h)
end

local function append_suffix_bounded(base, suffix, max_len)
  if #base + #suffix <= max_len then
    return base .. suffix
  end
  local budget = math.max(0, max_len - #suffix)
  local trimmed = base:sub(1, budget):gsub("[_-]+$", "")
  if trimmed == "" then
    return suffix:gsub("^[-_]+", "")
  end
  return trimmed .. suffix
end

-- Deterministically encode any string into a valid, length-bounded Verso slug
-- (`[A-Za-z0-9_-]` only, so `verso_slug(out) == out`). Injective up to
-- `MAX_SLUG_LEN`: `[A-Za-z0-9-]` pass through, `_` escapes to `__`, and all
-- other codepoints encode as fixed-width `_uXXXX` / `_UXXXXXX` (or `_xXX` on
-- invalid UTF-8). Overlong results truncate on a token boundary with a 64-bit
-- FNV-1a suffix so distinct long titles never collide or hit `NAME_MAX`.
local function encode_slug_id(s)
  local tokens = {}
  if utf8.len(s) then
    for _, cp in utf8.codes(s) do
      if cp <= 0x7f then
        local ch = string.char(cp)
        if ch:match("^[A-Za-z0-9-]$") then
          tokens[#tokens + 1] = ch
        elseif ch == "_" then
          tokens[#tokens + 1] = "__"
        else
          tokens[#tokens + 1] = string.format("_u%04x", cp)
        end
      elseif cp <= 0xffff then
        tokens[#tokens + 1] = string.format("_u%04x", cp)
      else
        tokens[#tokens + 1] = string.format("_U%06x", cp)
      end
    end
  else
    for i = 1, #s do
      local b = s:byte(i)
      local ch = string.char(b)
      if ch:match("^[A-Za-z0-9-]$") then
        tokens[#tokens + 1] = ch
      elseif ch == "_" then
        tokens[#tokens + 1] = "__"
      else
        tokens[#tokens + 1] = string.format("_x%02x", b)
      end
    end
  end
  local out = table.concat(tokens)
  if #out <= MAX_SLUG_LEN then
    return out
  end
  local hash = fnv1a_64_hex(s)
  local suffix = "-h" .. hash
  local budget = MAX_SLUG_LEN - #suffix
  local prefix_parts = {}
  local len = 0
  for _, tok in ipairs(tokens) do
    if len + #tok > budget then
      break
    end
    prefix_parts[#prefix_parts + 1] = tok
    len = len + #tok
  end
  local prefix = table.concat(prefix_parts):gsub("[_-]+$", "")
  if prefix == "" then
    return "h" .. hash
  end
  return prefix .. suffix
end

-- Strip LaTeX `\label{...}` macros from a Pandoc `Math` string and return
-- `(cleaned_text, labels)`. Pandoc's LaTeX reader leaves `\label` inside
-- `Math.text`, where Verso's KaTeX renderer rejects it and `#fragment` refs
-- cannot find an anchor.
local function extract_math_labels(text)
  local labels = {}
  local cleaned = text:gsub("(\n?)[ \t]*\\label%s*{([^{}]+)}([ \t]*\n?)", function(pre, label, post)
    labels[#labels + 1] = label
    -- Collapse the extra newline if `\label{...}` occupied its own line, avoiding a blank
    -- line inside Verso math spans (which would split a paragraph).
    if pre == "\n" and post:sub(-1) == "\n" then
      return "\n"
    end
    return pre .. post
  end)
  return cleaned, labels
end

local function indent_lines(text, prefix)
  local lines = {}
  for line in (text .. "\n"):gmatch("(.-)\n") do
    if line == "" then
      lines[#lines + 1] = ""
    else
      lines[#lines + 1] = prefix .. line
    end
  end
  return table.concat(lines, "\n")
end

M.helpers = {
  unescape_url = unescape_url,
  quote_lean_string = quote_lean_string,
  quote_ident = quote_ident,
  is_attributed = is_attributed,
  format_attrs = format_attrs,
  make_directive = make_directive,
  make_role = make_role,
  escape_verso_text = escape_verso_text,
  escape_line_start = escape_line_start,
  fence_backticks = fence_backticks,
  code_block = code_block,
  escape_url = escape_url,
  indent_lines = indent_lines,
}

--- Build a Pandoc Writer function.
-- `overrides` may supply:
--   - `init(ctx)`: initialize layer-specific fields on `ctx`
--   - `prescan_block(block, ctx)`: collect document-wide metadata before rendering
--   - `standalone_header(ctx)`: customize the `--standalone` Lean file header
--   - `Block`: table of `[tag] = function(block, ctx, super)`
--   - `Inline`: table of `[tag] = function(inline, ctx, super)`
--   - `resolve_link(fragment, shown, ctx, super)`: customize intra-document `#fragment` links
function M.make_writer(overrides)
  overrides = overrides or {}
  local block_overrides = overrides.Block or {}
  local inline_overrides = overrides.Inline or {}

  return function(doc, opts)
    local raw_input = PANDOC_STATE.input_files[1]
    local input_file = (raw_input and raw_input ~= "" and raw_input ~= "-") and raw_input or nil
    local title = doc.meta.title and pandoc.utils.stringify(doc.meta.title)
      or (input_file and pandoc.path.split_extension(pandoc.path.filename(input_file)))
      or "Document"

    local id_prefix = (opts and opts.identifier_prefix) or ""

    local ctx = {
      title = title,
      opts = opts,
      id_prefix = id_prefix, -- optional prefix from Pandoc's `--id-prefix`
      notes = {},                 -- footnote bodies accumulated during rendering, emitted at doc end
      header_stack = {},          -- active Pandoc heading levels, flattened into Verso `#` depth
      sibling_files_stack = {{}}, -- per-parent sets of lowercased child page `file` names
      anchor_kinds = {},          -- pre-scan index: raw id -> "section" (top-level Header) | "anchor"
      id_map = {},                -- pre-scan map: raw id -> Verso-safe emitted id (with id_prefix)
      claimed_slugs = {},         -- pre-scan set: Verso slug -> first raw id claiming it
      seen_anchors = {},          -- render-time dedup set: raw ids already claimed by `claim_anchor`
      degradations = {},          -- count-based summary of lossy degradations emitted at doc end
      top_level = true,           -- false inside nested blocks (Verso disallows nested `#` headers)
    }
    if overrides.init then
      overrides.init(ctx)
    end

    -- Apply `ctx.id_prefix` (`--id-prefix`) verbatim to a declared ID.
    local function prefix_id(id)
      if ctx.id_prefix == "" or id == "" then
        return id
      end
      return ctx.id_prefix .. id
    end
    ctx.prefix_id = prefix_id

    local function note_degradation(label)
      ctx.degradations[label] = (ctx.degradations[label] or 0) + 1
    end
    ctx.note_degradation = note_degradation

    -- =========================================================================
    -- Pass 1: Document Pre-Scan
    -- =========================================================================
    -- Classify every declared anchor in document order before rendering so
    -- forward and unprefixed `#fragment` links target the exact Verso domain
    -- and share the exact Verso-safe emitted ID. First occurrence wins,
    -- matching `claim_anchor` during rendering.

    local function register_declared_id(raw_id)
      if raw_id == "" or ctx.id_map[raw_id] ~= nil then
        return
      end
      local prefixed = prefix_id(raw_id)
      local emitted = (has_non_ascii(prefixed) or #prefixed > MAX_SLUG_LEN)
        and encode_slug_id(prefixed)
        or prefixed
      local slug = verso_slug(emitted)
      if ctx.claimed_slugs[slug] ~= nil then
        emitted = encode_slug_id(prefixed)
        slug = verso_slug(emitted)
        if ctx.claimed_slugs[slug] ~= nil then
          local base = emitted
          local n = 2
          repeat
            emitted = append_suffix_bounded(base, "-" .. tostring(n), MAX_SLUG_LEN)
            slug = verso_slug(emitted)
            n = n + 1
          until ctx.claimed_slugs[slug] == nil
        end
      end
      ctx.claimed_slugs[slug] = raw_id
      ctx.id_map[raw_id] = emitted
    end

    local function resolve_declared_id(raw_id)
      if raw_id == "" then
        return ""
      end
      if ctx.id_map[raw_id] == nil then
        register_declared_id(raw_id)
      end
      return ctx.id_map[raw_id]
    end

    local function record_anchor_kind(id, kind)
      if id and id ~= "" and ctx.anchor_kinds[id] == nil then
        ctx.anchor_kinds[id] = kind
        register_declared_id(id)
      end
    end

    local function visit_block(el, is_top)
      if overrides.prescan_block then
        overrides.prescan_block(el, ctx)
      end
      record_anchor_kind(el.identifier, (el.t == "Header" and is_top) and "section" or "anchor")
    end

    -- Top-down walker for all nested subtrees (where every `Header` is non-top-level
    -- and degrades to a `{span}` in `pandocAnchor` rather than a `sectionDomain` tag).
    local nested_walker = {
      traverse = "topdown",
      Header = function(el) visit_block(el, false) end,
      Div = function(el) visit_block(el, false) end,
      CodeBlock = function(el) visit_block(el, false) end,
      Figure = function(el) visit_block(el, false) end,
      Table = function(el) visit_block(el, false) end,
      Span = function(el) record_anchor_kind(el.identifier, "anchor") end,
      Link = function(el) record_anchor_kind(el.identifier, "anchor") end,
      Code = function(el) record_anchor_kind(el.identifier, "anchor") end,
      Image = function(el) record_anchor_kind(el.identifier, "anchor") end,
      Math = function(el)
        local _, labels = extract_math_labels(el.text)
        for _, label in ipairs(labels) do
          record_anchor_kind(label, "anchor")
        end
      end,
    }

    -- Only direct children of `doc.blocks` can emit top-level Verso `#` headings;
    -- wrap non-headers in `pandoc.Blocks({ el })` so `walk` visits `el` itself too.
    for _, el in ipairs(doc.blocks) do
      if el.t == "Header" then
        visit_block(el, true)
        pandoc.Inlines(el.content):walk(nested_walker)
      else
        pandoc.Blocks({ el }):walk(nested_walker)
      end
    end

    -- =========================================================================
    -- Pass 2: Rendering
    -- =========================================================================

    local render_blocks, render_block, render_inlines, render_inline

    -- Resolve an intra-document `#fragment` link:
    --   1. Declared anchors use their exact pre-scanned domain (`section` vs `pandocAnchor`)
    --      and Verso-safe emitted ID (with `id_prefix` and any slug encoding applied).
    --   2. Unresolved/external fragments stay unprefixed (encoding non-ASCII/overlong IDs
    --      deterministically) and fall back to the `sec-`/`sec:` heuristic.
    local function default_link_ref(fragment, shown)
      local kind = ctx.anchor_kinds[fragment]
      if kind == "section" then
        return make_role("ref " .. quote_lean_string(resolve_declared_id(fragment)), shown)
      end
      if kind == "anchor" then
        return make_role("ref " .. quote_lean_string(resolve_declared_id(fragment)) .. " (domain := pandocAnchor)", shown)
      end
      local target = (has_non_ascii(fragment) or #fragment > MAX_SLUG_LEN)
        and encode_slug_id(fragment)
        or fragment
      local prefix = fragment:match("^([a-z]+)[:-].+")
      if prefix == "sec" then
        return make_role("ref " .. quote_lean_string(target), shown)
      end
      return make_role("ref " .. quote_lean_string(target) .. " (domain := pandocAnchor)", shown)
    end

    -- Claim an element's ID during rendering; drop duplicates (with a warning) so
    -- Verso never sees two declarations with the same anchor ID in one document.
    local function claim_anchor(attr)
      if attr.identifier == "" then
        return attr
      end
      assert(not ctx.repeating_cell, "cannot duplicate an anchor in a merged table cell")
      if ctx.seen_anchors[attr.identifier] then
        pandoc.log.warn("duplicate anchor id '" .. attr.identifier .. "' dropped")
        return pandoc.Attr("", attr.classes, attr.attributes)
      end
      ctx.seen_anchors[attr.identifier] = true
      local emitted = resolve_declared_id(attr.identifier)
      if emitted == attr.identifier then
        return attr
      end
      return pandoc.Attr(emitted, attr.classes, attr.attributes)
    end
    ctx.claim_anchor = claim_anchor

    local function wrap_span(attr, content)
      if not is_attributed(attr) then
        return content
      end
      return make_role("span" .. format_attrs(attr), content)
    end

    local function wrap_div(attr, content)
      if not is_attributed(attr) then
        return content
      end
      return make_directive("div" .. format_attrs(attr), content)
    end

    local function wrap_delimited(delim, content)
      local lead, core, trail = content:match("^([ \t\r\n]*)(.-)([ \t\r\n]*)$")
      if core == "" then
        return content
      end
      return lead .. delim .. core .. delim .. trail
    end

    local base_inlines = {
      Str = function(el)
        return escape_verso_text(el.text)
      end,
      Space = function()
        return " "
      end,
      SoftBreak = function()
        return " "
      end,
      LineBreak = function()
        return " "
      end,
      Emph = function(el)
        return wrap_delimited("_", render_inlines(el.content))
      end,
      Strong = function(el)
        return wrap_delimited("*", render_inlines(el.content))
      end,
      Code = function(el)
        return wrap_span(claim_anchor(el.attr), fence_backticks(el.text))
      end,
      RawInline = function(el)
        return fence_backticks(el.text)
      end,
      Math = function(el)
        local prefix = el.mathtype == "DisplayMath" and "$$" or "$"
        local text, labels = extract_math_labels(el.text)
        local rendered = prefix .. fence_backticks(text)
        for _, label in ipairs(labels) do
          rendered = wrap_span(claim_anchor(pandoc.Attr(label)), rendered)
        end
        return rendered
      end,
      Quoted = function(el)
        local inner = render_inlines(el.content)
        if el.quotetype == "SingleQuote" then
          return "‘" .. inner .. "’"
        end
        return "“" .. inner .. "”"
      end,
      Cite = function(el)
        return render_inlines(el.content)
      end,
      Span = function(el)
        local attr = claim_anchor(el.attr)
        return wrap_span(attr, render_inlines(el.content))
      end,
      Superscript = function(el)
        note_degradation("Superscript")
        return render_inlines(el.content)
      end,
      Subscript = function(el)
        note_degradation("Subscript")
        return render_inlines(el.content)
      end,
      Strikeout = function(el)
        note_degradation("Strikeout")
        return render_inlines(el.content)
      end,
      Underline = function(el)
        note_degradation("Underline")
        return render_inlines(el.content)
      end,
      SmallCaps = function(el)
        note_degradation("SmallCaps")
        return render_inlines(el.content)
      end,
      Image = function(el)
        local alt = el.attributes.alt or pandoc.utils.stringify(el.caption)
        alt = (alt:gsub("[\r\n]+", " "):match("^%s*(.-)%s*$"))
        local rendered = "![" .. escape_verso_text(alt) .. "](" .. escape_url(el.src) .. ")"
        local attr = claim_anchor(el.attr):clone()
        -- Drop standard image presentation attributes when deciding whether to wrap in {span}.
        attr.attributes.alt = nil
        attr.attributes.width = nil
        attr.attributes.height = nil
        if el.title ~= "" then
          attr.attributes.title = el.title
        end
        return wrap_span(attr, rendered)
      end,
      Link = function(el)
        local attr = claim_anchor(el.attr):clone()
        local shown = render_inlines(el.content)
        local rendered
        local raw_frag = el.target:match("^#(.+)$")
        if raw_frag then
          local fragment = unescape_url(raw_frag)
          if ctx.anchor_kinds[fragment] == nil then
            pandoc.log.warn("unresolved intra-document reference '#" .. fragment .. "'")
          end
          if overrides.resolve_link then
            rendered = overrides.resolve_link(fragment, shown, ctx, default_link_ref)
          else
            rendered = default_link_ref(fragment, shown)
          end
        else
          local label = shown ~= "" and shown or escape_verso_text(el.target)
          rendered = "[" .. label .. "](" .. escape_url(el.target) .. ")"
        end
        if el.title ~= "" then
          attr.attributes.title = el.title
        end
        return wrap_span(attr, rendered)
      end,
      Note = function(el)
        local idx = #ctx.notes + 1
        ctx.notes[idx] = "" -- Reserve index before rendering nested notes.
        local prev_top = ctx.top_level
        ctx.top_level = false
        local parts = {}
        local function flatten_blocks(blocks)
          for _, b in ipairs(blocks) do
            if b.t == "Para" or b.t == "Plain" then
              local s = render_inlines(b.content)
              if s ~= "" then
                parts[#parts + 1] = s
              end
            elseif b.t == "Div" or b.t == "BlockQuote" or b.t == "Figure" then
              if (b.t == "Div" or b.t == "Figure") and is_attributed(b.attr) then
                note_degradation("footnote " .. b.t .. " attributes")
              end
              flatten_blocks(b.content)
            elseif b.t == "LineBlock" then
              for _, line in ipairs(b.content) do
                local s = render_inlines(line)
                if s ~= "" then
                  parts[#parts + 1] = s
                end
              end
            else
              note_degradation("footnote " .. b.t)
              local s = render_block(b)
              if s ~= "" then
                parts[#parts + 1] = (s:gsub("\n+", " "))
              end
            end
          end
        end
        flatten_blocks(el.content)
        ctx.top_level = prev_top
        ctx.notes[idx] = table.concat(parts, " ")
        return "[^" .. tostring(idx) .. "]"
      end,
    }

    render_inline = function(el)
      local base = base_inlines[el.t]
      local override = inline_overrides[el.t]
      if override then
        return override(el, ctx, base)
      end
      assert(base, "unsupported Pandoc Inline: " .. tostring(el.t))
      return base(el)
    end

    render_inlines = function(inlines)
      local out = {}
      for _, el in ipairs(inlines) do
        local piece = render_inline(el)
        if #out > 0 and out[#out]:sub(-1) == "`" and piece:sub(1, 1) == "`" then
          out[#out + 1] = " "
        end
        out[#out + 1] = piece
      end
      return table.concat(out)
    end

    local function render_block_parts(blocks, is_top)
      local prev_top = ctx.top_level
      if is_top ~= nil then
        ctx.top_level = is_top
      end
      local out = {}
      for _, b in ipairs(blocks) do
        local s = render_block(b)
        if overrides.after_block then
          overrides.after_block(b, s, ctx)
        end
        if s ~= "" then
          out[#out + 1] = s
        end
      end
      ctx.top_level = prev_top
      return out
    end

    local function render_list_item(blocks, marker, cont_indent)
      local rendered = render_block_parts(blocks, false)
      if #rendered == 0 then
        return marker
      end
      local first = rendered[1]
      local out
      if first:find("\n", 1, true) then
        out = marker .. "\n" .. indent_lines(first, cont_indent)
      else
        out = marker .. " " .. first
      end
      for i = 2, #rendered do
        out = out .. "\n\n" .. indent_lines(rendered[i], cont_indent)
      end
      return out
    end

    local function render_table_body(tbl)
      assert(
        #tbl.bodies == 1 and #tbl.head.rows <= 1 and #tbl.foot.rows == 0
          and #tbl.bodies[1].head == 0 and tbl.bodies[1].row_head_columns == 0,
        "unsupported table layout (multiple bodies, multi-row header, footer, or row headers)"
      )
      local rows = {}
      local width = #tbl.colspecs
      local merged = false
      local function append_rows(source)
        -- Earlier row spans may already occupy columns in later rows.
        local grid = {}
        for i = 1, #source do
          grid[i] = {}
        end
        for i, row in ipairs(source) do
          local col = 1
          for _, cell in ipairs(row.cells) do
            while grid[i][col] do
              col = col + 1
            end
            local height, span = cell.row_span, cell.col_span
            assert(height >= 1 and span >= 1 and i + height - 1 <= #source and col + span - 1 <= width,
              "table cell span out of bounds")

            -- Render once so repeated references share the same footnote.
            local repeating = height > 1 or span > 1
            merged = merged or repeating
            local outer = ctx.repeating_cell
            ctx.repeating_cell = outer or repeating
            local body = render_blocks(cell.contents, false)
            ctx.repeating_cell = outer
            local item = "  *"
            if body:find("\n", 1, true) then
              item = item .. "\n" .. indent_lines(body, "    ")
            elseif body ~= "" then
              item = item .. " " .. body
            end
            for r = i, i + height - 1 do
              for c = col, col + span - 1 do
                assert(not grid[r][c], "overlapping table cells")
                grid[r][c] = item
              end
            end
            col = col + span
          end
          rows[#rows + 1] = "*"
          for c = 1, width do
            rows[#rows + 1] = assert(grid[i][c], "missing table cell")
          end
        end
      end
      append_rows(tbl.head.rows)
      append_rows(tbl.bodies[1].body)
      assert(#rows > 0, "empty table")
      if merged then
        pandoc.log.warn("Verso does not support merged cells; duplicating cell contents")
      end
      local header = #tbl.head.rows == 1 and "table +header" or "table"
      return make_directive(header, table.concat(rows, "\n"))
    end

    local base_blocks = {
      Plain = function(el)
        return escape_line_start(render_inlines(el.content))
      end,
      Para = function(el)
        return escape_line_start(render_inlines(el.content))
      end,
      LineBlock = function(el)
        local paras = {}
        for _, line in ipairs(el.content) do
          local s = escape_line_start(render_inlines(line))
          if s ~= "" then
            paras[#paras + 1] = s
          end
        end
        return table.concat(paras, "\n\n")
      end,
      CodeBlock = function(el)
        return wrap_div(claim_anchor(el.attr), code_block(el.text))
      end,
      RawBlock = function(el)
        return code_block(el.text)
      end,
      BlockQuote = function(el)
        local body = render_blocks(el.content, false)
        if body == "" then
          return ""
        end
        local first, rest = body:match("^([^\n]*)\n?(.*)$")
        if rest == "" then
          return "> " .. first
        end
        return "> " .. first .. "\n" .. indent_lines(rest, "  ")
      end,
      BulletList = function(el)
        local items = {}
        for _, item in ipairs(el.content) do
          items[#items + 1] = render_list_item(item, "-", "  ")
        end
        return table.concat(items, "\n")
      end,
      OrderedList = function(el)
        local start = el.start or 1
        local items = {}
        for i, item in ipairs(el.content) do
          local marker = tostring(start + i - 1) .. "."
          items[#items + 1] = render_list_item(item, marker, string.rep(" ", #marker + 1))
        end
        return table.concat(items, "\n")
      end,
      DefinitionList = function(el)
        local entries = {}
        for _, item in ipairs(el.content) do
          local term = render_inlines(item[1])
          local defs = {}
          for _, def_blocks in ipairs(item[2]) do
            local rendered = render_blocks(def_blocks, false)
            if rendered ~= "" then
              defs[#defs + 1] = indent_lines(rendered, "  ")
            end
          end
          if #defs == 0 then
            defs[1] = "  {span}[]"
          end
          entries[#entries + 1] = ": " .. term .. "\n\n" .. table.concat(defs, "\n\n")
        end
        return table.concat(entries, "\n\n")
      end,
      Header = function(el)
        local attr = claim_anchor(el.attr)
        local text = render_inlines(el.content)
        if not ctx.top_level then
          note_degradation("nested Header")
          return wrap_span(attr, wrap_delimited("*", text))
        end
        while #ctx.header_stack > 0 and ctx.header_stack[#ctx.header_stack] >= el.level do
          table.remove(ctx.header_stack)
          table.remove(ctx.sibling_files_stack)
        end
        local expected_level = #ctx.header_stack == 0 and 1 or (ctx.header_stack[#ctx.header_stack] + 1)
        if el.level > expected_level then
          note_degradation("skipped Header level")
        end
        -- Verso multi-page HTML derives subdirectory names from `titleString.sluggify`
        -- when `file :=` is omitted. Emit a unique, length-bounded ASCII `file :=`
        -- whenever the default slug would mangle non-ASCII titles, exceed NAME_MAX,
        -- be empty, or collide with a sibling section.
        local siblings = ctx.sibling_files_stack[#ctx.sibling_files_stack]
        local title_plain = pandoc.utils.stringify(el.content)
        local default_slug = verso_slug(title_plain)
        local needs_file = has_non_ascii(title_plain)
          or default_slug == ""
          or #default_slug > MAX_SLUG_LEN
          or siblings[default_slug:lower()] ~= nil
        local explicit_file = nil
        if needs_file then
          local base
          if attr.identifier ~= "" then
            base = (is_valid_slug(attr.identifier) and #attr.identifier <= MAX_SLUG_LEN)
              and attr.identifier
              or encode_slug_id(attr.identifier)
          elseif title_plain ~= "" then
            base = encode_slug_id(title_plain)
          else
            base = "section"
          end
          local chosen = base
          local n = 2
          while siblings[chosen:lower()] ~= nil do
            chosen = append_suffix_bounded(base, "-" .. tostring(n), MAX_SLUG_LEN)
            n = n + 1
          end
          siblings[chosen:lower()] = true
          explicit_file = chosen
        else
          siblings[default_slug:lower()] = true
        end
        ctx.header_stack[#ctx.header_stack + 1] = el.level
        ctx.sibling_files_stack[#ctx.sibling_files_stack + 1] = {}
        local out = string.rep("#", #ctx.header_stack) .. " " .. text
        local meta_lines = {}
        if attr.identifier ~= "" then
          meta_lines[#meta_lines + 1] = "tag := " .. quote_lean_string(attr.identifier)
        end
        if explicit_file ~= nil then
          meta_lines[#meta_lines + 1] = "file := " .. quote_lean_string(explicit_file)
        end
        if el.classes:includes("unnumbered") then
          meta_lines[#meta_lines + 1] = "number := false"
        end
        if #meta_lines > 0 then
          out = out .. "\n%%%\n" .. table.concat(meta_lines, "\n") .. "\n%%%"
        end
        return out
      end,
      HorizontalRule = function()
        note_degradation("HorizontalRule")
        return ""
      end,
      Div = function(el)
        local attr = claim_anchor(el.attr)
        local body = render_blocks(el.content, false)
        return wrap_div(attr, body)
      end,
      Figure = function(el)
        local attr = claim_anchor(el.attr)
        local parts = {}
        local content_str = render_blocks(el.content, false)
        if content_str ~= "" then
          parts[#parts + 1] = content_str
        end
        if el.caption and el.caption.long and #el.caption.long > 0 then
          local cap_str = render_blocks(el.caption.long, false)
          if cap_str ~= "" then
            parts[#parts + 1] = cap_str
          end
        end
        return wrap_div(attr, table.concat(parts, "\n\n"))
      end,
      Table = function(el)
        local attr = claim_anchor(el.attr)
        local parts = {}
        if el.caption and el.caption.long and #el.caption.long > 0 then
          local cap_str = render_blocks(el.caption.long, false)
          if cap_str ~= "" then
            parts[#parts + 1] = cap_str
          end
        end
        parts[#parts + 1] = render_table_body(el)
        return wrap_div(attr, table.concat(parts, "\n\n"))
      end,
    }

    render_block = function(el)
      local base = base_blocks[el.t]
      local override = block_overrides[el.t]
      if override then
        return override(el, ctx, base)
      end
      assert(base, "unsupported Pandoc Block: " .. tostring(el.t))
      return base(el)
    end

    render_blocks = function(blocks, is_top)
      return table.concat(render_block_parts(blocks, is_top), "\n\n")
    end

    ctx.render_blocks = render_blocks
    ctx.render_block = render_block
    ctx.render_inlines = render_inlines
    ctx.render_inline = render_inline

    local body = render_blocks(doc.blocks, true)

    -- Emit at most one deterministic count-based summary warning for lossy degradations.
    local degraded_keys = {}
    for k in pairs(ctx.degradations) do
      degraded_keys[#degraded_keys + 1] = k
    end
    if #degraded_keys > 0 then
      table.sort(degraded_keys)
      local items = {}
      for _, k in ipairs(degraded_keys) do
        items[#items + 1] = k .. " (" .. tostring(ctx.degradations[k]) .. ")"
      end
      pandoc.log.warn("Verso lacks native equivalents; degraded: " .. table.concat(items, ", "))
    end

    if #ctx.notes > 0 then
      local defs = {}
      for i, note_body in ipairs(ctx.notes) do
        defs[#defs + 1] = "[^" .. tostring(i) .. "]: " .. note_body
      end
      if body ~= "" then
        body = body .. "\n\n" .. table.concat(defs, "\n\n")
      else
        body = table.concat(defs, "\n\n")
      end
    end

    if opts and opts.template then
      local header
      if overrides.standalone_header then
        header = overrides.standalone_header(ctx)
      else
        header = table.concat({
          "import PandocVerso.Markup",
          "",
          "open Verso.Genre Verso.Genre.Manual PandocVerso",
          "",
          "#doc (Manual) " .. quote_lean_string(ctx.title) .. " =>",
        }, "\n")
      end
      if body ~= "" then
        return header .. "\n\n" .. body .. "\n"
      end
      return header .. "\n"
    end

    return body ~= "" and (body .. "\n") or ""
  end
end

function Template()
  return "$body$"
end

Writer = M.make_writer()

return M
