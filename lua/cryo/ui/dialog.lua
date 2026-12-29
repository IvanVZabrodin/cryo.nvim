local M = {}

local ln = require("cryo.ui.line")
local scale = require("cryo.ui.scale")
local Text = require("cryo.ui.element").Text
local Window = require("cryo.ui.window").Window

local function open(opts, width, height, pane, keys)
	pane.border = opts.border or "rounded"
	pane.title = opts.title and (" " .. opts.title .. " ") or nil
	return Window.new({
		size = { x = scale.abs(width + 2), y = scale.abs(height + 2) },
		layout = { main = {} },
		panes = { main = pane },
		focus = "main",
		zindex = 60,
		keys = keys,
		parent = opts.parent,
	}):open()
end

---@class Cryo.UI.Choice
---@field [1] string key
---@field [2] string label
---@field [3] fun()?

---Asks a question. Escape and `q` close it without choosing.
---@param opts { title: string?, text: string | Cryo.UI.Line[], choices: Cryo.UI.Choice[], parent: Cryo.UI.Window?, border: string? }
---@return Cryo.UI.Window
function M.confirm(opts)
	local win ---@type Cryo.UI.Window
	local limit = math.max(20, math.min(76, vim.o.columns - 6))
	local lines = type(opts.text) == "table" and vim.list_extend({}, opts.text --[[@as table]])
		or Text.new({
			opts.text --[[@as string]],
			wrap = true,
		}):render({ width = limit - 2, height = 0 })

	local buttons, keys = {}, {}
	for _, choice in ipairs(opts.choices) do
		local function choose()
			win:close()
			if choice[3] then
				choice[3]()
			end
		end
		table.insert(keys, { choice[1], choose, desc = choice[2] })
		table.insert(buttons, { " " .. choice[1] .. " ", "CryoUIKey", click = choose })
		table.insert(buttons, { choice[2] .. "  ", click = choose })
	end
	for _, key in ipairs({ "q", "<Esc>" }) do
		table.insert(keys, {
			key,
			function() win:close() end,
		})
	end
	vim.list_extend(lines, { {}, buttons })

	local width = 0
	for i, line in ipairs(lines) do
		if i < #lines then
			line = vim.list_extend({ { " " } }, line)
			lines[i] = line
		end
		width = math.max(width, ln.width(line) + 1)
	end
	width = math.min(math.max(width, ln.str_width(opts.title or "") + 4), limit)
	win = open(opts, width, math.min(#lines, vim.o.lines - 6), { content = Text.new({ lines = lines }) }, keys)
	return win
end

---Edits text in a small window. `on_submit` can return a message to reject it.
---With `oneline`, enter also submits while inserting.
---@param opts { title: string?, text: string, oneline: boolean?, lang: string?, hint: string?, on_submit: (fun(text: string): string?), parent: Cryo.UI.Window?, border: string? }
---@return Cryo.UI.Window
function M.edit(opts)
	local win ---@type Cryo.UI.Window
	local lines = vim.split(opts.text, "\n", { plain = true })
	local width = 50
	for _, line in ipairs(lines) do
		width = math.max(width, ln.str_width(line) + 4)
	end

	local function submit()
		local buf = win.panes.main.buffer.id
		local err = opts.on_submit(table.concat(vim.api.nvim_buf_get_lines(buf, 0, -1, false), "\n"))
		if err then
			vim.notify(err, vim.log.levels.WARN)
		else
			win:close()
		end
	end
	local function cancel() win:close() end

	win = open(opts, math.min(width, vim.o.columns - 6), math.min(math.max(#lines, 1), vim.o.lines - 8), {}, {
		{ "<CR>", submit, mode = opts.oneline and { "n", "i" } or "n", desc = "save" },
		{ "<C-s>", submit, mode = { "n", "i" }, desc = "save" },
		{ "q", cancel, desc = "cancel" },
		{ "<Esc>", cancel, desc = "cancel" },
	})
	local pane = win.panes.main
	vim.bo[pane.buffer.id].modifiable = true
	vim.bo[pane.buffer.id].undolevels = 1000
	vim.api.nvim_buf_set_lines(pane.buffer.id, 0, -1, false, lines)
	vim.api.nvim_win_set_config(pane.win, {
		footer = " " .. (opts.hint or "<CR> save   <Esc> cancel") .. " ",
		footer_pos = "right",
	})
	-- not through 'filetype', which would also start language servers
	if opts.lang then
		pcall(vim.treesitter.start, pane.buffer.id, opts.lang)
	end
	return win
end

return M
