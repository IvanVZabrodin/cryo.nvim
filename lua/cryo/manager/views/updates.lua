local ui = require("cryo.ui")
local loader = require("cryo.loader")
local pack = require("cryo.manager.pack")
local info = require("cryo.manager.info")

---@class Cryo.View.Updates : Cryo.View
local M = { id = "updates", label = "Updates", detail = 0.5 }

---@type Cryo.Pack[]
local packs = {}
---@type uv.uv_timer_t?
local spinner
---@type table<string, boolean> names of the selected plugins
local marked = {}

local ORDER = { error = 1, behind = 2, checking = 3, unknown = 4, current = 5, pinned = 6 }

local function status(p) return pack.states[p.name] and pack.states[p.name].status or "unknown" end

local function stop_spinner()
	if spinner then
		spinner:close()
		spinner = nil
	end
end

---@param app Cryo.Manager
local function changed(app)
	if pack.checking() == 0 then
		stop_spinner()
	elseif not spinner and app:is_open() then
		spinner = assert(vim.uv.new_timer())
		spinner:start(
			80,
			80,
			vim.schedule_wrap(function()
				if spinner and app:is_open() and app.view == M then
					app.win.panes.main:draw()
				end
			end)
		)
	end
	if app:is_open() and app.view == M then
		app:refresh()
	end
end

function M.enter(app)
	local ok, res = pcall(pack.list)
	packs = ok and res or {}
	marked = {}
	if not ok then
		app:notify(tostring(res), vim.log.levels.ERROR)
	end
	if pack.checking() > 0 then
		changed(app)
	end
end

M.leave = stop_spinner

function M.main(app, ctx)
	local rows = vim.tbl_filter(function(p) return app:matches(p.name) end, packs)
	table.sort(rows, function(a, b)
		local x, y = ORDER[status(a)], ORDER[status(b)]
		if x ~= y then
			return x < y
		end
		return a.name:lower() < b.name:lower()
	end)
	return ui.Table
		.new({
			rows = rows,
			id = function(p) return p.name end,
			empty = "no plugins match",
			columns = {
				{ cell = function(p) return { marked[p.name] and "▌" or " ", "CryoUIKey" } end },
				{
					cell = function(p)
						local s = status(p)
						return s == "checking" and { ui.animate.spinner(), "CryoUIInfo" }
							or s == "behind" and { "↑", "CryoUIWarn" }
							or s == "error" and { "✗", "CryoUIError" }
							or s == "current" and { "●", "CryoUIOk" }
							or s == "pinned" and { "■", "CryoUIInfo" }
							or { "·", "CryoUIMuted" }
					end,
				},
				{ max = 28, cell = function(p) return p.name end },
				{ cell = function(p) return { (p.rev or "?"):sub(1, 7), "CryoUIMuted" } end },
				{
					grow = 1,
					cell = function(p)
						local state = pack.states[p.name] or {}
						local s = status(p)
						if s == "behind" then
							return { pack.describe(p), "CryoUIWarn" }
						elseif s == "error" then
							return { state.error, "CryoUIError" }
						elseif not p.used then
							return { "not used", "CryoUIInfo" }
						end
						return { s == "current" and "up to date" or s == "pinned" and "pinned" or "", "CryoUIMuted" }
					end,
				},
			},
		})
		:render(ctx)
end

