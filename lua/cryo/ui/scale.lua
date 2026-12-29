-- Lengths that are only known once the available space is: any sum of a fraction
-- of the space, a number of cells, and the edges of other boxes.
--
--     scale.frac(0.5) - scale.abs(2)
--     scale.ref("main.right") + 1
local M = {}

---@class Cryo.UI.Scale
---@field rel number
---@field cells number
---@field refs table<string, number> edge to coefficient
---@operator add(Cryo.UI.Scale | number): Cryo.UI.Scale
---@operator sub(Cryo.UI.Scale | number): Cryo.UI.Scale
---@operator mul(number): Cryo.UI.Scale
---@operator unm: Cryo.UI.Scale
local Scale = {}
Scale.__index = Scale

local function new(rel, cells, refs)
	return setmetatable({ rel = rel or 0, cells = cells or 0, refs = refs or {} }, Scale)
end

---@param v Cryo.UI.Scale | number a number is a count of cells
---@return Cryo.UI.Scale
function M.from(v)
	if type(v) == "number" then
		return new(0, v)
	end
	assert(getmetatable(v) == Scale, "expected a scale or a number of cells")
	return v
end

local function combine(a, b, sign)
	a, b = M.from(a), M.from(b)
	local refs = {}
	for name, k in pairs(a.refs) do
		refs[name] = k
	end
	for name, k in pairs(b.refs) do
		refs[name] = (refs[name] or 0) + sign * k
	end
	return new(a.rel + sign * b.rel, a.cells + sign * b.cells, refs)
end

function Scale.__add(a, b) return combine(a, b, 1) end

function Scale.__sub(a, b) return combine(a, b, -1) end

function Scale.__mul(a, b)
	if type(a) == "number" then
		a, b = b, a
	end
	assert(type(b) == "number", "a scale can only be multiplied by a number")
	local refs = {}
	for name, k in pairs(a.refs) do
		refs[name] = k * b
	end
	return new(a.rel * b, a.cells * b, refs)
end

function Scale.__unm(a) return a * -1 end

---@param total number the available space
---@param lookup (fun(ref: string): number)? gives the position of an edge
---@return number
function Scale:resolve(total, lookup)
	local res = self.rel * total + self.cells
	for name, k in pairs(self.refs) do
		assert(lookup, "this scale can't refer to other boxes")
		res = res + k * lookup(name)
	end
	return res
end

---A fraction of the available space
function M.frac(v) return new(v, 0) end

---A number of cells
function M.abs(v) return new(0, v) end

---An edge of another box, see `cryo.ui.layout`
---@param edge string
function M.ref(edge) return new(0, 0, { [edge] = 1 }) end

return M
