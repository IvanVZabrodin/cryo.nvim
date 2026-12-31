-- Guesses what a misspelt word was meant to be

---The number of single character edits between two words
---@return integer
local function distance(a, b)
	local previous = {}
	for j = 0, #b do
		previous[j] = j
	end
	for i = 1, #a do
		local current = { [0] = i }
		for j = 1, #b do
			local cost = a:byte(i) == b:byte(j) and 0 or 1
			current[j] = math.min(previous[j] + 1, current[j - 1] + 1, previous[j - 1] + cost)
		end
		previous = current
	end
	return previous[#b]
end

---@param word string
---@param known string[]
---@return string? the known word this was probably meant to be
return function(word, known)
	local best, best_distance
	for _, other in ipairs(known) do
		local d = distance(word:lower(), other:lower())
		if not best or d < best_distance then
			best, best_distance = other, d
		end
	end
	return best and #word > 3 and best_distance <= 2 and best or nil
end
