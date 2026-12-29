local M = {}

local scale = require("cryo.ui.scale")
local Layout = require("cryo.ui.layout").Layout
local Buffer = require("cryo.ui.buffer").Buffer
local element = require("cryo.ui.element")
local animate = require("cryo.ui.animate")

---@class Cryo.UI.Key
---@field [1] string lhs
---@field [2] fun()
---@field desc string?
---@field mode (string | string[])? default "n"

---@class Cryo.UI.PaneOpts
---@field border string? as for |nvim_open_win()|; drawn inside the pane's box
---@field title string | Cryo.UI.Line | nil needs a border
---@field focusable boolean? default true; other panes can still be clicked
---@field cursorline boolean? highlight the current line
---@field z integer? panes with a higher value are drawn on top
---@field keys Cryo.UI.Key[]?
---@field content any? drawn on open and on resize: an element, lines, or a function returning lines
---@field on_cursor fun(item: any, pane: Cryo.UI.Pane)? the cursor moved
---@field on_click fun(item: any, pane: Cryo.UI.Pane, double: boolean)? a click on text without its own `click`
---@field input { prompt: string?, text: string?, on_change: fun(text: string)?, on_submit: fun(text: string)? }? makes this a one line text field

---@class Cryo.UI.Pane
---@field name string
---@field opts Cryo.UI.PaneOpts
---@field buffer Cryo.UI.Buffer
---@field win integer?
---@field width integer usable width, without the border
---@field height integer
---@field _keys Cryo.UI.Key[] set through `set_keys`
local Pane = {}
Pane.__index = Pane

function Pane:is_valid() return self.win ~= nil and vim.api.nvim_win_is_valid(self.win) and self.buffer:is_valid() end

---Draws new content. The cursor stays on the line with the same `id`, if any.
---@param content any? defaults to the last content
function Pane:draw(content)
	if content ~= nil then
		self.opts.content = content
	end
	if self.opts.input or self.opts.content == nil or not self.buffer:is_valid() then
		return
	end

	local id
	if self:is_valid() then
		local line = self.buffer.lines[vim.api.nvim_win_get_cursor(self.win)[1]]
		id = line and line.id
	end
	self.buffer:set(element.render(self.opts.content, { width = self.width, height = self.height }))
	if id then
		self:select(id)
	end
end

---Moves the cursor to the line with this id
---@param id string
---@return boolean found
function Pane:select(id)
	local row = self.buffer:find(id)
	if row and self:is_valid() then
		local cursor = vim.api.nvim_win_get_cursor(self.win)
		if cursor[1] ~= row then
			vim.api.nvim_win_set_cursor(self.win, { row, cursor[2] })
		end
	end
	return row ~= nil
end

---The item under the cursor
---@return any
function Pane:current()
	if not self:is_valid() then
		return nil
	end
	local cursor = vim.api.nvim_win_get_cursor(self.win)
	local _, item = self.buffer:at(cursor[1], cursor[2])
	return item
end

function Pane:focus()
	if self:is_valid() then
		vim.api.nvim_set_current_win(self.win)
		if self.opts.input then
			vim.cmd("startinsert!")
		end
	end
end

local function map(buf, key)
	vim.keymap.set(key.mode or "n", key[1], key[2], { buffer = buf, nowait = true, silent = true, desc = key.desc })
end

---Replaces the keys set by the last call; those given in the options stay
---@param keys Cryo.UI.Key[]
function Pane:set_keys(keys)
	for _, key in ipairs(self._keys) do
		pcall(vim.keymap.del, key.mode or "n", key[1], { buffer = self.buffer.id })
	end
	self._keys = keys
	for _, key in ipairs(keys) do
		map(self.buffer.id, key)
	end
end

