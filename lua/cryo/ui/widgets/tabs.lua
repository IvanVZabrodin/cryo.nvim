---A row of labels, one of which is active
---@class Cryo.UI.Tabs : Cryo.UI.Element
---@field tabs { id: string, label: string }[]
---@field active string
---@field on_select fun(id: string)?
local Tabs = {}
Tabs.__index = Tabs

---@param opts { tabs: { id: string, label: string }[], active: string, on_select: fun(id: string)? }
---@return Cryo.UI.Tabs
function Tabs.new(opts)
	return setmetatable({ tabs = opts.tabs, active = opts.active, on_select = opts.on_select }, Tabs)
end

function Tabs:render()
	local line = { { " " } }
	for i, tab in ipairs(self.tabs) do
		local active = tab.id == self.active
		local click = self.on_select and function() self.on_select(tab.id) end
		local hl = active and "CryoUITabActive" or "CryoUITab"
		table.insert(line, { (" %d "):format(i), active and hl or "CryoUIKey", click = click })
		table.insert(line, { tab.label .. " ", hl, click = click })
	end
	return { line }
end

return Tabs
