# Redesigning module events

A plan, of which steps 1 to 3 are done: see `lua/cryo/triggers/`. What's below is how
it was planned. In the code, a kind has `parse`, `arm`, `disarm` and `simulate`;
`arm` also does what comes after loading, `is_free` says whether it can be armed
again, and the `id` is what's shown.

## What's wrong now

An event is written in several ways, and `spec.lua` turns each into a string:
`"InsertEnter"`, `"FileType c"`, `":Glance"`, `"after mfussenegger/nvim-dap"`.

1. **Typos turn into commands.** A bare string is an autocommand event if one
   exists, else a module, else a command. `"InsertEntr"` silently creates
   `:InsertEntr`, and the plugin never loads.
2. **The strings are taken apart again everywhere.** `loader.lua`, `command.lua`
   and the events tab all look for `":"` and `"after "`. A new kind of trigger
   means changing each of them.
3. **Mappings can't load anything.** Telescope is loaded at startup only because
   its keys call `:Telescope`.
4. **No conditions.** "BufReadPost, but only in git repositories" isn't possible,
   and an autocommand trigger is used up by the first event, whatever it was for.
5. **Commands know about each other through a global table** (`stubs`), and a
   module that fails to load has lost its commands, so it can't be retried by
   using them again.

## Triggers

An event becomes a table. Its kind decides everything about it.

```lua
---@class Cryo.Trigger
---@field kind string
---@field id string           -- the same for equal triggers, so they're shared
---@field [any] any           -- whatever the kind needs
```

Each kind is one entry in a registry, in `lua/cryo/triggers/<kind>.lua`:

```lua
---@class Cryo.TriggerKind
---@field parse fun(value, ctx): Cryo.Trigger[] | nil, string?  -- or why not
---@field arm fun(trigger, fire: fun(ctx))   -- starts waiting
---@field disarm fun(trigger)                -- before loading, and when it's no longer needed
---@field after fun(trigger, ctx)?           -- once loaded: replay the event, run the command, repeat the keys
---@field label fun(trigger): string         -- for :Cryo
---@field simulate fun(trigger, win)?        -- `F` in the events tab
```

| Kind | Waits with | After loading |
| --- | --- | --- |
| `event` | an autocommand | `replay.run` |
| `ft` | a `FileType` autocommand | `replay.run`, also for `BufReadPre` and `BufReadPost` |
| `cmd` | a command | runs the real command |
| `keys` | a mapping | deletes it, and types the keys again |
| `module` | `load_module` in `loader.lua` | nothing |

`loader.lua` then only has: collect triggers, arm them, and on `fire` disarm, load,
call `after`. If loading fails, triggers of kind `cmd` and `keys` are armed again.

## Writing them

Named fields replace guessing, and `events` only means autocommand events:

```lua
{
	"nvim-telescope/telescope.nvim",
	cmd = "Telescope",
	keys = { " ff", { "<C-p>", mode = "i" } },
	ft = { "c", "cpp" },
	events = {
		"InsertEnter",
		{ "BufReadPost", pattern = "*.md", when = function(ev) return vim.fs.root(ev.buf, ".git") end },
	},
	after = "nvim-dap",
}
```

- An unknown event name is an error, with a suggestion ("did you mean
  `InsertEnter`?"). `health.lua` already has the function for that.
- `when` returning false leaves the trigger armed for the next event.

### Mappings through `keybinds`

`keybinds` is a module of the [cryolite config](https://github.com/IvanVZabrodin/NvimDot),
and not a part of cryo. Keys are already written there, and shouldn't have to be repeated. A
mapping gets a `load` field:

```lua
telescope = { prefix = " f", load = "telescope", files = { map = "f", def = "..." } }
```

`keybinds` wraps `def` to load that module first. No placeholder mapping is needed,
and which-key shows everything from the start. `keys` in a spec remains for
mappings a plugin makes itself.

A `def` of `<CMD>Telescope ...` works without `load`, as soon as the module has
`cmd = "Telescope"`. That is the cheapest first step.

## Steps

Each one leaves everything working, with tests passing.

1. **Registry, same syntax.** (done) Move the existing kinds into `lua/cryo/triggers/`, make
   `m.events` a list of triggers, and have `:Cryo` use `label` and `simulate`. No
   change for users. Removes every `vim.startswith(event, ":")`.
2. **New fields** `cmd`, `ft`, `after`, `keys`. (done) The old forms in `events` still work,
   and the health tab says how to write them now.
3. **Rearming, `when`, and errors for unknown events.** (done) Bare strings that aren't
   events stop turning into commands.
4. **`load` in `keybinds`.**
5. **Move the config over**: telescope (`cmd`), neo-tree (`cmd`), the `Dap*` and
   `Overseer*` lists in `lsp/init.lua`. Compare in the profile tab.
6. **Remove the old forms.**

Tests: one spec for each kind (arms, fires once, disarms, rearms after an error),
and the existing "events are written in one way" for the old syntax until step 6.

## To decide

- **Sharing.** Two modules waiting for the same event are loaded by one
  autocommand now, in dependency order. With `when`, they have to be split into
  one for each condition. Order between those would follow registration.
- **`events` on a dependency** has no effect, as it's loaded with what needs it. That
  could become an error rather than a health warning.
- **How far to replay.** For `ft`, lazy.nvim also repeats `BufReadPre` and
  `BufReadPost`. It helps plugins that only listen to those, but runs more code.
  Proposed: only for `ft`, as in the table.
- **When step 6 happens**, or whether the old forms are kept.
