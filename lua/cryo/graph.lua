-- A dependency graph, sorted by priority
---@class Cryo.Graph
---@field nodes table<string, Cryo.GraphNode>
---@field cycles string[][] each starting and ending with the same node
---@field _cached string[]? all nodes, sorted
local Graph = {}
Graph.__index = Graph

---@class Cryo.GraphNode
---@field deps table<string, true> what has to come before it
---@field dors table<string, true> what has to come after it
---@field priority integer

---@return Cryo.Graph
function Graph.new() return setmetatable({ nodes = {}, cycles = {} }, Graph) end

---@param name string
---@param deps string[]?
---@param dors string[]?
---@param priority integer?
function Graph:add_node(name, deps, dors, priority)
	self:ensure_node(name)
	self.nodes[name].priority = priority or 0
	for _, d in ipairs(deps or {}) do
		self:add_dependency(name, d)
	end

	for _, d in ipairs(dors or {}) do
		self:add_dependency(d, name)
	end
end

function Graph:ensure_node(name)
	if self.nodes[name] == nil then
		self.nodes[name] = { deps = {}, dors = {}, priority = 0 }
	end
end

function Graph:add_dependency(name, dependency)
	self:ensure_node(name)
	self:ensure_node(dependency)
	self.nodes[name].deps[dependency] = true
	self.nodes[dependency].dors[name] = true
end

---Gives what a node depends on at least the same priority
function Graph:propagate_priorities()
	local function prop(node)
		for i in pairs(node.deps) do
			if self.nodes[i].priority < node.priority then
				self.nodes[i].priority = node.priority
				prop(self.nodes[i])
			end
		end
	end

	-- from every node, as one may outrank everything that depends on it
	for _, n in pairs(self.nodes) do
		prop(n)
	end
end

function Graph:prebuild()
	self:propagate_priorities()
	self._cached = self:sort()
end

---finds a cycle among the nodes that aren't in `done`, all of which must be
---waiting on another such node
---@return string[] cycle starts and ends with the same node
function Graph:find_cycle(done)
	local node
	for n in pairs(self.nodes) do
		if not done[n] then
			node = n
			break
		end
	end

	local path, index = {}, {}
	while not index[node] do
		table.insert(path, node)
		index[node] = #path
		for dep in pairs(self.nodes[node].deps) do
			if not done[dep] then
				node = dep
				break
			end
		end
	end

	table.insert(path, node)
	return vim.list_slice(path, index[node])
end

---Sorts dependencies before dependents. Cycles are broken at an arbitrary
---point and recorded in `self.cycles`.
function Graph:sort()
	self.cycles = {}
	local function pop_highest(queue)
		local best, best_i = nil, nil
		for i, n in ipairs(queue) do
			if best == nil or (self.nodes[n].priority or 0) > (self.nodes[best].priority or 0) then
				best, best_i = n, i
			end
		end
		table.remove(queue, best_i)
		return best
	end

	local indegree = {}
	local q = {}

	for n, k in pairs(self.nodes) do
		indegree[n] = vim.tbl_count(k.deps)
		if indegree[n] == 0 then
			table.insert(q, n)
		end
	end

	table.sort(q, function(a, b) return (self.nodes[a].priority or 0) > (self.nodes[b].priority or 0) end)

	local result = {}
	local done = {}
	local total = vim.tbl_count(self.nodes)
	while #result < total do
		if #q == 0 then
			local cycle = self:find_cycle(done)
			table.insert(self.cycles, cycle)
			table.insert(q, cycle[1])
		end

		local node = pop_highest(q)
		table.insert(result, node)
		done[node] = true

		for dor in pairs(self.nodes[node].dors) do
			indegree[dor] = indegree[dor] - 1
			if indegree[dor] == 0 and not done[dor] then
				table.insert(q, dor)
			end
		end
	end

	return result
end

---The given nodes and everything they need, in order
---@param nodes string[] | true true for all of them
---@return string[]
function Graph:filter(nodes)
	if self._cached == nil then
		self:prebuild()
	end
	if nodes == true then
		return self._cached
	end

	local filter = {}
	local visited = {}

	local function climb(node)
		if visited[node] then
			return
		end
		visited[node] = true
		filter[node] = true
		for dep in pairs(self.nodes[node].deps) do
			climb(dep)
		end
	end

	for _, k in ipairs(nodes) do
		climb(k)
	end

	local res = {}
	for _, i in ipairs(self._cached) do
		if filter[i] then
			table.insert(res, i)
		end
	end

	return res
end

return Graph
