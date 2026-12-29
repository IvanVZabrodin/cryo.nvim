-- Positions boxes relative to the available space and to each other.
--
-- On each axis a box takes any two of its start (`anchor.x0`), its end
-- (`anchor.x1`) and its size (`size.x`). With only a size it is centred, and
-- with nothing it fills the space.
--
-- Edges that can be referred to with `scale.ref("<box>.<edge>")`:
--   x0, y0, x1, y1             the box itself
--   left, top, right, bottom   the same, moved outwards by the box's margins
--   width, height
local M = {}

local scale = require("cryo.ui.scale")

---@alias Cryo.UI.Length Cryo.UI.Scale | number

---@class Cryo.UI.Box
---@field anchor { x0: Cryo.UI.Length?, y0: Cryo.UI.Length?, x1: Cryo.UI.Length?, y1: Cryo.UI.Length? }?
---@field size { x: Cryo.UI.Length?, y: Cryo.UI.Length? }?
---@field margins { left: Cryo.UI.Length?, right: Cryo.UI.Length?, top: Cryo.UI.Length?, bottom: Cryo.UI.Length? }?
---@field visible boolean? a hidden box has no size or margins, so its neighbours take the space

---@class Cryo.UI.Layout
---@field boxes table<string, Cryo.UI.Box>
---@field _edges table<string, { axis: "x" | "y", value: Cryo.UI.Scale }>
local Layout = {}
Layout.__index = Layout

local AXES = {
	x = { "left", "right", "width" },
	y = { "top", "bottom", "height" },
}

---@param boxes table<string, Cryo.UI.Box>
---@return Cryo.UI.Layout
function Layout.new(boxes)
	local self = setmetatable({ boxes = {} }, Layout)
	for name, box in pairs(boxes) do
		self.boxes[name] = {
			anchor = vim.tbl_extend("force", {}, box.anchor or {}),
			size = vim.tbl_extend("force", {}, box.size or {}),
			margins = vim.tbl_extend("force", {}, box.margins or {}),
			visible = box.visible ~= false,
		}
	end
	self:_build()
	return self
end

function Layout:_build()
	self._edges = {}
	for name, box in pairs(self.boxes) do
		for axis, names in pairs(AXES) do
			local first, last = box.anchor[axis .. "0"], box.anchor[axis .. "1"]
			local size = box.size[axis]
			if first and last and size then
				error(("box %s: give at most two of anchor.%s0, anchor.%s1 and size.%s"):format(name, axis, axis, axis))
			end
			first, last, size = first and scale.from(first), last and scale.from(last), size and scale.from(size)

			if not first then
				if not size then
					first = scale.abs(0)
				elseif last then
					first = last - (box.visible and size or 0)
				else
					first = scale.frac(0.5) - size * 0.5
				end
			end

			local start = scale.ref(name .. "." .. axis .. "0")
			if not box.visible then
				last = start
			elseif not last then
				last = size and start + size or scale.frac(1)
			end

			local stop = scale.ref(name .. "." .. axis .. "1")
			local before = box.visible and box.margins[names[1]] or 0
			local after = box.visible and box.margins[names[2]] or 0
			for edge, value in pairs({
				[axis .. "0"] = first,
				[axis .. "1"] = last,
				[names[1]] = start - before,
				[names[2]] = stop + after,
				[names[3]] = stop - start,
			}) do
				self._edges[name .. "." .. edge] = { axis = axis, value = value }
			end
		end
	end
end

---Changes one property, such as `set("main", "size.x", scale.frac(0.5))`
---@param name string
---@param prop string `visible`, or a dotted path like `anchor.x0`
---@param value any nil unsets it
function Layout:set(name, prop, value)
	local box = assert(self.boxes[name], "no such box: " .. name)
	if prop == "visible" then
		box.visible = value ~= false
	else
		local group, key = prop:match("^(%a+)%.(%w+)$")
		assert(group == "anchor" or group == "size" or group == "margins", "no such property: " .. prop)
		box[group][key] = value
	end
	self:_build()
end

---@param width integer
---@param height integer
---@return table<string, Cryo.UI.Rect>
function Layout:compute(width, height)
	local known, visiting = {}, {}

	local function lookup(edge)
		if known[edge] then
			return known[edge]
		end
		local e = self._edges[edge]
		if not e then
			error("layout refers to an unknown edge: " .. edge, 0)
		elseif visiting[edge] then
			error("layout edges depend on each other: " .. edge, 0)
		end
		visiting[edge] = true
		known[edge] = e.value:resolve(e.axis == "x" and width or height, lookup)
		return known[edge]
	end

	-- the small offset absorbs floating point error, as in 0.3 * 10
	local function cell(edge) return math.floor(lookup(edge) + 1e-6) end

	local res = {}
	for name in pairs(self.boxes) do
		local x, y = cell(name .. ".x0"), cell(name .. ".y0")
		res[name] = {
			x = x,
			y = y,
			width = math.max(0, cell(name .. ".x1") - x),
			height = math.max(0, cell(name .. ".y1") - y),
		}
	end
	return res
end

M.Layout = Layout

return M
