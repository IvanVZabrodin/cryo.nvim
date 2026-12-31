# Working on cryo.nvim

To use a local copy, put it on the runtime path in place of the `vim.pack.add`:

```lua
vim.opt.rtp:prepend("~/code/cryo.nvim")
require("cryo").setup("options")
```

## Layout

```
lua/cryo/
  init.lua         setup(), load() and is_loaded()
  types.lua        types of the options and modules, for lua_ls
  spec.lua         what a single spec means: path, names, version
  parse.lua        merges all specs into one table of modules
  graph.lua        sorts modules by dependencies and priority
  loader.lua       installs and loads modules, and keeps track of them
  triggers/        what modules can wait for, with a file for each kind
  similar.lua      guesses what a misspelt word was meant to be
  replay.lua       repeats the event a module was loaded on
  dir.lua          loads plugins from a folder of the user's own
  build.lua        build steps of plugins
  bisect.lua       finds the module causing a problem
  startup.lua      progress window at startup
  history.lua      times of past startups
  log.lua          what happened, also in earlier sessions
  state.lua        reads and writes files kept between sessions
  command.lua      the :Cryo command
  health.lua       :checkhealth cryo
  manager/         the :Cryo window, with a file for each tab in views/
  ui/              the UI library, which knows nothing about the rest
doc/               help pages
docs/              plans
tests/
```

At startup, `setup` calls `loader.discover`, which has `parse` find all modules and
`graph` sort them, and then `loader.setup`, which installs what's missing and loads
what isn't lazy. `manager/`, `ui/` and most of the others are only required once
they're needed, to keep startup fast.

## Tests

```sh
tests/all.sh                  # all of them, in about 10 seconds
tests/all.sh ui_spec.lua      # only some
```

They don't use your config, plugins or network. `sandbox.lua` starts a second
Neovim with a config, plugins and git repositories of its own, and drives it with
real keys and clicks. Specs run at the same time, so each has its own sandbox.

GitHub runs them too, on the oldest supported Neovim, the stable one and nightly.

`ui_spec.lua` also runs the examples in `doc/cryo-ui.txt`, and checks that
everything the library exports is mentioned there.

## Style

Format with [StyLua](https://github.com/JohnnyMorganz/StyLua): `stylua .`

Help tags are made by `vim.pack` when it installs the plugin. To have them in a
local copy: `nvim --clean --headless -c 'helptags doc' -c q`.
