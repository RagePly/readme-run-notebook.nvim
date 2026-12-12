# readme-run-notebook.nvim

Python language server support inside the Python code fences of a markdown file.
The companion to [readme-run](https://github.com/RagePly/readme-run), whose
experimental `--python` option (branch `experimental-python`) runs those fences
as one script.

Hover, completion, diagnostics, go to definition, rename and quick fixes work in
`python`, `python3` and `py` fences. As when the file is run, all fences share
one scope: a name defined in one block is known in the blocks after it.

## Install

You need Neovim 0.12 or later and [ty](https://github.com/astral-sh/ty) on your
`PATH`. With [vim-plug](https://github.com/junegunn/vim-plug):

```vim
Plug 'RagePly/readme-run-notebook.nvim'
```

Or, in an `init.lua`:

```lua
vim.cmd("Plug 'RagePly/readme-run-notebook.nvim'")
```

## Use

Open a markdown file and run:

```vim
:RRPython
```

It applies to that buffer until you close it, and is never enabled
automatically. It doesn't run any code, but makes `:RRun` run the Python fences.

Your own `vim.lsp.config('ty', ...)` is respected, including `cmd`, `settings`
and `root_markers`. The client is called `readme-run-ty`, and runs separately
from the `ty` that serves your `.py` files.

### Run the file

```vim
:RRun
```

This is short for `:!readme-run <current file>`, so you need
[readme-run](https://github.com/RagePly/readme-run) on your `PATH`. It runs the
`sh` and `bash` fences of the file as saved on disk, for real and without asking
first. It takes no arguments yet.

If you have used `:RRPython` in the buffer, it runs `readme-run --python` instead,
so the Python fences and not the shell ones. For now that needs a `readme-run`
installed from its `experimental-python` branch.

## How it works

`ty` is attached to the markdown buffer itself, but is sent a copy in which every
line that isn't Python is blank. Code keeps its line and column numbers, so
Neovim's LSP features work without translating positions.

Two things are adjusted on the way back: requests made in prose get no answer,
and an automatic import that `ty` would put on line 1 goes into the first Python
block instead.

An unclosed bracket or string in one block also affects the blocks below it.

## Test

```sh
nvim --clean -l tests/run.lua
```

## License

[0BSD](LICENSE): do anything you like with this code, no attribution needed.
