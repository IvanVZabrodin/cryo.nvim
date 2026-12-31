-- The `:Cryo` window
local M = {}

local ui = require("cryo.ui")
local loader = require("cryo.loader")
local scale = ui.scale

---Set these under `cryo` in the options
M.defaults = {
	border = "rounded",
	width = 0.85, -- of the editor
	height = 0.8,
	animate = true,
	mouse = true,
	-- when to show progress at startup: "install", "always" or "never"
	startup_view = "install",
}

---@class Cryo.ViewKey : Cryo.UI.Key
---@field show string? shown instead of the key
---@field hidden boolean? only shown in the help

---@class Cryo.View
---@field id string
---@field label string
---@field detail number? share of the width used for details, 0 hides them
---@field main fun(app: Cryo.Manager, ctx: Cryo.UI.Context): Cryo.UI.Line[]
---@field info (fun(app: Cryo.Manager, item: any, ctx: Cryo.UI.Context): Cryo.UI.Line[])?
---@field status (fun(app: Cryo.Manager): Cryo.UI.Line)? shown beside the filter
---@field keys fun(app: Cryo.Manager): Cryo.ViewKey[] the first of these with "<CR>" is also a double click
---@field detail_keys (fun(app: Cryo.Manager): Cryo.UI.Key[])? those that work in the details
---@field enter (fun(app: Cryo.Manager, arg: any))?
---@field leave fun(app: Cryo.Manager)?
---@field cursor (fun(app: Cryo.Manager))? the cursor moved, or everything was redrawn
---@field cursorline boolean? default true
---@field place (fun(app: Cryo.Manager))? puts the cursor somewhere useful after entering or filtering

local VIEWS = { "modules", "tree", "profile", "events", "log", "updates", "health" }

---@class Cryo.Manager
---@field win Cryo.UI.Window
---@field view Cryo.View
---@field filter string
---@field config table
local App = {}
App.__index = App

---@type Cryo.Manager?
local current

---@param id string
---@return Cryo.View
local function get_view(id) return require("cryo.manager.views." .. id) end

function App:is_open() return self.win:is_open() end

function App:close() self.win:close() end

---Whether a name passes the filter
---@param name string
function App:matches(name) return name:lower():find(self.filter:lower(), 1, true) ~= nil end

---The item under the cursor
function App:item() return self.win.panes.main:current() end

---@param message string
---@param level integer?
function App:notify(message, level) vim.notify(message, level or vim.log.levels.INFO) end

---Opens a file at some place, in the window the UI was opened from
---@param location Cryo.Location?
function App:jump(location)
	if not location then
		return self:notify("could not find where this is defined", vim.log.levels.WARN)
	end
	self:close()
	if vim.wo.winfixbuf then
		-- this one has to keep its buffer
		local other = vim.iter(vim.api.nvim_tabpage_list_wins(0)):find(
			function(win)
				return not vim.wo[win].winfixbuf
					and vim.api.nvim_win_get_config(win).relative == ""
					and vim.bo[vim.api.nvim_win_get_buf(win)].buftype == ""
			end
		)
		if other then
			vim.api.nvim_set_current_win(other)
		else
			vim.cmd("split")
			vim.wo.winfixbuf = false
		end
	end
	vim.cmd.edit(vim.fn.fnameescape(location.file))
	local line = math.min(location.line, vim.api.nvim_buf_line_count(0))
	vim.api.nvim_win_set_cursor(0, { line, location.col })
	vim.cmd("normal! zz")
end

function App:_frame(ctx)
	local lines = ui.Tabs
		.new({
			tabs = vim.tbl_map(function(id) return { id = id, label = get_view(id).label } end, VIEWS),
			active = self.view.id,
			on_select = function(id) self:switch(id) end,
		})
		:render()
	lines[1] = ui.line.truncate(lines[1], ctx.width)

	local status = self.view.status and self.view.status(self) or {}
	table.insert(lines, ui.line.fit(status, ctx.width - 1, "right"))

	local detail = self.win.panes.detail
	local split = self._split > 0 and ctx.width - detail.width - 1 or nil
	local function rule(joint)
		if not split then
			return { { ("─"):rep(ctx.width), "CryoUIBorder" } }
		end
		return { { ("─"):rep(split) .. joint .. ("─"):rep(ctx.width - split - 1), "CryoUIBorder" } }
	end
	table.insert(lines, rule("┬"))
	for _ = 1, ctx.height - 5 do
		table.insert(lines, split and { { (" "):rep(split) }, { "│", "CryoUIBorder" } } or {})
	end
	table.insert(lines, rule("┴"))

	local footer = { { " " } }
	local keys = vim.list_extend({}, self.view.keys(self))
	vim.list_extend(keys, {
		{ "/", function() self:focus_filter() end, desc = "filter" },
		{ "?", function() self:help() end, desc = "help" },
		{ "q", function() self:close() end, desc = "close" },
	})
	for _, key in ipairs(keys) do
		if key.desc and not key.hidden then
			table.insert(footer, { key.show or key[1], "CryoUIKey", click = key[2] })
			table.insert(footer, { " " .. key.desc .. "  ", "CryoUIMuted", click = key[2] })
		end
	end
	table.insert(lines, ui.line.truncate(footer, ctx.width))
	return lines
