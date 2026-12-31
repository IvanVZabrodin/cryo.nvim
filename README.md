# cryo.nvim

A package manager for Neovim, on top of its own `vim.pack`.

- **Modules**: plugins and your own Lua modules are written in the same way. The
  same module can be mentioned in several places, and everything said about it is
  merged. They're sorted by their dependencies, and loaded at startup, or on
  events, commands, filetypes and mappings.
- **`:Cryo`**: a window with everything about them. Load times, dependencies as a
  tree, options and where they come from, errors, updates and a health check.
- **Finding problems**: `:Cryo bisect` finds the plugin that causes one, and an
  error in one plugin doesn't stop the others.
- **A UI library**: windows, layouts, tables, trees, dialogs and animations, for
  use by other plugins too.

## Requirements

- Neovim 0.12 or newer
- git

## Installing

In `init.lua`:

```lua
vim.pack.add({ "https://github.com/IvanVZabrodin/cryo.nvim" })
require("cryo").setup("options")
```

and in `lua/options.lua`:

```lua
return {
	-- what to load
	modules = {
		{ "windwp/nvim-autopairs", events = { "InsertEnter" } },
		telescope = {
			"nvim-telescope/telescope.nvim",
			dependencies = { "nvim-lua/plenary.nvim" },
			cmd = "Telescope",
		},
		"my.module", -- lua/my/module.lua
	},

	-- options, by the name of the module
	telescope = { defaults = { layout_strategy = "vertical" } },
}
```

`setup` also takes the table itself. The first start asks before it downloads the
plugins.

## Modules

A few of the fields a module can have:

| Field | About |
| --- | --- |
| `opts` | given to its `setup()` |
| `setup` | a function to call in place of that, or `false` |
| `dependencies` | what is loaded before it |
| `submodules` | what comes with it, but is loaded on its own terms |
| `events` `cmd` `ft` `keys` `after` | what to load it on: autocommands, commands, filetypes, mappings, other modules |
| `version` `tag` `commit` `branch` | which version to use |
| `dir` | your own copy of a plugin, used in place of the installed one |
| `pin` | leaves it as it is when updating |
| `build` | what to run after installing or updating it |
| `enabled` | `false` to not install or load it |

`:help cryo-module-fields` has all of them.

`"user/repo"` is a plugin from GitHub. For other hosts, use the whole address, like
`"https://codeberg.org/user/repo"`.

A Lua module can bring its own defaults and dependencies:

```lua
---@type Cryo.Module
local M = {}

M.default_opts = { greeting = "hello" }
M.dependencies = { "nvim-lua/plenary.nvim" }

function M.setup(opts)
	vim.notify(opts.greeting)
end

return M
```

## Commands

| Command | Action |
| --- | --- |
| `:Cryo [tab]` | open the window; `?` in it shows the keys |
| `:Cryo update [name]` | update everything, or some plugins |
| `:Cryo check [name]` | only look for updates |
| `:Cryo restore [name]` | go to the versions in the lockfile |
| `:Cryo clean` | delete plugins nothing uses |
| `:Cryo build [name]` | run build steps again |
| `:Cryo load {name}` | load modules now |
| `:Cryo bisect` | find the module causing a problem |

`:Cryo updates` shows what's new before anything changes.

## When something breaks

`:Cryo health` lists likely mistakes, and `:Cryo log` what went wrong, also in
earlier sessions. `CRYO_SAFE=1 nvim` starts without any modules.

## Documentation

| Help page | About |
| --- | --- |
| `:help cryo` | setup, modules, and how loading works |
| `:help cryo-manager` | the `:Cryo` window and commands |
| `:help cryo-ui` | the UI library |

[CONTRIBUTING.md](CONTRIBUTING.md) explains the code and its tests.

[NvimDot](https://github.com/IvanVZabrodin/NvimDot) is a whole config
made with it.
