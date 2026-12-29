local M = {}

---Links only, so the UI follows any colorscheme. All can be overridden.
M.groups = {
	CryoUINormal = "NormalFloat",
	CryoUIBorder = "FloatBorder",
	CryoUITitle = "FloatTitle",
	CryoUICursorLine = "Visual",
	CryoUIMuted = "Comment",
	CryoUIHeading = "Title",
	CryoUITab = "Comment",
	CryoUITabActive = "PmenuSel",
	CryoUIKey = "Special",
	CryoUIName = "Function",
	CryoUIValue = "String",
	CryoUIOk = "DiagnosticOk",
	CryoUIInfo = "DiagnosticInfo",
	CryoUIWarn = "DiagnosticWarn",
	CryoUIError = "DiagnosticError",
	CryoUIBar1 = "DiagnosticInfo",
	CryoUIBar2 = "DiagnosticWarn",
	CryoUIBar3 = "DiagnosticOk",
	CryoUITreeLine = "NonText",
	CryoUIMatch = "IncSearch",
}

local ready = false

function M.setup()
	if ready then
		return
	end
	ready = true
	local function define()
		for name, link in pairs(M.groups) do
			vim.api.nvim_set_hl(0, name, { link = link, default = true })
		end
	end
	define()
	vim.api.nvim_create_autocmd("ColorScheme", {
		group = vim.api.nvim_create_augroup("CryoUIGroups", { clear = true }),
		callback = define,
	})
end

return M
