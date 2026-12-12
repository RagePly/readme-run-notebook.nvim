--- Wraps a language server so that it sees the Python in a markdown buffer (see
--- mask.lua), while Neovim keeps talking about the markdown buffer itself.
local mask = require('readme_run_notebook.mask').mask

-- Only for Neovim 0.12; remove when dropping support for it. After :e, it has
-- cleared the diagnostics but still sends the old result id, so the server's
-- "unchanged" would leave the buffer without any. Fixed in 0.13.
local STALE_RESULT_ID = vim.fn.has('nvim-0.13') == 0

local M = {}

---@param blocks readme_run_notebook.Block[]
---@param line integer
---@param include_end? boolean also accept the closing fence, where code can be inserted
---@return readme_run_notebook.Block?
local function block_at(blocks, line, include_end)
  for _, block in ipairs(blocks) do
    if line >= block.first and (line < block.last or (include_end and line == block.last)) then
      return block
    end
  end
end

--- The server may insert an import anywhere that is blank to it, such as line 1,
--- which is the README's title. Move such insertions to the first python block.
---@param edits lsp.TextEdit[]?
---@param blocks readme_run_notebook.Block[]
local function fix_edits(edits, blocks)
  for _, edit in ipairs(edits or {}) do
    local from, to = edit.range.start, edit.range['end']
    if blocks[1] and from.line == to.line and from.character == to.character then
      local block = block_at(blocks, from.line, true)
      if not block then
        block = blocks[1]
        edit.range = {
          start = { line = block.first, character = 0 },
          ['end'] = { line = block.first, character = 0 },
        }
      end
      if edit.range.start.character == 0 and block.prefix ~= '' then
        edit.newText = edit.newText:gsub('[^\n]+', function(line)
          -- The server may have indented the line already; the prefix replaces that.
          if line:sub(1, #block.prefix):match('^%s*$') then
            line = line:sub(#block.prefix + 1)
          end
          return block.prefix .. line
        end)
      end
    end
  end
end

---@param result any
---@param uri string
---@param blocks readme_run_notebook.Block[]
local function fix_result(method, result, uri, blocks)
  if type(result) ~= 'table' then
    return
  end
  if method == 'textDocument/completion' then
    for _, item in ipairs(result.items or result) do
      fix_edits(item.additionalTextEdits, blocks)
    end
  elseif method == 'textDocument/codeAction' then
    for _, action in ipairs(result) do
      local edit = action.edit or {}
      fix_edits((edit.changes or {})[uri], blocks)
      for _, change in ipairs(edit.documentChanges or {}) do
        if change.textDocument and change.textDocument.uri == uri then
          fix_edits(change.edits, blocks)
        end
      end
    end
  end
end

---@param rpc vim.lsp.rpc.PublicClient
---@return vim.lsp.rpc.PublicClient
function M.wrap(rpc)
  local docs = {} ---@type table<string, readme_run_notebook.Block[]>

  local function request(method, params, callback, notify_reply_callback)
    local uri = vim.tbl_get(params or {}, 'textDocument', 'uri')
    local blocks = docs[uri or '']
    local position = params and params.position
    local in_prose = blocks and position and not block_at(blocks, position.line)

    if STALE_RESULT_ID and method == 'textDocument/diagnostic' then
      params = vim.tbl_extend('force', params, {})
      params.previousResultId = nil
    end

    return rpc.request(method, params, function(err, result, ...)
      if method == 'initialize' and result then
        -- Ask for whole documents instead of diffs: a diff can't be masked.
        local sync = result.capabilities.textDocumentSync
        if type(sync) == 'table' then
          sync.change = vim.lsp.protocol.TextDocumentSyncKind.Full
        else
          result.capabilities.textDocumentSync = vim.lsp.protocol.TextDocumentSyncKind.Full
        end
      elseif in_prose then
        -- To the server, prose is an empty line where any Python could go.
        err, result = nil, nil
      elseif blocks then
        fix_result(method, result, uri, blocks)
      end
      return callback(err, result, ...)
    end, notify_reply_callback)
  end

  local function notify(method, params)
    if method == 'textDocument/didOpen' then
      params = vim.deepcopy(params)
      local doc = params.textDocument
      doc.text, docs[doc.uri] = mask(doc.text)
    elseif method == 'textDocument/didChange' then
      params = vim.deepcopy(params)
      local change = params.contentChanges[#params.contentChanges]
      change.text, docs[params.textDocument.uri] = mask(change.text)
      params.contentChanges = { change }
    elseif method == 'textDocument/didClose' then
      docs[params.textDocument.uri] = nil
    end
    return rpc.notify(method, params)
  end

  return {
    request = request,
    notify = notify,
    is_closing = rpc.is_closing,
    terminate = rpc.terminate,
  }
end

return M