end

function App:_info(ctx)
	local item = self:item()
	if not self.view.info or item == nil then
		return {}
	end
	return self.view.info(self, item, ctx)
end

---Redraws everything that changed
function App:refresh()
	if not self:is_open() then
		return
	end
	self.win.panes.main:draw()
	if self.view.cursor then
		self.view.cursor(self)
	end
	self.win.panes.frame:draw()
	self.win.panes.detail:draw()
end

function App:_place()
	if self.view.place then
		self.view.place(self)
		return
	end
	-- skip titles and other lines that aren't items
	local pane = self.win.panes.main
	local row = vim.api.nvim_win_get_cursor(pane.win)[1]
	local lines = pane.buffer.lines
	if lines[row] and lines[row].item ~= nil then
		return
	end
	for i, line in ipairs(lines) do
		if line.item ~= nil then
			vim.api.nvim_win_set_cursor(pane.win, { i, 0 })
			return
		end
	end
end

---@param share number
function App:_set_split(share)
	local from = self._split
	if from == share then
		return
	end
	if self._resizing then
		self._resizing.stop()
	end
	self._resizing = ui.animate.run({
		duration = 140,
		step = function(t)
			if self:is_open() then
				self._split = from + (share - from) * t
				self.win.layout:set("detail", "visible", self._split > 0.01)
				self.win.layout:set("detail", "size.x", scale.frac(self._split))
				self.win:resize()
			end
		end,
	})
end

---@param id string
---@param arg any passed on to the view
function App:switch(id, arg)
	if self.view and self.view.leave then
		self.view.leave(self)
	end
	local changed = self.view ~= get_view(id)
	self.view = get_view(id)
	if changed and self.filter ~= "" then
		self.filter = ""
		self.win.panes.filter:set_text("")
	end
	if self.view.enter then
		self.view.enter(self, arg)
	end
	self.win.panes.main:set_keys(self.view.keys(self))
	self.win.panes.detail:set_keys(self.view.detail_keys and self.view.detail_keys(self) or {})
	local main = self.win.panes.main
	vim.api.nvim_set_option_value("cursorline", self.view.cursorline ~= false, { scope = "local", win = main.win })
	if changed then
		vim.api.nvim_win_set_cursor(main.win, { 1, 0 })
	end
	self:refresh()
	self:_place()
	self.win.panes.main:focus()
	self:refresh()
	self:_set_split(self.view.detail or 0.4)
end

