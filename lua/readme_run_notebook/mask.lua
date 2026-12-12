--- Turns markdown into Python of the same shape: every code line keeps its line
--- number and columns, everything else becomes blank. Positions are therefore
--- valid in both texts and never need translating.
local M = {}

-- Keep in sync with PYTHON_LANGS in readme-run.
local LANGS = { python = true, python3 = true, py = true }

---@class readme_run_notebook.Block
---@field first integer 0-based line of the first code line
---@field last integer 0-based line after the last code line (the closing fence)
---@field prefix string what a new line needs in front of it ('  ' in a list, '> ' in a quote)

---@param node TSNode
---@param type string
---@param found? TSNode[]
---@return TSNode[]
local function descendants(node, type, found)
  found = found or {}
  for child in node:iter_children() do
    if child:type() == type then
      found[#found + 1] = child
    else
      descendants(child, type, found)
    end
  end
  return found
end

---@param text string
---@return string python
---@return readme_run_notebook.Block[] blocks
function M.mask(text)
  local lines = vim.split(text, '\n', { plain = true })
  local out = {}
  for i = 1, #lines do
    out[i] = ''
  end
  local blocks = {} ---@type readme_run_notebook.Block[]

  -- The parser misses a closing fence on an unterminated last line.
  text = text .. '\n'
  local root = vim.treesitter.get_string_parser(text, 'markdown'):parse()[1]:root()
  for _, fence in ipairs(descendants(root, 'fenced_code_block')) do
    local info, content ---@type TSNode?, TSNode?
    local delimiters = {} ---@type TSNode[]
    for child in fence:iter_children() do
      local type = child:type()
      if type == 'info_string' then
        info = child
      elseif type == 'code_fence_content' then
        content = child
      elseif type == 'fenced_code_block_delimiter' then
        delimiters[#delimiters + 1] = child
      end
    end

    local lang = info and vim.treesitter.get_node_text(info, text):match('^%s*(%S+)')
    if lang and LANGS[lang:lower()] then
      local open, col = delimiters[1]:start()
      local first, last = open + 1, nil
      if delimiters[2] then
        last = delimiters[2]:start()
      elseif content then
        local _, _, row, end_col = content:range()
        last = math.min(end_col > 0 and row + 1 or row, #lines)
      else
        last = first
      end

      for row = first, last - 1 do
        out[row + 1] = lines[row + 1]
      end
      -- Blank the '>' of enclosing quotes.
      for _, node in ipairs(descendants(fence, 'block_continuation')) do
        local row, _, _, end_col = node:range()
        if row >= first and row < last then
          local line = lines[row + 1]
          out[row + 1] = line:sub(1, end_col):gsub('>', ' ') .. line:sub(end_col + 1)
        end
      end

      -- Code in a list or quote is indented. Open a block on the fence's own line
      -- so that the indentation is valid without moving any column.
      if col > 0 then
        for row = first, last - 1 do
          local indent, char = out[row + 1]:match('^(%s*)([^%s#])')
          if char then
            out[open + 1] = indent ~= '' and 'if True:' or ''
            break
          end
        end
      end

      blocks[#blocks + 1] = {
        first = first,
        last = last,
        prefix = (lines[open + 1]:sub(1, col):gsub('[^>%s]', ' ')),
      }
    end
  end
  return table.concat(out, '\n'), blocks
end

return M
