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

    local ctx = {
      title = title,
      opts = opts,
      notes = {},
      header_stack = {},
      seen_anchors = {},
      top_level = true,
    }
    if overrides.init then
      overrides.init(ctx)
    end

    local render_blocks, render_block, render_inlines, render_inline

    local function default_link_ref(fragment, shown)
      local prefix = fragment:match("^([a-z]+)[:-].+")
      if prefix == "sec" then
        return make_role("ref " .. quote_lean_string(fragment), shown)
      end
      return make_role("ref " .. quote_lean_string(fragment) .. " (domain := pandocAnchor)", shown)
    end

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
      return attr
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
        return prefix .. fence_backticks(el.text)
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
        return render_inlines(el.content)
      end,
      Subscript = function(el)
        return render_inlines(el.content)
      end,
      Strikeout = function(el)
        return render_inlines(el.content)
      end,
      Underline = function(el)
        return render_inlines(el.content)
      end,
      SmallCaps = function(el)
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
              flatten_blocks(b.content)
            elseif b.t == "LineBlock" then
              for _, line in ipairs(b.content) do
                local s = render_inlines(line)
                if s ~= "" then
                  parts[#parts + 1] = s
                end
              end
            else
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
          return wrap_span(attr, wrap_delimited("*", text))
        end
        while #ctx.header_stack > 0 and ctx.header_stack[#ctx.header_stack] >= el.level do
          table.remove(ctx.header_stack)
        end
        ctx.header_stack[#ctx.header_stack + 1] = el.level
        local out = string.rep("#", #ctx.header_stack) .. " " .. text
        local meta_lines = {}
        if attr.identifier ~= "" then
          meta_lines[#meta_lines + 1] = "tag := " .. quote_lean_string(attr.identifier)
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
