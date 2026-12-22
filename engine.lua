--------------------------------------------------------------------------------------------------
-- engine.lua - Crucible's test bookkeeping: whose turn it is, the results, the numbers.
-- Part of Crucible, by Linktri. MIT License.
--
-- A test is one action (a weapon skill or a spell) and two sets, A and B. Each use is recorded as
-- {dmg = number, tp = number, mb = true/false, miss = true/false}. Misses, resists and "no effect"
-- are kept apart from the damage averages, because a miss says nothing about how hard a set hits.
--------------------------------------------------------------------------------------------------
local E = {}

E.MIN_USES = 5          -- uses per set before Crucible gives any verdict
E.HISTORY_MAX = 30      -- finished tests kept in data/results.lua

local test = nil        -- the current test (see E.new)
local history = {}

--------------------------------------------------------------------------------------------------
-- Saving and loading (plain Lua tables in the data folder)
--------------------------------------------------------------------------------------------------
local function serialize(v, indent)
	indent = indent or ''
	local t = type(v)
	if t == 'string' then return string.format('%q', v)
	elseif t == 'number' or t == 'boolean' then return tostring(v)
	elseif t ~= 'table' then return 'nil' end
	local inner = indent .. '  '
	local parts = {}
	local n = #v
	for i = 1, n do parts[#parts + 1] = inner .. serialize(v[i], inner) end
	local keys = {}
	for k in pairs(v) do
		if not (type(k) == 'number' and k >= 1 and k <= n and k % 1 == 0) then keys[#keys + 1] = k end
	end
	table.sort(keys, function(a, b) return tostring(a) < tostring(b) end)
	for _, k in ipairs(keys) do
		local key = (type(k) == 'string' and k:match('^[%a_][%w_]*$')) and k or ('[' .. serialize(k) .. ']')
		parts[#parts + 1] = inner .. key .. ' = ' .. serialize(v[k], inner)
	end
	if #parts == 0 then return '{}' end
	return '{\n' .. table.concat(parts, ',\n') .. '\n' .. indent .. '}'
end
E.serialize = serialize

local function write(path, value)
	local f = io.open(path, 'w')
	if not f then return false end
	f:write('return ' .. serialize(value) .. '\n')
	f:close()
	return true
end
E.write = write

local function read(path)
	local f = io.open(path, 'r')
	if not f then return nil end
	local text = f:read('*a')
	f:close()
	local chunk = loadstring(text)
	if not chunk then return nil end
	setfenv(chunk, {})
	local ok, v = pcall(chunk)
	return ok and v or nil
end
E.read = read

local dir
function E.init(data_dir)
	dir = data_dir
	history = read(dir .. 'results.lua') or {}
	test = read(dir .. 'current.lua')
end

local function save_current() if dir then write(dir .. 'current.lua', test or {}) end end
local function save_history() if dir then write(dir .. 'results.lua', history) end end

-- The file GearSwap reads (only what it needs)
function E.gs_file()
	if not test then return {active = false} end
	return {active = test.active, job = test.job, action = test.action, kind = test.kind,
		turn = test.turn, A = test.A and test.A.choice, B = test.B and test.B.choice}
end
function E.save_gs() if dir then write(dir .. 'test.lua', E.gs_file()) end end

--------------------------------------------------------------------------------------------------
-- The test
--------------------------------------------------------------------------------------------------
function E.current() return test end

-- kind: 'ws' or 'spell'
function E.new(job, action, kind)
	local keep = test
	test = {job = job, action = action, kind = kind, active = false, turn = 'A',
		A = {label = nil, choice = nil, uses = {}}, B = {label = nil, choice = nil, uses = {}},
		started = os.time()}
	-- Keep the chosen sets when only the action changes
	if keep and keep.job == job then
		for _, l in ipairs({'A', 'B'}) do
			test[l].label, test[l].choice = keep[l].label, keep[l].choice
		end
	end
	save_current(); E.save_gs()
	return test
end

-- choice: {keys = {...}} or {gear = {...}}; label: what to show
function E.set_choice(letter, choice, label)
	if not test then return end
	local s = test[letter]
	-- A new set means the old numbers no longer describe it
	if #s.uses > 0 then s.uses = {} end
	s.choice, s.label = choice, label
	save_current(); E.save_gs()
end

function E.swap()
	if not test then return end
	test.A, test.B = test.B, test.A
	save_current(); E.save_gs()
end

function E.ready()
	return test and test.action and test.A.choice and test.B.choice and true or false
end

function E.start()
	if not E.ready() then return false end
	test.active = true
	save_current(); E.save_gs()
	return true
end

function E.stop()
	if not test then return end
	test.active = false
	save_current(); E.save_gs()
end

-- Clear the numbers (sets stay)
function E.reset()
	if not test then return end
	test.A.uses, test.B.uses = {}, {}
	test.turn = 'A'
	save_current(); E.save_gs()
end

function E.record(letter, use)
	if not test then return end
	local s = test[letter]
	s.uses[#s.uses + 1] = use
	test.turn = letter == 'A' and 'B' or 'A'
	save_current(); E.save_gs()
	return test.turn
end

-- Put the finished test in the history (only if it has results)
function E.archive()
	if not test or (#test.A.uses == 0 and #test.B.uses == 0) then return false end
	local chunk = loadstring('return ' .. serialize(test))
	setfenv(chunk, {})
	local copy = chunk()
	copy.finished = os.time()
	table.insert(history, 1, copy)
	while #history > E.HISTORY_MAX do table.remove(history) end
	save_history()
	return true
end

function E.history() return history end

--------------------------------------------------------------------------------------------------
-- Numbers
--------------------------------------------------------------------------------------------------
-- filter(use) -> true to count it. Returns {n, mean, sd, min, max, misses, tp}
function E.stats(s, filter)
	local n, sum, sq, mn, mx, misses, tp = 0, 0, 0, nil, nil, 0, 0
	for _, u in ipairs(s and s.uses or {}) do
		if not filter or filter(u) then
			if u.miss then
				misses = misses + 1
			else
				n = n + 1
				sum, sq = sum + u.dmg, sq + u.dmg * u.dmg
				mn = mn and math.min(mn, u.dmg) or u.dmg
				mx = mx and math.max(mx, u.dmg) or u.dmg
				tp = tp + (u.tp or 0)
			end
		end
	end
	local mean = n > 0 and sum / n or 0
	local var = n > 1 and math.max(0, (sq - n * mean * mean) / (n - 1)) or 0
	return {n = n, mean = mean, sd = math.sqrt(var), min = mn or 0, max = mx or 0, misses = misses,
		tp = n > 0 and tp / n or 0, var = var}
end

-- Compare two stats. Returns {state = 'wait'|'close'|'leaning'|'clear', winner = 'A'|'B'|nil, pct, t, need}
function E.verdict(a, b)
	local need = math.max(0, E.MIN_USES - a.n) + math.max(0, E.MIN_USES - b.n)
	if a.n < E.MIN_USES or b.n < E.MIN_USES then return {state = 'wait', need = need} end
	local se = math.sqrt(a.var / a.n + b.var / b.n)
	local diff = a.mean - b.mean
	local t = se > 0 and diff / se or (diff ~= 0 and math.huge or 0)
	local winner = diff > 0 and 'A' or diff < 0 and 'B' or nil
	local low = math.min(a.mean, b.mean)
	local pct = low > 0 and math.abs(diff) / low * 100 or 0
	local state = math.abs(t) >= 2.5 and 'clear' or math.abs(t) >= 1.5 and 'leaning' or 'close'
	return {state = state, winner = state ~= 'close' and winner or nil, pct = pct, t = t}
end

-- Weapon skill TP bands, so sets used at different TP aren't compared unfairly
E.BANDS = {{1000, 1499, '1000-1499'}, {1500, 1999, '1500-1999'}, {2000, 2499, '2000-2499'},
	{2500, 2999, '2500-2999'}, {3000, 99999, '3000'}}
function E.band_filter(band) return function(u) return (u.tp or 0) >= band[1] and (u.tp or 0) <= band[2] end end

return E
