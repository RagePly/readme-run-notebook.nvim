vim.api.nvim_create_user_command('ReadmeRunPython', function()
  require('readme_run_notebook').enable()
end, { desc = 'Enable the Python language server in the python fences of this markdown buffer' })
