vim.api.nvim_create_user_command('RRPython', function()
  require('readme_run_notebook').enable()
end, { desc = 'Enable the Python language server in the python fences of this markdown buffer' })

vim.api.nvim_create_user_command('RRun', function()
  require('readme_run_notebook').run()
end, { desc = 'Run :!readme-run on the current file (with --python after :RRPython)' })