---@param step integer
function App:cycle(step)
	for i, id in ipairs(VIEWS) do
		if id == self.view.id then
			return self:switch(VIEWS[(i - 1 + step) % #VIEWS + 1])
		end
	end
end

function App:focus_filter() self.win.panes.filter:focus() end

function App:set_filter(text)
	if text == self.filter then
		return
	end
	self.filter = text
	self:refresh()
	self:_place()
	self.win.panes.detail:draw()
end

function App:help()
	local lines = {}
	local function section(title, keys)
		table.insert(lines, { { title, "CryoUIHeading" } })
		for _, key in ipairs(keys) do
			if key.desc then
				table.insert(lines, { { ("%-9s "):format(key.show or key[1]), "CryoUIKey" }, { key.desc } })
			end
		end
	end
	section(self.view.label, self.view.keys(self))
	table.insert(lines, {})
	section("Everywhere", {
		{ "1-" .. #VIEWS, desc = "go to a tab" },
		{ "] [", desc = "next and previous tab" },
		{ "<Tab>", desc = "move between the list and the details" },
		{ "/", desc = "filter by name" },
		{ "R", desc = "refresh" },
		{ "q <Esc>", desc = "close" },
	})
	ui.dialog.confirm({
		title = "Keys",
		text = lines,
		choices = { { "?", "close" } },
		parent = self.win,
		border = self.config.border,
	})
end

---Asks before doing something
---@param title string
---@param text string
---@param label string
---@param action fun()
function App:confirm(title, text, label, action)
	ui.dialog.confirm({
		title = title,
		text = text,
		choices = { { "y", label, action }, { "n", "cancel" } },
		parent = self.win,
		border = self.config.border,
	})
end

---Loads modules, asking first if that brings in others
---@param paths string[]
function App:load(paths)
	local loads = loader.preview(paths)
	if #loads == 0 then
		return self:notify("nothing to load")
	end
	local function run()
		loader.start(paths, { kind = "manual" })
		self:refresh()
	end
	if #loads == 1 then
		return run()
	end
	local names = vim.tbl_map(function(m) return m.name end, loads)
	self:confirm("Load", "This loads, in order:\n\n" .. table.concat(names, "\n"), "load " .. #loads, run)
end

local function config() return vim.tbl_deep_extend("force", M.defaults, loader.options.cryo or {}) end

---@param tab string? one of the view names
---@param arg any
function M.open(tab, arg)
	tab = tab or "modules"
	if not vim.list_contains(VIEWS, tab) then
		return vim.notify("unknown tab " .. tab, vim.log.levels.WARN)
	end
	if current and current:is_open() then
		return current:switch(tab, arg)
	end

	local self = setmetatable({ filter = "", config = config(), _split = 0.4 }, App)
	current = self
	ui.animate.enabled = self.config.animate

	local keys = {
		{ "q", function() self:close() end },
		{ "<Esc>", function() self:close() end },
		{ "]", function() self:cycle(1) end },
		{ "[", function() self:cycle(-1) end },
		{ "/", function() self:focus_filter() end },
		{ "?", function() self:help() end },
		{ "R", function() self:switch(self.view.id) end },
		{
			"<Tab>",
			function()
				local panes = self.win.panes
				local target = vim.api.nvim_get_current_win() == panes.main.win and self._split > 0 and panes.detail
					or panes.main
				target:focus()
			end,
		},
	}
	for i, id in ipairs(VIEWS) do
		table.insert(keys, { tostring(i), function() self:switch(id) end })
	end

	local group = vim.api.nvim_create_augroup("CryoManager", { clear = true })
	self.view = get_view(tab)
	self.win = ui.Window.new({
		size = { x = scale.frac(self.config.width), y = scale.frac(self.config.height) },
		mouse = self.config.mouse,
		animate = self.config.animate,
		focus = "main",
		keys = keys,
		layout = {
			frame = {},
			filter = { anchor = { x0 = 2, y0 = 2 }, size = { x = 28, y = 1 } },
			main = {
				anchor = { x0 = 1, x1 = scale.ref("detail.left"), y0 = 4, y1 = scale.frac(1) - 3 },
			},
			detail = {
				anchor = { x1 = scale.frac(1) - 1, y0 = scale.ref("main.y0"), y1 = scale.ref("main.y1") },
				size = { x = scale.frac(self._split) },
				margins = { left = 1 },
			},
		},
		panes = {
			frame = {
				border = self.config.border,
				title = " Cryo ",
				focusable = false,
				content = function(ctx) return self:_frame(ctx) end,
			},
			filter = {
				z = 1,
				input = {
					prompt = "/ ",
					on_change = function(text) self:set_filter(text) end,
					on_submit = function()
						vim.cmd.stopinsert()
						self.win.panes.main:focus()
					end,
				},
				keys = {
					{
						"<Esc>",
						function()
							vim.cmd.stopinsert()
							self.win.panes.filter:set_text("")
							self:set_filter("")
							self.win.panes.main:focus()
						end,
						mode = { "i", "n" },
					},
				},
			},
			main = {
				z = 1,
				cursorline = true,
				content = function(ctx) return self.view.main(self, ctx) end,
				on_cursor = function()
					if self.view.cursor then
						self.view.cursor(self)
					end
					self.win.panes.detail:draw()
				end,
				on_click = function(_, pane, double)
					pane.opts.on_cursor()
					for _, key in ipairs(double and self.view.keys(self) or {}) do
						if key[1] == "<CR>" then
							return key[2]()
						end
					end
				end,
			},
			detail = {
				z = 1,
				content = function(ctx) return self:_info(ctx) end,
			},
		},
		on_close = function()
			vim.api.nvim_del_augroup_by_id(group)
			if self._resizing then
				self._resizing.stop()
			end
			if self.view.leave then
				self.view.leave(self)
			end
		end,
	})
	self.win:open()

	vim.api.nvim_create_autocmd("User", {
		group = group,
		pattern = "CryoLoad",
		callback = vim.schedule_wrap(function() self:refresh() end),
	})
	self.view = nil
	self:switch(tab, arg)
end

---@return Cryo.Manager?
function M.current() return current and current:is_open() and current or nil end

return M
