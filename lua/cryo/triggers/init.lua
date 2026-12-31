-- What a module can wait for before it's loaded. Each kind of trigger is a file here,
-- that decides everything about it. The loader only knows when to call which part.
local M = {}

---@class Cryo.Trigger
---@field kind string
---@field id string how `:Cryo` shows it; the same for equal triggers, which are shared
---@field [any] any whatever the kind needs

---@class Cryo.TriggerContext what is known when triggers are read
---@field names table<string, string> see `resolve` in spec.lua
---@field modules table<string, Cryo.LoadedModule>

---@class Cryo.TriggerKind
---@field parse fun(value: any, ctx: Cryo.TriggerContext): Cryo.Trigger[]? nil if it isn't valid
---@field arm (fun(trigger: Cryo.Trigger, load: (fun(): string[]), paths: string[]))? starts waiting; without it, the loader takes care of that. `load` returns why modules weren't loaded
---@field disarm (fun(trigger: Cryo.Trigger))? gives back what it occupies, before a module is loaded that may want it
---@field is_free (fun(trigger: Cryo.Trigger): boolean)? whether that's still unused, so that it can be armed again if loading failed
---@field simulate (fun(trigger: Cryo.Trigger, buf: integer))? makes it happen for real, without this it can't be

---@param name string
---@return Cryo.TriggerKind
function M.kind(name) return require("cryo.triggers." .. name) end

---The kind of trigger in each field of a spec, other than `events`
---@type table<string, string>
M.FIELDS = { cmd = "cmd", ft = "ft", keys = "keys", after = "module" }

---@param field string one of `FIELDS`
---@param value any one of the values in it
---@param ctx Cryo.TriggerContext
---@return Cryo.Trigger[]? triggers nil if it isn't valid
function M.parse(field, value, ctx) return M.kind(M.FIELDS[field]).parse(value, ctx) end

---@type table<Cryo.EventType, string>
local KINDS = { aucmd = "event", ft = "ft", cmd = "cmd", onload = "module" }
---the field that is now used for a kind
local FIELD = { ft = "ft", cmd = "cmd", module = "after" }

---Reads one of the `events` of a module, which can also be of other kinds or a module's
---name, as there were no fields for those before
---@param event Cryo.Event
---@param ctx Cryo.TriggerContext
---@return Cryo.Trigger[]? triggers nil if it isn't valid
---@return string? field where this should be written instead
---@return string[]? values what to write there
function M.parse_event(event, ctx)
	local kind, what
	if type(event) == "table" and KINDS[event[1]] then
		kind, what = KINDS[event[1]], event[2]
	elseif type(event) == "table" then
		return M.kind("event").parse(event, ctx)
	elseif type(event) == "string" then
		what = event
		if vim.fn.exists("##" .. (event:match("^%S+") or "")) == 1 then
			kind = "event"
		elseif event ~= "" and ctx.modules[require("cryo.spec").resolve(event, ctx.names)] then
			kind = "module"
		end
	end
	if not kind then
		return nil
	end

	local res = {}
	local values = type(what) == "table" and what or { what }
	for _, value in ipairs(values) do
		local triggers = M.kind(kind).parse(value, ctx)
		if not triggers then
			return nil
		end
		vim.list_extend(res, triggers)
	end
	if #res == 0 then
		return nil
	end
	return res, FIELD[kind], values
end

return M