function M.info(_, p, ctx)
	local w = ctx.width
	local lines = { info.heading(p.name), { { " " .. p.src, "CryoUIMuted" } }, {} }
	info.field(lines, "installed", (p.rev or "?"):sub(1, 12), w)
	info.field(lines, "follows", p.follows, w)
	local user = p.module and p.module.name or p.used and "vim.pack.add in your config" or "nothing"
	info.field(lines, "used by", user, w, not p.used and "CryoUIInfo" or nil)
	local state = pack.states[p.name]
	table.insert(lines, {})
	if not state then
		info.paragraph(lines, "Press c to check for updates. Nothing is changed until you update.", w, "CryoUIMuted")
	elseif state.status == "error" then
		info.paragraph(lines, state.error, w, "CryoUIError")
	elseif state.status == "current" then
		info.paragraph(lines, "Up to date.", w, "CryoUIOk")
	elseif state.status == "pinned" then
		local text = ("It %s, so this copy is neither checked nor updated."):format(pack.why_pinned(p))
		info.paragraph(lines, text, w, "CryoUIInfo")
	elseif state.commits then
		if state.back > 0 then
			info.paragraph(
				lines,
				p.fixed and ("It's set to %s, which lacks %d installed commits."):format(p.follows, state.back)
					or "The remote no longer contains the installed commit, or moved back to an older one.",
				w,
				"CryoUIWarn"
			)
			table.insert(lines, {})
		end
		if #state.commits == 0 then
			return lines
		end
		table.insert(lines, info.heading("New commits"))
		info.paragraph(lines, "<Tab> goes here, where d and o work on a single commit.", w, "CryoUIMuted")
		for _, commit in ipairs(state.commits) do
			-- the conventional way to mark a breaking change
			local breaking = commit.subject:find("^%w+%(?[^)]*%)?!:") or commit.subject:find("BREAKING")
			local line = ui.line.truncate({
				{ "  " .. commit.hash:sub(1, 7) .. " ", "CryoUIKey" },
				{ commit.date .. "  ", "CryoUIMuted" },
				{ commit.subject, breaking and "CryoUIError" or nil },
			}, w)
			line.item, line.id = commit, commit.hash
			table.insert(lines, line)
		end
	end
	return lines
end

