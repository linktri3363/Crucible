--[[
Crucible - gear A/B testing for FFXI.
Copyright (c) 2026 Linktri. MIT License (see LICENSE).

Pick a weapon skill or spell and two sets. Every time you use it, GearSwap puts on set A or set B
(taking turns), and Crucible records the damage, so you can see which set really hits harder.

Two parts work together:
  * this addon: the window, the damage tracking and the numbers
  * gearswap/Crucible-GearSwap.lua: put into GearSwap with //cru install, then include it in your lua.
    It swaps the sets in. Crucible never changes gear by itself.

Files it writes, all in its own data folder: settings.xml, test.lua (what GearSwap should do),
current.lua (the running test), results.lua (finished tests) and sets_<JOB>.lua (your set names).
//cru install also copies one file into GearSwap/libs.
]]

_addon.name     = 'Crucible'
_addon.author   = 'Linktri'
_addon.version  = '1.0.0'
_addon.commands = {'crucible', 'cru'}

require('luau')
local config = require('config')
local res = require('resources')
local E = require('engine')
local ui = require('ui')

local DATA = windower.addon_path .. 'data/'

local defaults = {
	ui = {
		show_instructions = true,
		pos = {x = 260, y = 160},
		font = 'Consolas',
		font_size = 10,
		show_button = true,
		button = {x = -9999, y = -9999},
	},
	announce = true,     -- one chat line per recorded use
}

local settings
local gs = {ready = false, job = nil, asked = 0, sets = {}, sets_job = nil}
local pending = nil      -- the use GearSwap just told us about: {letter, tp, id, time}
local last_action = nil  -- {name, kind}: your last damaging weapon skill or spell

local function msg(text, color) windower.add_to_chat(color or 207, '[Crucible] ' .. text) end
local function err(text) msg(text, 167) end

local function commas(n)
	local s = tostring(math.floor((n or 0) + 0.5))
	while true do
		local k
		s, k = s:gsub('^(-?%d+)(%d%d%d)', '%1,%2')
		if k == 0 then break end
	end
	return s
end

local function player_job()
	local p = windower.ffxi.get_player()
	return p and p.main_job
end

--------------------------------------------------------------------------------------------------
-- Actions you can test
--------------------------------------------------------------------------------------------------
local NUKE_SKILLS = {[32] = true, [36] = true, [37] = true, [39] = true, [43] = true}  -- Divine, Elemental, Dark, Ninjutsu, Blue

local function find_action(name)
	local lname = name:lower()
	for _, w in pairs(res.weapon_skills) do
		if w.en and w.en:lower() == lname then return w.en, 'ws', w.id end
	end
	for _, s in pairs(res.spells) do
		if s.en and s.en:lower() == lname then return s.en, 'spell', s.id end
	end
end

