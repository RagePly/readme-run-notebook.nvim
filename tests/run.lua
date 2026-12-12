-- Run from the plugin root, with ty on PATH:  nvim --clean -l tests/run.lua
vim.opt.runtimepath:prepend(vim.fn.getcwd())
vim.cmd('runtime plugin/readme_run_notebook.lua')
vim.cmd('filetype plugin on')
local mask = require('readme_run_notebook.mask').mask

local failures = 0
local function test(name, fn)
  local ok, err = xpcall(fn, debug.traceback)
  print((ok and 'ok    ' or 'FAIL  ') .. name .. (ok and '' or '\n' .. err))
  failures = failures + (ok and 0 or 1)
end
local function eq(expected, actual)
  if not vim.deep_equal(expected, actual) then
    error(('expected %s\ngot %s'):format(vim.inspect(expected), vim.inspect(actual)), 2)
  end
end

-- Open `text` as README.md in a fresh project, with the mode enabled.
local function open(text)
  local dir = vim.fn.tempname()
  vim.fn.mkdir(dir, 'p')
  vim.fn.writefile({}, dir .. '/ty.toml')
  vim.fn.writefile({ 'def helper() -> int: ...' }, dir .. '/local_mod.py')
  vim.fn.writefile(vim.split(text, '\n'), dir .. '/README.md')
  vim.cmd.edit(dir .. '/README.md')
  eq('markdown', vim.bo.filetype)
  eq(0, #vim.lsp.get_clients({ bufnr = 0 })) -- never automatic
  local ready = false
  vim.api.nvim_create_autocmd('DiagnosticChanged', { once = true, callback = function() ready = true end })
  vim.cmd.RRPython()
  assert(vim.wait(10000, function() return ready end), 'ty sent no diagnostics')
  return vim.lsp.get_clients({ bufnr = 0 })[1], dir
end
local function request(client, method, line, character, extra)
  local params = { textDocument = { uri = vim.uri_from_bufnr(0) } }
  if line then
    params.position = { line = line, character = character }
  end
  local res = assert(client:request_sync(method, vim.tbl_extend('force', params, extra or {}), 10000, 0))
  assert(not res.err, vim.inspect(res.err))
  return res.result
end
-- What the user sees, once it settles on `expected`.
local function expect_diagnostics(expected)
  local actual
  vim.wait(5000, function()
    actual = vim.tbl_map(function(d)
      return d.lnum .. ':' .. d.col .. ' ' .. d.code
    end, vim.diagnostic.get(0))
    return vim.deep_equal(expected, actual)
  end)
  eq(expected, actual)
end
local function complete(client, line, character, label)
  local result = request(client, 'textDocument/completion', line, character)
  for _, item in ipairs(result and (result.items or result) or {}) do
    if item.label:find(label, 1, true) == 1 then
      return item
    end
  end
end
local function buffer()
  return vim.api.nvim_buf_get_lines(0, 0, -1, false)
end

test('mask keeps code in place and blanks the rest', function()
  local text, blocks = mask('# T\n```python\nx = "æ"\n```\ntext\n```sh\nls\n```\n```PY a=b\ny\n```')
  eq('\n\nx = "æ"\n\n\n\n\n\n\ny\n', text)
  eq({ { first = 2, last = 3, prefix = '' }, { first = 9, last = 10, prefix = '' } }, blocks)
end)

test('mask handles lists, quotes, empty and unclosed fences', function()
  eq('if True:\n   a\n\n   b\n', (mask('1. ```python\n   a\n\n   b\n   ```')))
  local text, blocks = mask('> ```python\n> a\n>\n> b > c\n> ```')
  eq('if True:\n  a\n \n  b > c\n', text)
  eq('> ', blocks[1].prefix)
  eq('\n', (mask('```python\n```')))
  eq('\n   # only\n', (mask('1. ```python\n   # only\n   ```')))
  eq('\na = 1', (mask('```python\na = 1')))
end)

test('state is shared between blocks, and prose is ignored', function()
  local client = open('# T\n\n```python\nimport os\nx = 1\n```\n\nnot python at all\n\n```python\nx.nope\nos.getcwd()\n```')
  expect_diagnostics({ '10:0 missing-attribute' })
  local hover = vim.inspect(request(client, 'textDocument/hover', 10, 0))
  assert(hover:find('Literal[1]', 1, true), hover)
  local def = request(client, 'textDocument/definition', 10, 0)
  def = def[1] or def
  eq(4, (def.targetSelectionRange or def.range).start.line)
end)

test('nested blocks produce no false errors', function()
  open('1. a\n\n   ```python\n   def f():\n       return 1\n\n   y = f()\n   ```\n\n> ```python\n> y + 1\n> ```')
  expect_diagnostics({})
end)

test('edits are synchronised', function()
  local client = open('```python\nx = 1\n```\ntext\n```python\nx\n```')
  expect_diagnostics({})
  vim.api.nvim_buf_set_lines(0, 0, 0, false, { '# New title', '' })
  vim.api.nvim_buf_set_lines(0, 7, 8, false, { 'zzz' })
  expect_diagnostics({ '7:0 unresolved-reference' })
end)

test('completion works in code and is silent in prose', function()
  local client = open('text\n```python\nimport os\nos.getc\n```\ntext')
  assert(complete(client, 3, 7, 'getcwd'))
  eq(nil, request(client, 'textDocument/completion', 0, 4))
  eq(nil, request(client, 'textDocument/completion', 5, 0))
end)

test('local modules resolve', function()
  open('```python\nfrom local_mod import helper\nhelper()\n```')
  expect_diagnostics({})
end)

local function auto_import(text, line, character)
  local client = open(text)
  local item = assert(complete(client, line, character, 'dataclasses'))
  vim.lsp.util.apply_text_edits(item.additionalTextEdits, vim.api.nvim_get_current_buf(), client.offset_encoding)
  return buffer()
end

test('auto-import goes into the first block, not the title', function()
  local lines = auto_import('# Title\n\n```python\nx = 1\n```\n\n```python\ndataclasse\n```', 7, 10)
  eq({ '# Title', '', '```python', 'import dataclasses', 'x = 1' }, vim.list_slice(lines, 1, 5))
end)

test('auto-import after existing imports stays inside the fence', function()
  local lines = auto_import('# Title\n```python\nimport os\n```\n```python\ndataclasse\n```', 5, 10)
  eq('# Title', lines[1])
  eq('```python', lines[2])
  local first = table.concat(vim.list_slice(lines, 3, 4), '\n')
  assert(first == 'import os\nimport dataclasses' or first == 'import dataclasses\nimport os', first)
  eq('```', lines[5])
end)

test('auto-import keeps quote and list prefixes', function()
  eq({ '> ```python', '> import dataclasses', '> dataclasse', '> ```' },
    auto_import('> ```python\n> dataclasse\n> ```', 1, 12))
  eq({ '1. ```python', '   import dataclasses', '   dataclasse', '   ```' },
    auto_import('1. ```python\n   dataclasse\n   ```', 1, 13))
end)

test('auto-import in a nested block that already has imports', function()
  local lines = auto_import('# T\n\n1. ```python\n   import os\n   dataclasse\n   ```', 4, 13)
  eq({ '# T', '', '1. ```python' }, vim.list_slice(lines, 1, 3))
  eq('   import dataclasses', lines[4]:find('dataclasses') and lines[4] or lines[5])
end)

test('quick fixes edit the fence', function()
  local client = open('# Title\n```python\nx = 1\ndataclasses\n```')
  local diags = request(client, 'textDocument/diagnostic').items
  local actions = request(client, 'textDocument/codeAction', nil, nil,
    { range = diags[1].range, context = { diagnostics = diags } })
  for _, action in ipairs(actions) do
    if action.title:find('import dataclasses') then
      vim.lsp.util.apply_workspace_edit(action.edit, client.offset_encoding)
      eq({ '# Title', '```python', 'import dataclasses', 'x = 1' }, vim.list_slice(buffer(), 1, 4))
      return
    end
  end
  error('no import action: ' .. vim.inspect(actions))
end)

test('rename spans blocks and leaves prose alone', function()
  local client = open('x\n```python\nx = 1\n```\nx\n> ```python\n> x\n> ```')
  local edit = request(client, 'textDocument/rename', 2, 0, { newName = 'yy' })
  vim.lsp.util.apply_workspace_edit(edit, client.offset_encoding)
  eq({ 'x', '```python', 'yy = 1', '```', 'x', '> ```python', '> yy', '> ```' }, buffer())
end)

test('running the command twice and reloading keep one client', function()
  -- As in a config that also uses ty for python files.
  vim.lsp.config('ty', { cmd = { 'ty', 'server' }, filetypes = { 'python' }, root_markers = { 'ty.toml' } })
  vim.lsp.enable('ty')
  local client, dir = open('```python\nzzz\n```')
  vim.cmd.RRPython()
  vim.cmd.edit({ bang = true })
  vim.wait(500)
  local clients = vim.lsp.get_clients({ bufnr = 0 })
  eq({ client.id }, vim.tbl_map(function(c) return c.id end, clients))
  expect_diagnostics({ '1:0 unresolved-reference' })
  -- Python files get the ordinary client only.
  vim.cmd.edit(dir .. '/local_mod.py')
  assert(vim.wait(5000, function() return #vim.lsp.get_clients({ bufnr = 0 }) > 0 end))
  eq({ 'ty' }, vim.tbl_map(function(c) return c.name end, vim.lsp.get_clients({ bufnr = 0 })))
end)

test('other filetypes are refused', function()
  vim.cmd.enew()
  local message
  local notify = vim.notify
  vim.notify = function(m) message = m end
  vim.cmd.RRPython()
  vim.notify = notify
  eq('RRPython: not a markdown buffer', message)
end)

test('RRun passes the saved file to readme-run', function()
  local dir = vim.fn.tempname()
  vim.fn.mkdir(dir .. '/bin', 'p')
  -- A stand-in that records its arguments.
  vim.fn.writefile({ '#!/bin/sh', 'printf "%s\\n" "$@" > ' .. dir .. '/args' }, dir .. '/bin/readme-run')
  vim.fn.setfperm(dir .. '/bin/readme-run', 'rwxr-xr-x')
  local path = vim.env.PATH
  vim.env.PATH = dir .. '/bin:' .. path
  local file = dir .. "/it's 100% #1!.md"
  vim.cmd.edit(vim.fn.fnameescape(file))
  vim.cmd.write()
  vim.cmd.RRun()
  eq({ file }, vim.fn.readfile(dir .. '/args'))

  -- After :RRPython, and still after a reload, it runs the python blocks.
  vim.cmd.RRPython()
  vim.cmd.RRun()
  eq({ '--python', file }, vim.fn.readfile(dir .. '/args'))
  vim.cmd.edit({ bang = true })
  vim.cmd.RRun()
  eq({ '--python', file }, vim.fn.readfile(dir .. '/args'))

  -- Other buffers are unaffected.
  vim.cmd.edit(dir .. '/other.md')
  vim.cmd.write()
  vim.cmd.RRun()
  eq({ dir .. '/other.md' }, vim.fn.readfile(dir .. '/args'))
  vim.env.PATH = path
end)

test('RRun needs a file name', function()
  vim.cmd.enew()
  local message
  local notify = vim.notify
  vim.notify = function(m) message = m end
  vim.cmd.RRun()
  vim.notify = notify
  eq('RRun: the buffer has no file name; save it first', message)
end)

print(failures == 0 and 'all passed' or failures .. ' failed')
os.exit(failures == 0 and 0 or 1)