function M.status()
	local counts = { behind = 0, checking = 0, error = 0 }
	for _, p in ipairs(packs) do
		counts[status(p)] = (counts[status(p)] or 0) + 1
	end
	if counts.checking > 0 then
		return { { ("checking, %d left"):format(counts.checking), "CryoUIInfo" } }
	elseif counts.unknown == #packs then
		return { { #packs .. " installed, not checked yet", "CryoUIMuted" } }
	end
	return {
		{ ("%d installed"):format(#packs), "CryoUIMuted" },
		{ ("  %d to update"):format(counts.behind), counts.behind > 0 and "CryoUIWarn" or "CryoUIOk" },
		{ next(marked) and ("  %d selected"):format(vim.tbl_count(marked)) or "", "CryoUIKey" },
	}
end

---@param app Cryo.Manager
---@param list Cryo.Pack[]
local function update(app, list)
	list = vim.tbl_filter(function(p) return status(p) == "behind" end, list)
	if #list == 0 then
		return app:notify("nothing to update, press c to check first")
	end
	local names = vim.tbl_map(function(p) return p.name end, list)
	app:confirm(
		"Update",
		table.concat(names, "\n") .. "\n\nRestart neovim afterwards to use the new versions.",
		"update " .. #list,
		function()
			local err = pack.update(list, function() changed(app) end)
			M.enter(app)
			app:refresh()
			if err then
				app:notify(err, vim.log.levels.ERROR)
			end
		end
	)
end

local MAX_DIFF = 5000

---Shows what changes, on top of the manager
---@param app Cryo.Manager
---@param p Cryo.Pack?
---@param commit Cryo.Commit?
local function show_diff(app, p, commit)
	if not p or status(p) ~= "behind" then
		return app:notify("there are no changes to show, press c to check first")
	end
	pack.diff(p, commit, function(text, err)
		if not text then
			return app:notify(err or "git failed", vim.log.levels.ERROR)
		elseif not app:is_open() then
			return
		end
		local lines = {}
		for line in vim.gsplit(text, "\n", { plain = true }) do
			if #lines == MAX_DIFF then
				table.insert(lines, { { " … the rest is too long to show", "CryoUIWarn" } })
				break
			end
			local first = line:sub(1, 1)
			local hl = (vim.startswith(line, "diff ") or vim.startswith(line, "commit ")) and "CryoUIHeading"
				or (vim.startswith(line, "+++") or vim.startswith(line, "---")) and "CryoUIMuted"
				or first == "+" and "CryoUIOk"
				or first == "-" and "CryoUIError"
				or first == "@" and "CryoUIInfo"
				or nil
			table.insert(lines, { { " " .. line:gsub("\t", "    "), hl } })
		end
		local win ---@type Cryo.UI.Window
		local function close() win:close() end
		win = ui.Window
			.new({
				size = { x = ui.scale.frac(0.8), y = ui.scale.frac(0.8) },
				layout = { main = {} },
				panes = {
					main = {
						border = app.config.border,
						title = (" %s %s "):format(p.name, commit and commit.hash:sub(1, 7) or "update"),
						content = lines,
					},
				},
				focus = "main",
				zindex = 60,
				keys = { { "q", close }, { "<Esc>", close } },
				parent = app.win,
				animate = app.config.animate,
				mouse = app.config.mouse,
			})
			:open()
	end)
end

---@param app Cryo.Manager
---@param p Cryo.Pack?
---@param commit Cryo.Commit?
local function browse(app, p, commit)
	if p then
		local _, err = vim.ui.open(pack.url(p, commit))
		if err then
			app:notify(err, vim.log.levels.ERROR)
		end
	end
end

---@param app Cryo.Manager
function M.detail_keys(app)
	local function commit() return app.win.panes.detail:current() end
	return {
		{ "d", function() show_diff(app, app:item(), commit()) end, desc = "diff" },
		{ "o", function() browse(app, app:item(), commit()) end, desc = "browser" },
	}
end

function M.keys(app)
	return {
		{
			"c",
			function()
				pack.check(packs, function() changed(app) end)
			end,
			desc = "check",
		},
		{
			"<Space>",
			function()
				local p = app:item()
				if p then
					marked[p.name] = not marked[p.name] or nil
					app:refresh()
					vim.cmd("normal! j")
				end
			end,
			desc = "select",
		},
		{
			"u",
			function()
				if next(marked) then
					return update(app, vim.tbl_filter(function(p) return marked[p.name] end, packs))
				end
				local p = app:item()
				if p and p.pin then
					app:notify(("%s %s, so it isn't updated"):format(p.name, pack.why_pinned(p)))
				elseif p then
					update(app, { p })
				end
			end,
			desc = "update",
		},
		{ "U", function() update(app, packs) end, desc = "update all" },
		{ "d", function() show_diff(app, app:item()) end, desc = "diff" },
		{ "o", function() browse(app, app:item()) end, desc = "browser" },
		{
			"b",
			function()
				local p = app:item()
				if not p then
					return
				elseif not (p.module and p.module.build) then
					return app:notify(p.name .. " has no `build`")
				end
				require("cryo.build").run({ p.name }, function(failed)
					if failed == 0 then
						app:notify("built " .. p.name)
					end
				end)
			end,
			desc = "build",
		},
		{
			"X",
			function()
				local p = app:item()
				if not p then
					return
				elseif p.used then
					return app:notify(
						("%s uses this, so it would be installed again. Remove it from your config first."):format(
							p.module and p.module.name or "Your config"
						),
						vim.log.levels.WARN
					)
				end
				local why = loader.incomplete()
				if why then
					return app:notify("nothing is deleted: " .. why, vim.log.levels.WARN)
				end
				app:confirm(
					"Remove " .. p.name,
					"This deletes " .. vim.fn.fnamemodify(p.path, ":~") .. ".",
					"delete",
					function()
						local err = pack.remove(p)
						if err then
							app:notify(err, vim.log.levels.ERROR)
						end
						M.enter(app)
						app:refresh()
					end
				)
			end,
			desc = "remove",
		},
	}
end

return M
