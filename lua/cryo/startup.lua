-- Shows progress while plugins are installed and loaded at startup
local M = {}

local loader = require("cryo.loader")
local spec = require("cryo.spec")

local ICONS = {
	busy = { "◌", "CryoUIInfo" },
	ok = { "●", "CryoUIOk" },
	error = { "✗", "CryoUIError" },
	blocked = { "⊗", "CryoUIWarn" },
}

---@param packs vim.pack.Spec[]
---@return string[] names of the plugins that aren't on disk
local function missing(packs)
	local res = {}
	for _, pack in ipairs(packs) do
		local name = spec.repo_name(pack.src)
		if not vim.uv.fs_stat(spec.install_dir(name)) then
			table.insert(res, name)
		end
	end
	return res
end

---@param packs { src: string }[]
---@param config Cryo.Settings?
---@return { building: fun(names: string[]), installed: fun() }? view nil if there is nothing to show
function M.open(packs, config)
	config = config or {}
	local mode = config.startup_view or "install"
	if mode == "never" or #vim.api.nvim_list_uis() == 0 then
		return nil
	end
	local to_install = missing(packs)
	if #to_install == 0 and mode ~= "always" then
		return nil
	end

	-- only now, as most of the time there is nothing to show
	local ui = require("cryo.ui")
	local phase = #to_install > 0 and "install" or "load"
	local done, total = 0, #to_install
	local rows, errors = {}, 0
	local win ---@type Cryo.UI.Window
	local group = vim.api.nvim_create_augroup("CryoStartupView", { clear = true })

	local function row(name)
		for _, r in ipairs(rows) do
			if r.name == name then
				return r
			end
		end
		table.insert(rows, { name = name })
		return rows[#rows]
	end

	local function content(ctx)
		local title = phase == "install" and "Installing plugins"
			or phase == "build" and "Building plugins"
			or phase == "load" and "Loading modules"
			or errors > 0 and ("%d failed, see :Cryo log"):format(errors)
			or "Ready"
		local count = ("%d/%d "):format(done, total)
		local bar_width = ctx.width - 2
		local bar = ui.bar({ { done, "CryoUIBar3" } }, math.max(total, 1), bar_width)
		table.insert(bar, 1, { " " })
		local lines = {
			ui.line.fit({ { " " .. title, errors > 0 and "CryoUIError" or "CryoUIHeading" } }, ctx.width - #count),
			bar,
			{},
		}
		table.insert(lines[1], { count, "CryoUIMuted" })
		-- the latest ones, as that's where things happen
		for i = math.max(1, #rows - (ctx.height - #lines) + 1), #rows do
			local icon = ICONS[rows[i].state] or ICONS.busy
			table.insert(lines, { { " " }, { icon[1] .. " ", icon[2] }, { rows[i].name } })
		end
		return lines
	end

	local function update()
		win.panes.main:draw()
		-- nothing else draws the screen during startup
		vim.cmd.redraw()
	end

	win = ui.Window
		.new({
			size = { x = 50, y = 16 },
			layout = { main = {} },
			panes = {
				main = { border = config.border or "rounded", title = " Cryo ", focusable = false, content = content },
			},
			focus = false,
			animate = false,
			mouse = false,
			on_close = function() vim.api.nvim_del_augroup_by_id(group) end,
		})
		:open()
	vim.cmd.redraw()

	local function on(event, pattern, callback)
		vim.api.nvim_create_autocmd(event, {
			group = group,
			pattern = pattern,
			callback = function(ev)
				callback(ev.data or {})
				if win:is_open() then
					update()
				end
			end,
		})
	end
	on("PackChangedPre", nil, function(data) row(data.spec.name).state = "busy" end)
	on("PackChanged", nil, function(data)
		row(data.spec.name).state = "ok"
		done = done + 1
	end)
	on("User", "CryoLoadPre", function(data) row(data.name).state = "busy" end)
	on("User", "CryoLoad", function(data)
		row(data.name).state = data.error and "error" or data.blocked and "blocked" or "ok"
		done, errors = done + 1, errors + (data.error and 1 or 0)
	end)
	on("User", "CryoStarted", function()
		phase, done = "done", total
		vim.defer_fn(function() win:close() end, errors > 0 and 5000 or 800)
	end)

	return {
		building = function(names)
			phase, done, total, rows = "build", 0, #names, {}
			for _, name in ipairs(names) do
				row(name)
			end
			update()
		end,
		installed = function()
			phase, done, rows = "load", 0, {}
			local startup = {}
			for path, m in pairs(loader.modules) do
				if m.lazy == false then
					table.insert(startup, path)
				end
			end
			total = #loader.preview(startup)
			update()
		end,
	}
end

return M