---The text in an input pane
---@return string
function Pane:text()
	local prompt = self.opts.input and self.opts.input.prompt or ""
	local line = vim.api.nvim_buf_get_lines(self.buffer.id, 0, 1, false)[1] or ""
	return vim.startswith(line, prompt) and line:sub(#prompt + 1) or line
end

---@param text string
function Pane:set_text(text)
	vim.api.nvim_buf_set_lines(self.buffer.id, 0, -1, false, { (self.opts.input.prompt or "") .. text })
	-- prompt buffers count as unsaved work, which would block quitting
	vim.bo[self.buffer.id].modified = false
end

---@class Cryo.UI.WindowOpts
---@field layout table<string, Cryo.UI.Box>
---@field panes table<string, Cryo.UI.PaneOpts> one for each box
---@field size { x: Cryo.UI.Length, y: Cryo.UI.Length }? default 80% of the editor
---@field position { x: Cryo.UI.Length, y: Cryo.UI.Length }? of the centre, default the editor's
---@field focus string | false | nil the pane to enter; false leaves the focus alone
---@field keys Cryo.UI.Key[]? available in every pane
---@field zindex integer? default 40, below completion menus and messages
---@field mouse boolean? default true
---@field animate boolean? default true
---@field parent Cryo.UI.Window? closed together with this
---@field on_close fun()?
---@field on_resize fun()? called after the panes were moved and before they're redrawn

---A group of floating windows that open, move and close as one
---@class Cryo.UI.Window
---@field opts Cryo.UI.WindowOpts
---@field layout Cryo.UI.Layout
---@field panes table<string, Cryo.UI.Pane>
---@field previous integer the window to return to
---@field _children Cryo.UI.Window[]
---@field _open boolean
local Window = {}
Window.__index = Window

---@param opts Cryo.UI.WindowOpts
---@return Cryo.UI.Window
function Window.new(opts)
	local self = setmetatable({ opts = opts, panes = {}, _children = {}, _open = false }, Window)
	self.layout = Layout.new(opts.layout)
	for name in pairs(opts.layout) do
		self.panes[name] = setmetatable({
			name = name,
			opts = vim.tbl_extend("force", {}, opts.panes[name] or {}),
			width = 1,
			height = 1,
			_keys = {},
		}, Pane)
	end
	for name in pairs(opts.panes) do
		assert(self.panes[name], "pane has no box in the layout: " .. name)
	end
	return self
end

function Window:is_open() return self._open end

---@param offset integer? moves everything down by this many rows
---@return table<string, vim.api.keyset.win_config> configs
function Window:_configs(offset)
	local size = self.opts.size or { x = scale.frac(0.8), y = scale.frac(0.8) }
	local centre = self.opts.position or { x = scale.frac(0.5), y = scale.frac(0.5) }
	local columns, rows = vim.o.columns, math.max(1, vim.o.lines - vim.o.cmdheight)

	local function extent(length, total)
		return math.max(1, math.min(total, math.floor(scale.from(length):resolve(total) + 1e-6)))
	end
	local function start(length, total, taken)
		return math.max(0, math.min(total - taken, math.floor(scale.from(length):resolve(total) - taken / 2 + 0.5)))
	end
	local width, height = extent(size.x, columns), extent(size.y, rows)
	local left, top = start(centre.x, columns, width), start(centre.y, rows, height)

	local configs = {}
	for name, rect in pairs(self.layout:compute(width, height)) do
		local pane = self.panes[name]
		local border = pane.opts.border and pane.opts.border ~= "none" and 2 or 0
		pane.width, pane.height = math.max(1, rect.width - border), math.max(1, rect.height - border)
		configs[name] = {
			relative = "editor",
			row = top + rect.y + (offset or 0),
			col = left + rect.x,
			width = pane.width,
			height = pane.height,
			hide = rect.width <= border or rect.height <= border,
			zindex = (self.opts.zindex or 40) + (pane.opts.z or 0),
			focusable = pane.opts.focusable ~= false,
			mouse = self.opts.mouse ~= false,
			border = pane.opts.border or "none",
			title = border > 0 and pane.opts.title or nil,
			title_pos = border > 0 and pane.opts.title and "center" or nil,
		}
	end
	return configs
end

local WIN_OPTIONS = {
	wrap = false,
	foldenable = false,
	list = false,
	spell = false,
	sidescrolloff = 0,
	scrolloff = 0,
	-- typing here shouldn't wake up plugins that wait for the first insert
	eventignorewin = "InsertEnter,InsertLeavePre,InsertLeave",
	winhighlight = "NormalFloat:CryoUINormal,FloatBorder:CryoUIBorder,FloatTitle:CryoUITitle,CursorLine:CryoUICursorLine",
}

function Window:_open_pane(pane, config)
	pane.buffer = Buffer.new()
	local buf = pane.buffer.id
	local input = pane.opts.input
	if input then
		-- prompt buffers keep the prompt from being deleted, and completion
		-- plugins leave them alone
		vim.bo[buf].buftype = "prompt"
		vim.bo[buf].modifiable = true
		vim.fn.prompt_setprompt(buf, input.prompt or "")
		pane:set_text(input.text or "")
		vim.api.nvim_create_autocmd({ "TextChanged", "TextChangedI" }, {
			group = self._group,
			buffer = buf,
			callback = function()
				vim.bo[buf].modified = false
				if input.on_change then
					input.on_change(pane:text())
				end
			end,
		})
		map(buf, {
			"<CR>",
			function()
				if input.on_submit then
					input.on_submit(pane:text())
				end
			end,
			mode = { "n", "i" },
		})
	end

	config.style = "minimal"
	config.noautocmd = true
	config.border = config.border or "none" -- not 'winborder', as layouts don't expect one
	pane.win = vim.api.nvim_open_win(buf, false, config)
	config.noautocmd, config.style = nil, nil
	for name, value in pairs(WIN_OPTIONS) do
		vim.api.nvim_set_option_value(name, value, { scope = "local", win = pane.win })
	end
	vim.api.nvim_set_option_value("cursorline", pane.opts.cursorline == true, { scope = "local", win = pane.win })

	for _, key in ipairs(self.opts.keys or {}) do
		map(buf, key)
	end
	for _, key in ipairs(pane.opts.keys or {}) do
		map(buf, key)
	end
	if self.opts.mouse ~= false then
		for lhs, double in pairs({ ["<LeftMouse>"] = false, ["<2-LeftMouse>"] = true }) do
			map(buf, {
				lhs,
				function() self:_click(lhs, double) end,
				mode = { "n", "i" },
			})
		end
		-- dragging would select text from wherever the cursor was before
		map(buf, { "<LeftDrag>", "<Nop>", mode = { "n", "i" } })
	end

	vim.api.nvim_create_autocmd("WinClosed", {
		group = self._group,
		pattern = tostring(pane.win),
		callback = vim.schedule_wrap(function() self:close() end),
	})
	if pane.opts.on_cursor then
		vim.api.nvim_create_autocmd("CursorMoved", {
			group = self._group,
			buffer = buf,
			callback = function() pane.opts.on_cursor(pane:current(), pane) end,
		})
	end
end

function Window:_click(lhs, double)
	local pos = vim.fn.getmousepos()
	for _, pane in pairs(self.panes) do
		if pane.win == pos.winid then
			if pos.line == 0 then
				return -- on the border
			end
			local span, item = pane.buffer:at(pos.line, pos.column - 1)
			-- below the last line, the mouse position is given as the last line
			if
				pos.winrow - (pane.opts.border and 1 or 0)
				> vim.fn.line("$", pane.win) - vim.fn.line("w0", pane.win) + 1
			then
				span, item = nil, nil
			end
			if pane.opts.focusable ~= false then
				if vim.api.nvim_get_current_win() ~= pane.win then
					vim.cmd.stopinsert()
					pane:focus()
				end
				vim.api.nvim_win_set_cursor(pane.win, { pos.line, math.max(0, pos.column - 1) })
			end
			if span and span.click then
				if not double then
					span.click()
				end
			elseif pane.opts.on_click then
				pane.opts.on_click(item, pane, double)
			end
			return
		end
	end
	-- not ours: do what the click would normally do
	vim.api.nvim_feedkeys(vim.keycode(lhs), "n", false)
end

---@return Cryo.UI.Window self
function Window:open()
	if self._open then
		return self
	end
	require("cryo.ui.highlight").setup()

	-- before anything is created, as this fails if the layout is invalid
	local animated = self.opts.animate ~= false and animate.enabled and #vim.api.nvim_list_uis() > 0
	local configs = self:_configs(animated and 1 or 0)

	self._open = true
	self.previous = vim.api.nvim_get_current_win()
	self._group = vim.api.nvim_create_augroup("CryoUIWindow" .. tostring(self):match("0x%x+"), { clear = true })
	if self.opts.parent then
		table.insert(self.opts.parent._children, self)
	end

	for name, pane in pairs(self.panes) do
		self:_open_pane(pane, configs[name])
		pane:draw()
	end
	vim.api.nvim_create_autocmd("VimResized", {
		group = self._group,
		callback = function() self:resize() end,
	})

	if self.opts.focus then
		self.panes[self.opts.focus]:focus()
	end
	if animated then
		self:_fade_in()
	end
	return self
end

function Window:_fade_in()
	self._animation = animate.run({
		duration = 120,
		step = function(t)
			if not self._open then
				return
			end
			for name, config in pairs(self:_configs(t < 1 and 1 or 0)) do
				local win = self.panes[name].win
				if win and vim.api.nvim_win_is_valid(win) then
					vim.api.nvim_win_set_config(win, config)
					vim.api.nvim_set_option_value("winblend", math.floor(60 * (1 - t)), { scope = "local", win = win })
				end
			end
		end,
	})
end

---Recomputes the layout, after changing it or when the editor was resized
function Window:resize()
	if not self._open then
		return
	end
	local configs = self:_configs()
	for name, pane in pairs(self.panes) do
		if pane:is_valid() then
			vim.api.nvim_win_set_config(pane.win, configs[name])
		end
	end
	if self.opts.on_resize then
		self.opts.on_resize()
	end
	for _, pane in pairs(self.panes) do
		pane:draw()
	end
end

---Safe to call more than once
function Window:close()
	if not self._open then
		return
	end
	self._open = false
	if self._animation then
		self._animation.stop()
	end
	for _, child in ipairs(self._children) do
		child:close()
	end
	vim.api.nvim_del_augroup_by_id(self._group)

	local current = vim.api.nvim_get_current_win()
	local had_focus = false
	for _, pane in pairs(self.panes) do
		had_focus = had_focus or pane.win == current
	end
	if had_focus then
		vim.cmd.stopinsert()
		if vim.api.nvim_win_is_valid(self.previous) then
			vim.api.nvim_set_current_win(self.previous)
		end
	end
	for _, pane in pairs(self.panes) do
		if pane.win and vim.api.nvim_win_is_valid(pane.win) then
			vim.api.nvim_win_close(pane.win, true)
		end
		pane.buffer:delete()
	end
	if self.opts.on_close then
		self.opts.on_close()
	end
end

M.Window = Window

return M