-- Weapon skills you have right now, then damaging spells you know and can cast on this job
local function action_list()
	local list = {}
	local ab = windower.ffxi.get_abilities() or {}
	for _, id in ipairs(ab.weapon_skills or {}) do
		local w = res.weapon_skills[id]
		if w then list[#list + 1] = {name = w.en, kind = 'ws'} end
	end
	table.sort(list, function(a, b) return a.name < b.name end)
	local p = windower.ffxi.get_player()
	local known = windower.ffxi.get_spells() or {}
	local spells = {}
	if p then
		for id, have in pairs(known) do
			local s = have and res.spells[id]
			local enemy = s and (type(s.targets) == 'table' and s.targets.Enemy or type(s.targets) == 'number' and s.targets % 64 >= 32)
			if s and NUKE_SKILLS[s.skill] and enemy and s.levels then
				local lvl = s.levels[p.main_job_id] or (p.sub_job_id and s.levels[p.sub_job_id] and s.levels[p.sub_job_id] <= (p.sub_job_level or 0) and s.levels[p.sub_job_id])
				if lvl then spells[#spells + 1] = {name = s.en, kind = 'spell'} end
			end
		end
	end
	table.sort(spells, function(a, b) return a.name < b.name end)
	for _, s in ipairs(spells) do list[#list + 1] = s end
	return list
end

--------------------------------------------------------------------------------------------------
-- Sets
--------------------------------------------------------------------------------------------------
local function label_of(keys) return table.concat(keys, '.') end

-- Your GearSwap sets (GearSwap writes the list when asked)
local function ask_sets()
	gs.sets_wait = os.clock()
	windower.send_command('gs crucible sets')
end

local function read_sets(job)
	local list = E.read(DATA .. 'sets_' .. job .. '.lua')
	gs.sets, gs.sets_job = list or {}, job
end

-- What you're wearing now (weapons left out; Crucible never swaps them)
local SLOT_NAMES = {'ammo', 'head', 'neck', 'left_ear', 'right_ear', 'body', 'hands', 'left_ring', 'right_ring',
	'back', 'waist', 'legs', 'feet'}
local GS_SLOT = {left_ear = 'ear1', right_ear = 'ear2', left_ring = 'ring1', right_ring = 'ring2'}
local extdata_ok, extdata = pcall(require, 'extdata')

local function worn_gear()
	local items = windower.ffxi.get_items()
	if not items or not items.equipment then return nil end
	local gear, n = {}, 0
	for _, slot in ipairs(SLOT_NAMES) do
		local index, bag = items.equipment[slot], items.equipment[slot .. '_bag']
		if index and index > 0 then
			local it = windower.ffxi.get_items(bag, index)
			local r = it and res.items[it.id]
			if r then
				local piece = r.en
				if extdata_ok and it.extdata then
					local ok, ext = pcall(extdata.decode, it)
					if ok and ext and type(ext.augments) == 'table' then
						local augs = {}
						for _, a in ipairs(ext.augments) do if a ~= 'none' and a ~= '' then augs[#augs + 1] = a end end
						if #augs > 0 then piece = {name = r.en, augments = augs} end
					end
				end
				gear[GS_SLOT[slot] or slot] = piece
				n = n + 1
			end
		end
	end
	return gear, n
end

--------------------------------------------------------------------------------------------------
-- Talking to GearSwap
--------------------------------------------------------------------------------------------------
local function gs_load()
	E.save_gs()
	gs.ready = false
	gs.asked = os.clock()
	windower.send_command('gs crucible load')
	coroutine.schedule(function()
		if not gs.ready and settings and os.clock() - gs.asked >= 2.9 then
			err('GearSwap didn\'t answer. Is Crucible-GearSwap.lua included in your lua? See //cru help (step 1 is //cru install).')
			ui.render()
		end
	end, 3)
end

local function start()
	local t = E.current()
	if not t then err('Pick a weapon skill or spell first.') return end
	if not t.A.choice or not t.B.choice then err('Pick set A and set B first.') return end
	if t.job ~= player_job() then err('This test is for ' .. tostring(t.job) .. '. Change job or pick a new action.') return end
	E.start()
	pending = nil
	gs_load()
	msg(('Testing %s: %s vs %s. First use is set %s.'):format(t.action, t.A.label, t.B.label, t.turn))
	ui.render()
end

local function stop(quiet)
	local t = E.current()
	if not t or not t.active then return end
	E.stop()
	pending = nil
	windower.send_command('gs crucible stop')
	if not quiet then msg('Test stopped. Your normal gear is back. Results are kept; Reset clears them.') end
	ui.render()
end

--------------------------------------------------------------------------------------------------
-- Results from the game
--------------------------------------------------------------------------------------------------
local WS_HIT = {[185] = true, [187] = true, [197] = true, [747] = true, [748] = true}
local WS_MB = {[747] = true, [748] = true}
local WS_MISS = {[188] = true, [189] = true}
local SPELL_HIT = {[2] = true, [227] = true, [252] = true, [264] = true, [265] = true, [274] = true}
local SPELL_MB = {[252] = true, [265] = true, [274] = true}
local SPELL_MISS = {[85] = true, [284] = true, [653] = true, [654] = true, [655] = true, [656] = true}

local function summary_line(t, mb)
	-- Spells: compare bursts with bursts and the rest with the rest
	local filter = t.kind == 'spell' and function(u) return u.mb == mb end or nil
	local a, b = E.stats(t.A, filter), E.stats(t.B, filter)
	local function uses(n) return n .. (n == 1 and ' use' or ' uses') end
	return ('%sA: %s, avg %s   B: %s, avg %s'):format(t.kind == 'spell' and (mb and 'Bursts  ' or 'No burst  ') or '',
		uses(a.n), commas(a.mean), uses(b.n), commas(b.mean))
end

local function on_result(kind, act)
	local target = act.targets and act.targets[1]
	local a = target and target.actions and target.actions[1]
	if not a then return end
	local m = a.message
	local hit = kind == 'ws' and WS_HIT[m] or kind == 'spell' and SPELL_HIT[m]
	local miss = kind == 'ws' and WS_MISS[m] or kind == 'spell' and SPELL_MISS[m]

	-- Remember the last thing you did that dealt damage (for the "Last used" button)
	if hit then
		local r = kind == 'ws' and res.weapon_skills[act.param] or res.spells[act.param]
		if r then last_action = {name = r.en, kind = kind}; ui.render() end
	end

	local t = E.current()
	if not (t and t.active and pending and t.kind == kind and pending.id == act.param) then return end
	if not hit and not miss then pending = nil return end
	local use = {
		dmg = hit and (a.param or 0) or 0,
		tp = pending.tp,
		mb = (kind == 'ws' and WS_MB[m] or kind == 'spell' and SPELL_MB[m]) and true or false,
		miss = miss and true or false,
		at = os.time(),
	}
	local letter = pending.letter
	pending = nil
	local nxt = E.record(letter, use)
	windower.send_command('gs crucible turn ' .. nxt)
	if settings.announce then
		local what = use.miss and 'miss' or (commas(use.dmg) .. (use.mb and ' (burst)' or ''))
		msg(('%s: %s%s.  %s'):format(letter, what, kind == 'ws' and (' at ' .. use.tp .. ' TP') or '', summary_line(t, use.mb)))
	end
	ui.render()
end

windower.register_event('action', function(act)
	if not settings then return end
	local p = windower.ffxi.get_player()
	if not p or act.actor_id ~= p.id then return end
	if act.category == 3 then on_result('ws', act)
	elseif act.category == 4 then on_result('spell', act)
	elseif act.category == 8 and act.param == 28787 then pending = nil   -- cast interrupted
	end
end)

-- Forget a use that never got a result (out of range, cancelled...)
windower.register_event('prerender', function()
	if pending and os.clock() - pending.time > (pending.kind == 'ws' and 6 or 25) then pending = nil end
end)

--------------------------------------------------------------------------------------------------
-- Commands
--------------------------------------------------------------------------------------------------
local function pick_action(name)
	local en, kind = find_action(name)
	if not en then err('No weapon skill or spell called "' .. name .. '".') return end
	local was = E.current()
	if was and was.active then stop(true) end
	if was then E.archive() end
	E.new(player_job(), en, kind)
	msg('Action: ' .. en .. '. Now pick set A and set B.')
	ui.render()
end

local function choose(letter, keys_or_gear, label)
	local t = E.current()
	if not t then err('Pick a weapon skill or spell first.') return end
	if t.active then stop(true) end
	E.set_choice(letter, keys_or_gear, label)
	msg('Set ' .. letter .. ': ' .. label)
	ui.render()
end

local function wear(letter)
	local gear, n = worn_gear()
	if not gear or n == 0 then err('Could not read what you\'re wearing.') return end
	choose(letter, {gear = gear}, 'what you wore at ' .. os.date('%H:%M'))
end

local function install()
	local src = io.open(windower.addon_path .. 'gearswap/Crucible-GearSwap.lua', 'r')
	if not src then err('gearswap/Crucible-GearSwap.lua is missing from the Crucible folder.') return end
	local text = src:read('*a'); src:close()
	local dest_path = windower.windower_path .. 'addons/GearSwap/libs/Crucible-GearSwap.lua'
	local dest = io.open(dest_path, 'w')
	if not dest then err('Could not write to ' .. dest_path) return end
	dest:write(text); dest:close()
	msg('Copied Crucible-GearSwap.lua into GearSwap/libs.')
	msg('Now add  include(\'Crucible-GearSwap.lua\')  near the top of your job lua (or a globals file), then //gs reload.')
end

local function print_results()
	for _, l in ipairs(ui.result_lines(true)) do windower.add_to_chat(207, l) end
end

local function help()
	msg('Commands (//cru or //crucible):')
	for _, l in ipairs({
		'//cru                    open/close the window',
		'//cru install            step 1: copy the GearSwap part into GearSwap/libs (then include it, see the README)',
		'//cru action <name>      what to test, e.g. //cru action Savage Blade   (//cru last = your last WS or spell)',
		'//cru a <set> / b <set>  pick a set by name, e.g. //cru a precast.WS.Savage Blade.Acc',
		'//cru wear a / wear b    use what you are wearing right now',
		'//cru start / stop       start or stop the test (stop puts your normal gear back)',
		'//cru swap               switch A and B     //cru reset   clear the numbers',
		'//cru print              results to the chat log     //cru history   past tests',
		'//cru button [on|off|reset]  the Crucible button that opens the window',
	}) do windower.add_to_chat(207, '  ' .. l) end
end

windower.register_event('addon command', function(cmd, ...)
	local args = {...}
	cmd = cmd and cmd:lower()

	-- Messages from Crucible-GearSwap.lua
	if cmd == 'used' then
		local t = E.current()
		if t and t.active and (args[1] == 'A' or args[1] == 'B') then
			pending = {letter = args[1], tp = tonumber(args[2]) or 0, id = tonumber(args[3]) or 0, time = os.clock(), kind = t.kind}
		end
		return
	elseif cmd == 'gsready' then
		gs.ready, gs.job = true, args[1]
		if ui.is_open() then ui.render() end
		return
	elseif cmd == 'sets' then
		if args[1] then read_sets(args[1]) end
		if ui.is_open() then ui.render() end
		return
	end

	if not settings then err('Log in to a character first.') return end
	if not cmd or cmd == 'open' or cmd == 'ui' then ui.toggle()
	elseif cmd == 'close' then ui.close()
	elseif cmd == 'help' then help()
	elseif cmd == 'install' then install()
	elseif cmd == 'action' or cmd == 'test' then
		if #args == 0 then err('Which one? e.g. //cru action Savage Blade') return end
		pick_action(table.concat(args, ' '))
	elseif cmd == 'last' then
		if last_action then pick_action(last_action.name) else err('Use a weapon skill or spell first.') end
	elseif cmd == 'a' or cmd == 'b' then
		local letter = cmd:upper()
		local text = table.concat(args, ' '):gsub('^sets%.', '')
		if text == '' then err('Which set? e.g. //cru ' .. cmd .. ' precast.WS.Savage Blade') return end
		local keys = {}
		for k in text:gmatch('[^%.]+') do keys[#keys + 1] = k end
		choose(letter, {keys = keys}, label_of(keys))
	elseif cmd == 'wear' then
		local l = (args[1] or ''):upper()
		if l ~= 'A' and l ~= 'B' then err('//cru wear a  or  //cru wear b') return end
		wear(l)
	elseif cmd == 'start' then start()
	elseif cmd == 'stop' then stop()
	elseif cmd == 'swap' then
		local t = E.current()
		if t and t.active then stop(true) end
		E.swap(); msg('Swapped A and B.'); ui.render()
	elseif cmd == 'reset' then E.reset(); pending = nil; msg('Numbers cleared.'); ui.render()
	elseif cmd == 'print' then print_results()
	elseif cmd == 'history' then ui.show_history()
	elseif cmd == 'button' then
		local v = (args[1] or ''):lower()
		if v == 'reset' then ui.button_reset(); msg('Crucible button moved back to its starting spot.')
		else
			local on = (v == 'on') or (v ~= 'off' and settings.ui.show_button == false)
			ui.set_button(on)
			msg('Crucible button ' .. (on and 'on.' or 'off. //cru still opens the window.'))
		end
	else
		help()
	end
end)

--------------------------------------------------------------------------------------------------
-- Events
--------------------------------------------------------------------------------------------------
local function on_ready()
	settings = config.load(defaults)
	E.init(DATA)
	local t = E.current()
	if t and t.active then E.stop() end   -- a test never carries over a reload or login by itself
	E.save_gs()
	ui.init({
		settings = settings,
		msg = msg, err = err, commas = commas,
		engine = E,
		gs = gs,
		actions = action_list,
		last_action = function() return last_action end,
		pick_action = pick_action,
		choose = choose,
		wear = wear,
		ask_sets = ask_sets,
		start = start, stop = stop,
		job = player_job,
	})
	ui.button_refresh()
end

windower.register_event('mouse', function(kind, x, y, delta, blocked)
	if blocked or not settings then return end
	return ui.mouse(kind, x, y, delta)
end)

windower.register_event('job change', function()
	if not settings then return end
	stop(true)
	gs.sets, gs.sets_job = {}, nil
	coroutine.schedule(function() if ui.is_open() then ui.render() end end, 2)
end)

windower.register_event('logout', function()
	if settings then stop(true); ui.close() end
	settings = nil
end)

windower.register_event('unload', function()
	if settings then
		local t = E.current()
		if t and t.active then windower.send_command('gs crucible stop'); E.stop() end
	end
end)

windower.register_event('load', function()
	if windower.ffxi.get_info().logged_in then on_ready() end
end)
windower.register_event('login', function() coroutine.schedule(on_ready, 3) end)
