local M = {}

-- Not 'ty': vim.lsp.enable('ty') would detach a client of that name from
-- markdown buffers, and its python buffers must not go through our wrapper.
local CLIENT_NAME = 'readme-run-ty'

-- Used for whatever the user's own 'ty' config doesn't set.
local DEFAULTS = {
  cmd = { 'ty', 'server' },
  root_markers = { 'ty.toml', 'pyproject.toml', '.git' },
}

--- Attach ty to the python fences of a markdown buffer.
---@param bufnr? integer default: the current buffer
---@return integer? client_id
function M.enable(bufnr)
  bufnr = (bufnr and bufnr ~= 0) and bufnr or vim.api.nvim_get_current_buf()
  local function fail(message)
    vim.notify('RRPython: ' .. message, vim.log.levels.ERROR)
  end
  if vim.bo[bufnr].filetype ~= 'markdown' then
    return fail('not a markdown buffer')
  end
  local name = vim.api.nvim_buf_get_name(bufnr)
  if name == '' then
    return fail('the buffer has no file name; save it first')
  end
  -- Makes :RRun run the python blocks. Survives :e, like the mode itself.
  vim.b[bufnr].readme_run_python = true

  local config = vim.tbl_extend('force', DEFAULTS, vim.lsp.config.ty or {}) --[[@as vim.lsp.Config]]
  local cmd = config.cmd
  if type(cmd) == 'table' and vim.fn.executable(cmd[1]) == 0 then
    return fail(('%q is not executable'):format(cmd[1]))
  end

  config.name = CLIENT_NAME
  config.filetypes = nil
  config.root_dir = vim.fs.root(bufnr, config.root_markers) or vim.fs.dirname(name)
  config.get_language_id = function()
    return 'python'
  end
  config.cmd = function(dispatchers, resolved)
    local rpc
    if type(cmd) == 'function' then
      rpc = cmd(dispatchers, resolved)
    else
      rpc = vim.lsp.rpc.start(cmd, dispatchers, {
        cwd = resolved.cmd_cwd or resolved.root_dir,
        env = resolved.cmd_env,
        detached = resolved.detached,
      })
    end
    return require('readme_run_notebook.rpc').wrap(rpc)
  end

  -- Reloading the buffer (:e) detaches its clients, so attach again afterwards.
  vim.api.nvim_create_autocmd('FileType', {
    group = vim.api.nvim_create_augroup('readme_run_notebook_' .. bufnr, {}),
    buffer = bufnr,
    callback = function()
      vim.schedule(function()
        if vim.api.nvim_buf_is_loaded(bufnr) and vim.bo[bufnr].filetype == 'markdown' then
          M.enable(bufnr)
        end
      end)
    end,
  })

  -- Reuses the running client if there is one, so this is safe to repeat.
  return vim.lsp.start(config, { bufnr = bufnr })
end

--- Run the current buffer's file, as saved on disk, with `:!readme-run`, or with
--- `:!readme-run --python` if :RRPython was used in this buffer.
function M.run()
  local name = vim.api.nvim_buf_get_name(0)
  if name == '' then
    vim.notify('RRun: the buffer has no file name; save it first', vim.log.levels.ERROR)
    return
  end
  -- The second argument also escapes what :! itself expands, such as '%' and '!'.
  local flags = vim.b.readme_run_python and '--python ' or ''
  vim.cmd('!readme-run ' .. flags .. vim.fn.shellescape(name, true))
end

return M
